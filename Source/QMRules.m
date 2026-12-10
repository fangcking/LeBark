#import "QMRules.h"
#import <objc/runtime.h>

static NSString *const kQMRulesKey       = @"com.qmdeclutter.rules.v3";
static NSString *const kQMEnabledKey     = @"com.qmdeclutter.enabled.v3";
static NSString *const kQMWhitelistKey   = @"com.qmdeclutter.whitelist.v3";
static NSString *const kQMWLModeKey      = @"com.qmdeclutter.wlmode.v3";
static NSString *const kQMDiscoveredKey  = @"com.qmdeclutter.discovered.v3";
static NSString *const kQMHitCountKey    = @"com.qmdeclutter.hits.v3";

#pragma mark - 文本提取

static NSString *QMTextOfView(UIView *v) {
    if ([v isKindOfClass:[UILabel class]]) return ((UILabel *)v).text;
    if ([v isKindOfClass:[UIButton class]]) return ((UIButton *)v).currentTitle;
    if ([v respondsToSelector:@selector(attributedText)]) {
        NSAttributedString *attr = [(id)v performSelector:@selector(attributedText)];
        if ([attr isKindOfClass:[NSAttributedString class]]) return attr.string;
    }
    return nil;
}

static NSString *QMFindTextInView(UIView *v, int depth) {
    if (!v || depth > 3) return nil;
    NSString *t = QMTextOfView(v);
    if (t.length) return t;
    for (UIView *sub in v.subviews) {
        t = QMFindTextInView(sub, depth + 1);
        if (t.length) return t;
    }
    return nil;
}

#pragma mark - QMRule

@implementation QMRule
+ (instancetype)ruleWithDict:(NSDictionary *)d {
    QMRule *r = [QMRule new];
    r.identifier = d[@"id"] ?: @"";
    r.group      = d[@"group"] ?: @"";
    r.enabled    = d[@"enabled"] ? [d[@"enabled"] boolValue] : YES;
    r.classNames = [d[@"classes"] isKindOfClass:[NSArray class]] ? d[@"classes"] : @[];
    r.texts      = [d[@"texts"] isKindOfClass:[NSArray class]] ? d[@"texts"] : @[];
    NSString *a  = d[@"action"] ?: @"hide";
    r.action = [a isEqualToString:@"hideSuperview"] ? QMActionHideSuperview : QMActionHide;
    return r;
}
- (NSDictionary *)dictValue {
    return @{ @"id": self.identifier, @"group": self.group, @"enabled": @(self.enabled),
              @"classes": self.classNames, @"texts": self.texts,
              @"action": self.action == QMActionHideSuperview ? @"hideSuperview" : @"hide" };
}
- (BOOL)matchesView:(UIView *)view {
    if (!view) return NO;
    if (self.classNames.count) {
        BOOL hit = NO;
        NSString *cls = NSStringFromClass([view class]);
        for (NSString *name in self.classNames) {
            if ([cls isEqualToString:name]) { hit = YES; break; }
            Class c = NSClassFromString(name);
            if (c && [view isKindOfClass:c]) { hit = YES; break; }
        }
        if (!hit) return NO;
    }
    if (self.texts.count) {
        NSString *text = QMFindTextInView(view, 0);
        if (!text.length) return NO;
        BOOL hit = NO;
        for (NSString *t in self.texts) {
            if ([text rangeOfString:t].location != NSNotFound) { hit = YES; break; }
        }
        if (!hit) return NO;
    }
    return YES;
}
@end

#pragma mark - QMDiscoveredCell

@implementation QMDiscoveredCell
@end

