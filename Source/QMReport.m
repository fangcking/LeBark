#import "QMReport.h"
#import "QMShell.h"
#import <objc/runtime.h>
#import <mach-o/dyld.h>

#pragma mark - 基础工具

UIWindow *QMKeyWindow(void) {
    UIApplication *app = [UIApplication sharedApplication];
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (w.isKeyWindow) return w;
            }
        }
        // 没有 keyWindow 时退回第一个前台窗口
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (!w.hidden && w.windowLevel <= UIWindowLevelNormal + 1) return w;
            }
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return [app keyWindow];
#pragma clang diagnostic pop
}

NSString *QMAppVersionString(void) {
    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    NSString *shortVer = info[@"CFBundleShortVersionString"] ?: @"?";
    NSString *build = info[@"CFBundleVersion"] ?: @"?";
    return [NSString stringWithFormat:@"%@ (%@)", shortVer, build];
}

#pragma mark - 控制器树

static UITabBarController *QMFindTabBarIn(UIViewController *vc, int depth) {
    if (!vc || depth > 14) return nil;
    if ([vc isKindOfClass:[UITabBarController class]]) return (UITabBarController *)vc;

    UITabBarController *found = QMFindTabBarIn(vc.presentedViewController, depth + 1);
    if (found) return found;

    for (UIViewController *child in vc.childViewControllers) {
        found = QMFindTabBarIn(child, depth + 1);
        if (found) return found;
    }
    return nil;
}

static UITabBarController *QMFindTabBarController(void) {
    UIApplication *app = [UIApplication sharedApplication];
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                UITabBarController *t = QMFindTabBarIn(w.rootViewController, 0);
                if (t) return t;
            }
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    for (UIWindow *w in app.windows) {
        UITabBarController *t = QMFindTabBarIn(w.rootViewController, 0);
        if (t) return t;
    }
#pragma clang diagnostic pop
    return nil;
}

static NSString *QMLastTwoComponents(NSString *cls) {
    NSArray *parts = [cls componentsSeparatedByString:@"."];
    if (parts.count >= 2) {
        return [NSString stringWithFormat:@"%@.%@", parts[parts.count - 2], parts.lastObject];
    }
    return cls;
}

#pragma mark - 视图树

static void QMCollectViews(UIView *view,
                           NSArray<NSString *> *patterns,
                           NSMutableArray<NSString *> *out,
                           int depth) {
    if (!view || depth > 40 || out.count > 24) return;
    NSString *cls = NSStringFromClass(view.class);
    for (NSString *p in patterns) {
        if ([cls rangeOfString:p options:NSCaseInsensitiveSearch].location != NSNotFound) {
            [out addObject:cls];
            break;
        }
    }
    for (UIView *sub in view.subviews) {
        QMCollectViews(sub, patterns, out, depth + 1);
    }
}

#pragma mark - 已加载镜像

static NSArray<NSString *> *QMAdImages(void) {
    NSArray *patterns = @[ @"gdt", @"csj", @"buadsdk", @"pangle", @"tencentad", @"beacon",
                           @"adnet", @"kuaishou", @"ksad", @"baiduad", @"mintegral",
                           @"applovin", @"vungle", @"unityads", @"admodule", @"adsdk",
                           @"qmads", @"advert" ];
    NSMutableArray *result = [NSMutableArray array];
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *raw = _dyld_get_image_name(i);
        if (!raw) continue;
        NSString *path = [NSString stringWithUTF8String:raw];
        if (!path.length) continue;
        NSString *lower = path.lowercaseString;
        // 只看 App 自带的 Frameworks 和主二进制，不列系统库
        BOOL inApp = [lower containsString:@"/app/"] || [lower containsString:@"/frameworks/"];
        if (!inApp) continue;
        for (NSString *p in patterns) {
            if ([lower containsString:p]) {
                [result addObject:path.lastPathComponent];
                break;
            }
        }
    }
    return result;
}

static NSArray<NSString *> *QMAdClasses(void) {
    NSArray *patterns = @[ @"gdt", @"csj", @"buad", @"pangle", @"adloader", @"admanager",
                           @"adsdk", @"splashad", @"interstitialad", @"rewardad", @"adview",
                           @"adrequest", @"adcache" ];
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return @[];
    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
    if (!classes) return @[];
    count = objc_getClassList(classes, count);

    NSMutableArray *result = [NSMutableArray array];
    for (int i = 0; i < count && result.count < 60; i++) {
        const char *raw = class_getName(classes[i]);
        if (!raw) continue;
        NSString *name = [NSString stringWithUTF8String:raw];
        if (!name.length) continue;
        NSString *lower = name.lowercaseString;
        for (NSString *p in patterns) {
            if ([lower containsString:p]) {
                [result addObject:name];
                break;
            }
        }
    }
    free(classes);
    return result;
}