// 从 cell 内部找一个有辨识度的特征类名，用来区分"同一个 cell 类承载不同板块"的情况。
// 例如「我的」页 ChannelMyMusicRecommendScrollTileCell 既承载"大家都爱听"又承载"最近播放"，
// 靠内部 QMMyMusicV21RecentPlaySongView / ChannelMyMusicRecommendActionView 才能区分。
static NSString *QMFeatureInView(UIView *v, int depth) {
    if (!v || depth > 5) return nil;
    NSString *cls = NSStringFromClass([v class]);
    // 命中这些前缀且不是通用容器，就当作特征
    BOOL prefix = [cls hasPrefix:@"QM"] || [cls hasPrefix:@"Channel"];
    BOOL generic = [cls isEqualToString:@"QMPointInsideScrollView"] ||
                   [cls containsString:@"ContentView"] ||
                   [cls containsString:@"BgImageView"] ||
                   [cls isEqualToString:@"QMTableView"];
    if (prefix && !generic && cls.length > 6) return cls;
    for (UIView *sub in v.subviews) {
        NSString *f = QMFeatureInView(sub, depth + 1);
        if (f) return f;
    }
    return nil;
}

static NSString *QMKeyForCell(NSString *cls, NSString *feature) {
    return feature.length ? feature : cls;
}

#pragma mark - 固定区域规则（黑名单）

static NSArray<NSDictionary *> *QMDefaultRuleDicts(void) {
    return @[
        // 顶部「推荐 / 乐馆 / 直播」分段 —— 只留推荐，隐藏乐馆/直播
        @{ @"id": @"tab_live", @"group": @"顶部", @"enabled": @YES,
           @"classes": @[@"QMMultipleTabTitleBtn"], @"texts": @[@"直播"], @"action": @"hide" },
        @{ @"id": @"tab_hall", @"group": @"顶部", @"enabled": @YES,
           @"classes": @[@"QMMultipleTabTitleBtn"], @"texts": @[@"乐馆"], @"action": @"hide" },
        // 搜索框里的热搜词轮播（搜索框本体永久保护）
        @{ @"id": @"hotwords", @"group": @"顶部", @"enabled": @YES,
           @"classes": @[@"QMRecommendWordRollView"], @"action": @"hide" },
        // 会员卡运营位 / 我的页顶部图标
        @{ @"id": @"cash", @"group": @"我的", @"enabled": @YES,
           @"texts": @[@"领现金"], @"action": @"hide" },
        @{ @"id": @"task_center", @"group": @"我的", @"enabled": @YES,
           @"texts": @[@"任务中心"], @"action": @"hide" },
    ];
}

#pragma mark - QMRules

@interface QMRules ()
@property (nonatomic, strong) NSMutableArray<QMRule *> *rules;
@property (nonatomic, strong) NSMutableArray<NSString *> *whitelist;      // 允许显示的 cell 类名
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *discovered; // 采集到的板块
@property (nonatomic, assign) NSUInteger hitCount;
@end

@implementation QMRules

+ (instancetype)shared {
    static QMRules *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [QMRules new]; });
    return s;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        // 固定区域规则
        NSArray *saved = [d arrayForKey:kQMRulesKey];
        if (!saved) saved = QMDefaultRuleDicts();
        NSMutableArray *arr = [NSMutableArray array];
        for (id obj in saved) {
            if ([obj isKindOfClass:[NSDictionary class]]) [arr addObject:[QMRule ruleWithDict:obj]];
        }
        _rules = arr;
        // 白名单：首次装留空 = 不过滤（绝不误伤），采集后由用户自己勾选。
        // 白名单为空时 cellAllowed 恒返回 YES，页面保持原样，直到用户第一次选择。
        NSArray *wl = [d arrayForKey:kQMWhitelistKey];
        if (!wl) wl = @[];
        _whitelist = [NSMutableArray arrayWithArray:wl];
        // 采集记录
        NSArray *disc = [d arrayForKey:kQMDiscoveredKey];
        _discovered = [NSMutableArray arrayWithArray:(disc ?: @[])];
        // 开关：默认开启白名单模式，但白名单为空时不会隐藏任何东西（安全）
        _enabled = [d objectForKey:kQMEnabledKey] ? [d boolForKey:kQMEnabledKey] : YES;
        _whitelistMode = [d objectForKey:kQMWLModeKey] ? [d boolForKey:kQMWLModeKey] : YES;
        _hitCount = [d integerForKey:kQMHitCountKey];
    }
    return self;
}

- (void)saveRules {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSMutableArray *dicts = [NSMutableArray array];
    for (QMRule *r in _rules) [dicts addObject:[r dictValue]];
    [d setObject:dicts forKey:kQMRulesKey];
}
- (void)saveWhitelist {
    [[NSUserDefaults standardUserDefaults] setObject:_whitelist forKey:kQMWhitelistKey];
}
- (void)saveDiscovered {
    [[NSUserDefaults standardUserDefaults] setObject:_discovered forKey:kQMDiscoveredKey];
}

- (NSArray<QMRule *> *)allRules { return self.rules; }
- (void)setRule:(QMRule *)rule enabled:(BOOL)enabled { rule.enabled = enabled; [self saveRules]; }
- (void)restoreDefaults {
    NSMutableArray *arr = [NSMutableArray array];
    for (NSDictionary *d in QMDefaultRuleDicts()) [arr addObject:[QMRule ruleWithDict:d]];
    _rules = arr;
    [self saveRules];
}
- (void)setEnabled:(BOOL)enabled {
    _enabled = enabled;
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kQMEnabledKey];
}
- (void)setWhitelistMode:(BOOL)on {
    _whitelistMode = on;
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kQMWLModeKey];
}
- (void)resetHitCount {
    self.hitCount = 0;
    [[NSUserDefaults standardUserDefaults] setInteger:0 forKey:kQMHitCountKey];
}

#pragma mark - 白名单逻辑

- (BOOL)cellAllowed:(NSString *)cls {
    if (!cls) return NO;
    // 白名单为空 = 不过滤（首次安装安全，不会白屏）
    if (self.whitelist.count == 0) return YES;
    for (NSString *allowed in self.whitelist) {
        if ([cls isEqualToString:allowed]) return YES;
        // 子类匹配：白名单里是父类，实际 cell 是子类也算允许
        Class c = NSClassFromString(allowed);
        Class actual = NSClassFromString(cls);
        if (c && actual && [actual isSubclassOfClass:c]) return YES;
    }
    return NO;
}

- (void)setCellClass:(NSString *)cls allowed:(BOOL)allowed {
    if (!cls.length) return;
    BOOL has = [self.whitelist containsObject:cls];
    if (allowed && !has) [self.whitelist addObject:cls];
    if (!allowed && has) [self.whitelist removeObject:cls];
    [self saveWhitelist];
}

- (void)clearWhitelist {
    [self.whitelist removeAllObjects];
    [self saveWhitelist];
}

- (NSArray<QMDiscoveredCell *> *)discoveredCells {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *d in self.discovered) {
        QMDiscoveredCell *c = [QMDiscoveredCell new];
        c.className  = d[@"class"] ?: @"";
        c.feature    = d[@"feature"] ?: @"";
        c.key        = d[@"key"] ?: QMKeyForCell(c.className, c.feature);
        c.sampleText = d[@"text"] ?: @"";
        c.count      = [d[@"count"] unsignedIntegerValue];
        [out addObject:c];
    }
    return out;
}

- (void)recordCellClass:(NSString *)cls feature:(NSString *)feature text:(NSString *)text {
    if (!cls.length) return;
    if ([cls isEqualToString:@"UITableViewCell"]) return;
    NSString *key = QMKeyForCell(cls, feature);
    for (NSInteger i = 0; i < (NSInteger)self.discovered.count; i++) {
        NSMutableDictionary *d = [self.discovered[i] mutableCopy];
        // 用 key（特征优先）去重，同一个板块的不同 cell 聚合
        if ([[d[@"key"] ?: d[@"class"] description] isEqualToString:key]) {
            d[@"count"] = @([d[@"count"] unsignedIntegerValue] + 1);
            if (text.length && ![d[@"text"] length]) d[@"text"] = text;
            self.discovered[i] = d;
            [self saveDiscovered];
            return;
        }
    }
    [self.discovered addObject:@{ @"class": cls, @"feature": feature ?: @"",
                                  @"key": key, @"text": text ?: @"", @"count": @1 }];
    [self saveDiscovered];
}