#pragma mark - 视图树 dump

static void QMDumpTree(UIView *view,
                       int depth,
                       int maxDepth,
                       NSMutableArray<NSString *> *lines,
                       int *budget) {
    if (!view || depth > maxDepth || *budget <= 0) return;
    NSString *indent = [@"" stringByPaddingToLength:(NSUInteger)(depth * 2)
                                          withString:@" " startingAtIndex:0];
    *budget -= 1;
    [lines addObject:[NSString stringWithFormat:@"%@%@\n", indent, NSStringFromClass(view.class)]];
    for (UIView *sub in view.subviews) {
        QMDumpTree(sub, depth + 1, maxDepth, lines, budget);
    }
}

static UIViewController *QMCurrentTopViewController(UITabBarController *tab) {
    if (!tab) return nil;
    UIViewController *selected = tab.selectedViewController;
    if ([selected isKindOfClass:[UINavigationController class]]) {
        return ((UINavigationController *)selected).topViewController;
    }
    return selected;
}

#pragma mark - 报告

NSString *QMReportBuildText(void) {
    NSMutableString *out = [NSMutableString string];

    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    NSString *bundleId = info[@"CFBundleIdentifier"] ?: [[NSBundle mainBundle] bundleIdentifier] ?: @"?";
    NSString *name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: @"?";

    // ---- 自绘壳层提取到的数据 ----
    [out appendString:@"【自绘壳层数据 / 当前页控件清单】\n"];
    [out appendFormat:@"  %@\n", [QMShell debugDescriptionOfMyPage]];
    [out appendString:@"\n"];

    [out appendString:@"QMDeclutter v0.4 · 界面诊断\n"];
    [out appendString:@"============================\n"];
    [out appendFormat:@"App      : %@\n", name];
    [out appendFormat:@"版本     : %@\n", QMAppVersionString()];
    [out appendFormat:@"Bundle   : %@\n", bundleId];
    [out appendFormat:@"系统     : %@ %@\n",
        [UIDevice currentDevice].systemName, [UIDevice currentDevice].systemVersion];
    [out appendFormat:@"机型     : %@\n", [UIDevice currentDevice].model];
    [out appendString:@"\n"];

    // ---- Tab 结构 ----
    [out appendString:@"【Tab 结构】\n"];
    UITabBarController *tab = QMFindTabBarController();
    if (!tab) {
        [out appendString:@"  未找到 UITabBarController\n"];
    } else {
        [out appendFormat:@"  容器 : %@\n", QMLastTwoComponents(NSStringFromClass(tab.class))];
        NSArray<UIViewController *> *vcs = tab.viewControllers;
        for (NSUInteger i = 0; i < vcs.count; i++) {
            UIViewController *vc = vcs[i];
            NSString *title = vc.tabBarItem.title ?: vc.title ?: @"-";
            NSString *containerCls = QMLastTwoComponents(NSStringFromClass(vc.class));
            NSString *contentCls = containerCls;
            NSString *extra = @"";
            if ([vc isKindOfClass:[UINavigationController class]]) {
                UINavigationController *nav = (UINavigationController *)vc;
                contentCls = QMLastTwoComponents(NSStringFromClass(nav.viewControllers.firstObject.class));
                extra = [NSString stringWithFormat:@" 栈%d", (int)nav.viewControllers.count];
            }
            [out appendFormat:@"  [%lu] %@  %@ → %@%@\n",
                (unsigned long)i, title, containerCls, contentCls, extra];
        }
        [out appendFormat:@"  当前选中 : %lu\n", (unsigned long)tab.selectedIndex];
    }
    [out appendString:@"\n"];

    // ---- 首页导航栈 ----
    [out appendString:@"【首页导航栈】\n"];
    if (tab && tab.viewControllers.count > 0) {
        UIViewController *first = tab.viewControllers.firstObject;
        if ([first isKindOfClass:[UINavigationController class]]) {
            UINavigationController *nav = (UINavigationController *)first;
            NSMutableArray *names = [NSMutableArray array];
            for (UIViewController *vc in nav.viewControllers) {
                [names addObject:QMLastTwoComponents(NSStringFromClass(vc.class))];
            }
            [out appendFormat:@"  %@\n", [names componentsJoinedByString:@" > "]];
        } else {
            [out appendFormat:@"  %@（非导航容器）\n", QMLastTwoComponents(NSStringFromClass(first.class))];
        }
    }
    [out appendString:@"\n"];

    // ---- 当前页面结构 ----
    [out appendString:@"【当前页面视图结构】\n"];
    UIViewController *topVC = QMCurrentTopViewController(tab);
    if (!topVC) {
        [out appendString:@"  未取到当前页面\n"];
    } else {
        [out appendFormat:@"  页面 : %@\n", QMLastTwoComponents(NSStringFromClass(topVC.class))];
        if (topVC.childViewControllers.count > 0) {
            NSMutableArray *kids = [NSMutableArray array];
            for (UIViewController *c in topVC.childViewControllers) {
                [kids addObject:QMLastTwoComponents(NSStringFromClass(c.class))];
            }
            [out appendFormat:@"  子控制器 : %@\n", [kids componentsJoinedByString:@", "]];
        }
        NSMutableArray *lines = [NSMutableArray array];
        int budget = 96;
        QMDumpTree(topVC.view, 0, 6, lines, &budget);
        [out appendString:[lines componentsJoinedByString:@""]];
        if (budget <= 0) {
            [out appendString:@"  …（已截断，切到另一页再点「重新检测」）\n"];
        }
    }
    [out appendString:@"\n"];

    // ---- 底部播放条 ----
    [out appendString:@"【底部播放条 / 常驻视图】\n"];
    NSMutableArray *views = [NSMutableArray array];
    if (tab) {
        QMCollectViews(tab.view, @[ @"miniplayer", @"playbar", @"playerbar", @"minibar",
                                    @"nowplaying", @"playwidget" ], views, 0);
    }
    if (views.count == 0) {
        [out appendString:@"  未命中（可能类名不同，需另找）\n"];
    } else {
        NSMutableArray *uniq = [NSMutableArray array];
        for (NSString *v in views) {
            if (![uniq containsObject:v]) [uniq addObject:v];
        }
        [out appendFormat:@"  命中 %lu 个\n", (unsigned long)uniq.count];
        for (NSString *v in uniq) {
            [out appendFormat:@"    %@\n", v];
        }
    }
    [out appendString:@"\n"];

    // ---- 广告模块 ----
    [out appendString:@"【已加载的广告相关模块】\n"];
    NSArray *images = QMAdImages();
    if (images.count == 0) {
        [out appendString:@"  未发现独立广告 framework（可能是静态链接）\n"];
    } else {
        for (NSString *img in images) {
            [out appendFormat:@"  %@\n", img];
        }
    }
    [out appendString:@"\n"];

    // ---- 广告类名 ----
    [out appendString:@"【广告相关类名（最多 60 条）】\n"];
    NSArray *classes = QMAdClasses();
    if (classes.count == 0) {
        [out appendString:@"  未命中\n"];
    } else {
        for (NSString *cls in classes) {
            [out appendFormat:@"  %@\n", cls];
        }
    }
    [out appendString:@"\n"];

    // ---- 可用 scheme ----
    [out appendString:@"【Info.plist 中开放的 scheme 查询】\n"];
    NSArray *queries = info[@"LSApplicationQueriesSchemes"];
    NSMutableArray *schemes = [NSMutableArray array];
    if ([queries isKindOfClass:[NSArray class]]) {
        for (NSString *s in queries) {
            if (![s isKindOfClass:[NSString class]]) continue;
            NSString *lower = s.lowercaseString;
            if ([lower containsString:@"qq"] || [lower containsString:@"music"] ||
                [lower containsString:@"tencent"]) {
                [schemes addObject:s];
            }
        }
    }
    if (schemes.count == 0) {
        [out appendString:@"  未声明 qq/music 相关 scheme\n"];
    } else {
        for (NSString *s in schemes) {
            [out appendFormat:@"  %@://\n", s];
        }
    }
    [out appendString:@"\n"];

    [out appendString:@"把上面内容截图或复制给我即可。\n"];

    return out;
}

NSString *QMReportSaveText(NSString *text) {
    if (!text.length) return nil;
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    if (!dir.length) return nil;
    NSString *path = [dir stringByAppendingPathComponent:@"QMDeclutterReport.txt"];
    NSError *err = nil;
    BOOL ok = [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&err];
    return ok ? path : nil;
}