- (void)selectAllDiscovered {
    for (NSDictionary *d in self.discovered) {
        NSString *key = d[@"key"] ?: d[@"class"];
        if (key.length && ![self.whitelist containsObject:key]) [self.whitelist addObject:key];
    }
    [self saveWhitelist];
}

@end

#pragma mark - 视图遍历与隐藏（固定区域黑名单）

static char kQMHiddenMarkKey;
static void QMMarkHidden(UIView *v) {
    if (v) objc_setAssociatedObject(v, &kQMHiddenMarkKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL QMIsProtected(UIView *v) {
    if (!v) return YES;
    if ([v isKindOfClass:[UIWindow class]]) return YES;
    if ([v isKindOfClass:[UINavigationBar class]]) return YES;
    if ([v isKindOfClass:[UITabBar class]]) return YES;
    NSString *cls = NSStringFromClass([v class]);
    if ([cls hasPrefix:@"QMDeclutter"]) return YES;
    if ([cls containsString:@"QMNavSearchBar"]) return YES;  // 搜索框永久保护
    CGSize screen = [UIScreen mainScreen].bounds.size;
    CGRect f = v.frame;
    if (f.size.width >= screen.width * 0.95 && f.size.height >= screen.height * 0.8) return YES;
    return NO;
}

static void QMWalkAndHide(UIView *v, QMRules *rules, int depth, BOOL *changed) {
    if (!v || depth > 32) return;
    if (!QMIsProtected(v) && !v.hidden) {
        for (QMRule *r in rules.allRules) {
            if (!r.enabled || ![r matchesView:v]) continue;
            if (r.action == QMActionHide) {
                v.hidden = YES;
                QMMarkHidden(v);
            } else if (v.superview && !v.superview.hidden) {
                v.superview.hidden = YES;
                QMMarkHidden(v.superview);
            }
            rules.hitCount += 1;
            *changed = YES;
            break;
        }
    }
    for (UIView *sub in v.subviews) QMWalkAndHide(sub, rules, depth + 1, changed);
}

#pragma mark - cell 采集 + 白名单过滤（hook heightForRow）

static NSMutableSet<NSString *> *QMHookedDelegates;
static NSMutableDictionary<NSString *, NSValue *> *QMOrigHeightIMP;

static CGFloat QMHeightHook(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    NSString *key = NSStringFromClass([self class]);
    NSValue *boxed = QMOrigHeightIMP[key];
    IMP orig = boxed ? (IMP)[boxed pointerValue] : NULL;
    CGFloat h = orig ? ((CGFloat (*)(id, SEL, UITableView *, NSIndexPath *))orig)(self, _cmd, tv, ip) : 0;

    QMRules *rules = [QMRules shared];
    if (!rules.enabled) return h;

    @try {
        id ds = tv.dataSource;
        if ([ds respondsToSelector:@selector(tableView:cellForRowAtIndexPath:)]) {
            UITableViewCell *cell = [ds tableView:tv cellForRowAtIndexPath:ip];
            NSString *cls = NSStringFromClass([cell class]);
            NSString *feature = QMFeatureInView(cell.contentView, 0);
            NSString *text = QMFindTextInView(cell.contentView, 0);
            NSString *key = QMKeyForCell(cls, feature);
            // 采集板块（仅 QQ音乐自己的 cell）
            if ([cls hasPrefix:@"QM"] || [cls hasPrefix:@"Channel"]) {
                [rules recordCellClass:cls feature:feature text:text];
            }
            // 白名单模式：key（特征优先）不在白名单 → 压缩高度
            if (rules.whitelistMode && ![rules cellAllowed:key]) {
                return 0.01;
            }
        }
    } @catch (__unused NSException *e) {
        return h;
    }
    return h;
}

static void QMEnsureHeightHooked(UITableView *tv) {
    id delegate = tv.delegate;
    if (!delegate) return;
    NSString *clsName = NSStringFromClass([delegate class]);
    if (![clsName hasPrefix:@"QM"] || [clsName hasPrefix:@"QMDeclutter"]) return;
    if (QMHookedDelegates && [QMHookedDelegates containsObject:clsName]) return;

    SEL sel = @selector(tableView:heightForRowAtIndexPath:);
    if (![delegate respondsToSelector:sel]) return;

    if (!QMHookedDelegates) QMHookedDelegates = [NSMutableSet set];
    if (!QMOrigHeightIMP) QMOrigHeightIMP = [NSMutableDictionary dictionary];
    [QMHookedDelegates addObject:clsName];

    IMP orig = class_getMethodImplementation([delegate class], sel);
    QMOrigHeightIMP[clsName] = [NSValue valueWithPointer:orig];
    class_replaceMethod([delegate class], sel, (IMP)QMHeightHook, "C@:@@");
}

#pragma mark - 窗口 / 应用 / 还原

static NSArray<UIWindow *> *QMAllWindows(void) {
    UIApplication *app = [UIApplication sharedApplication];
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (!w.hidden && w.windowLevel <= UIWindowLevelNormal + 2) [windows addObject:w];
            }
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (windows.count == 0) [windows addObjectsFromArray:app.windows];
#pragma clang diagnostic pop
    return windows;
}

void QMApplyRules(void) {
    QMRules *rules = [QMRules shared];
    if (!rules.enabled) return;
    BOOL changed = NO;
    for (UIWindow *w in QMAllWindows()) {
        QMWalkAndHide(w.rootViewController.view, rules, 0, &changed);
    }
    [[NSUserDefaults standardUserDefaults] setInteger:rules.hitCount forKey:kQMHitCountKey];
}

static void QMRestoreWalk(UIView *v, int depth) {
    if (!v || depth > 32) return;
    if (objc_getAssociatedObject(v, &kQMHiddenMarkKey)) {
        v.hidden = NO;
        objc_setAssociatedObject(v, &kQMHiddenMarkKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (UIView *sub in v.subviews) QMRestoreWalk(sub, depth + 1);
}

void QMRestoreAll(void) {
    for (UIWindow *w in QMAllWindows()) QMRestoreWalk(w.rootViewController.view, 0);
}

#pragma mark - Hook 安装

@interface UIViewController (QMHook)
- (void)qm_viewDidAppear:(BOOL)animated;
@end
@implementation UIViewController (QMHook)
- (void)qm_viewDidAppear:(BOOL)animated {
    [self qm_viewDidAppear:animated];
    NSString *cls = NSStringFromClass([self class]);
    if (![cls hasPrefix:@"QM"] || [cls hasPrefix:@"QMDeclutter"]) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ QMApplyRules(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ QMApplyRules(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ QMApplyRules(); });
}
@end

@interface UITableView (QMHook)
- (void)qm_reloadData;
@end
@implementation UITableView (QMHook)
- (void)qm_reloadData {
    [self qm_reloadData];
    NSString *cls = NSStringFromClass([self class]);
    if (![cls hasPrefix:@"QM"]) return;
    QMEnsureHeightHooked(self);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ QMApplyRules(); });
}
@end

void QMApplyInstallHooks(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method a = class_getInstanceMethod([UIViewController class], @selector(viewDidAppear:));
        Method b = class_getInstanceMethod([UIViewController class], @selector(qm_viewDidAppear:));
        if (a && b) method_exchangeImplementations(a, b);
        Method c = class_getInstanceMethod([UITableView class], @selector(reloadData));
        Method d = class_getInstanceMethod([UITableView class], @selector(qm_reloadData));
        if (c && d) method_exchangeImplementations(c, d);
    });
}
