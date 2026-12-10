#import "QMRules.h"
#import <objc/runtime.h>

static NSString *const kQMRulesKey       = @"com.qmdeclutter.rules.v3";
static NSString *const kQMEnabledKey     = @"com.qmdeclutter.enabled.v3";
static NSString *const kQMWhitelistKey   = @"com.qmdeclutter.whitelist.v3";
static NSString *const kQMExcludedKey    = @"com.qmdeclutter.excluded.v4";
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
        // 注意：纯文本规则必须限定到叶子控件，否则命中容器会整页消失。
        @{ @"id": @"cash", @"group": @"我的", @"enabled": @YES,
           @"classes": @[@"UILabel", @"UIButton", @"YYLabel"],
           @"texts": @[@"领现金"], @"action": @"hide" },
        @{ @"id": @"task_center", @"group": @"我的", @"enabled": @YES,
           @"classes": @[@"UILabel", @"UIButton", @"YYLabel"],
           @"texts": @[@"任务中心"], @"action": @"hide" },
    ];
}

#pragma mark - QMRules

@interface QMRules ()
@property (nonatomic, strong) NSMutableArray<QMRule *> *rules;
@property (nonatomic, strong) NSMutableSet<NSString *> *excluded;         // 用户关掉的板块（v0.3 显式排除）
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
        // 显式排除列表：默认全显示，只有用户主动关掉的板块才隐藏。
        // 迁移：v0.2 的 whitelist 语义是「勾选=显示」，与其互补的集合即「未勾选=隐藏」，
        // 但那会让新页面白屏，故 v0.3 起不再读 whitelist，改用 excluded（关掉的才隐藏）。
        NSArray *ex = [d arrayForKey:kQMExcludedKey];
        _excluded = [NSMutableSet setWithArray:(ex ?: @[])];
        // 迁移清理：删掉旧版 v3 白名单数据，避免残留的旧 dylib 继续按「未勾选=隐藏」压扁 cell。
        [d removeObjectForKey:kQMWhitelistKey];
        [d synchronize];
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
- (void)saveExcluded {
    [[NSUserDefaults standardUserDefaults] setObject:[_excluded allObjects] forKey:kQMExcludedKey];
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

// 显式排除：默认全显示，只有用户主动关掉的板块才隐藏。
// 关键：未知 key（新页面还没采集过）一律返回 YES，杜绝白屏。
- (BOOL)cellAllowed:(NSString *)key {
    if (!key.length) return YES;
    if ([self.excluded containsObject:key]) return NO;
    // 子类匹配：用户关掉的是父类特征，子类板块也一并隐藏
    Class actual = NSClassFromString(key);
    for (NSString *ex in self.excluded) {
        if ([ex isEqualToString:key]) return NO;
        Class c = NSClassFromString(ex);
        if (c && actual && [actual isSubclassOfClass:c]) return NO;
    }
    return YES;
}

- (NSUInteger)excludedCount {
    return self.excluded.count;
}

- (void)setCellClass:(NSString *)key allowed:(BOOL)allowed {
    if (!key.length) return;
    if (allowed) [self.excluded removeObject:key];
    else [self.excluded addObject:key];
    [self saveExcluded];
}

- (void)clearWhitelist {
    [self.excluded removeAllObjects];
    [self saveExcluded];
}

- (void)hideAllDiscovered {
    for (NSDictionary *d in self.discovered) {
        NSString *key = d[@"key"] ?: d[@"class"];
        if (key.length) [self.excluded addObject:key];
    }
    [self saveExcluded];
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
            NSUInteger c = [d[@"count"] unsignedIntegerValue] + 1;
            // 只在整数千位变化时写盘（每 1000 次一次），避免主线程频繁 IO
            if (c % 1000 == 0) {
                d[@"count"] = @(c);
                if (text.length && ![d[@"text"] length]) d[@"text"] = text;
                self.discovered[i] = d;
                [self saveDiscovered];
            }
            return;
        }
    }
    // 新增板块才写盘（种类有限，最多几十次）
    [self.discovered addObject:@{ @"class": cls, @"feature": feature ?: @"",
                                  @"key": key, @"text": text ?: @"", @"count": @1 }];
    [self saveDiscovered];
}

- (void)selectAllDiscovered {
    // 全部显示 = 清空排除列表（兼容面板上的「全选保留」按钮）
    [self.excluded removeAllObjects];
    [self saveExcluded];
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
    // 容器硬保护：列表 / cell / 滚动视图一旦被隐藏，整页就空白了。
    // 这些只能隐藏它们内部的叶子控件，绝不能隐藏自身。
    if ([v isKindOfClass:[UITableView class]] ||
        [v isKindOfClass:[UITableViewCell class]] ||
        [v isKindOfClass:[UICollectionView class]] ||
        [v isKindOfClass:[UICollectionViewCell class]] ||
        [v isKindOfClass:[UIScrollView class]]) return YES;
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
            } else if (v.superview && !v.superview.hidden && !QMIsProtected(v.superview)) {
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

#pragma mark - cell 采集 + 白名单过滤

// 设计要点（修复 10:12 的卡死 + 闪退）：
//  1. 绝不在 heightForRow 里调用 cellForRow / 遍历子视图 / 写沙盒 —— 那会让主线程在
//     每次高度计算时重入重建 cell，下拉刷新时直接卡死。
//  2. 采集改到 cellForRow 环节（cell 本来就要创建），只做轻量记录。
//  3. cell -> key 的映射缓存在关联对象上，heightForRow 只读这个缓存，O(1)。
//  4. class_replaceMethod 的类型编码：CGFloat 在 arm64 是 double，必须用 "d@:@@"，
//     之前写成 "C@:@@"（unsigned char）导致返回值错乱 → 崩溃。
//
// 说明：hook 的是 dataSource 的 cellForRow（创建 cell 时）+ delegate 的 heightForRow。
// 两者都在 QQ音乐自己的 QM* 类上，且各 hook 一次。

static char kQMCellKeyKey;   // 关联到 cell：该 cell 的白名单 key
// indexPath -> key 缓存（per tableView）。height 查询只读它，绝不重建 cell。
static NSMapTable<UITableView *, NSMutableDictionary *> *QMKeyCacheByTable;
static NSMutableSet<NSString *> *QMHookedDelegates;
static NSMutableSet<NSString *> *QMHookedDataSources;
static NSMutableDictionary<NSString *, NSValue *> *QMOrigHeightIMP;
static NSMutableDictionary<NSString *, NSValue *> *QMOrigCellIMP;

// hook dataSource: tableView:cellForRowAtIndexPath: —— 轻量采集，不写盘（record 内部去重且低频写）
static id QMDataSourceCellHook(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    // 用 NSInvocation 无法拿到编译器生成的 super，这里改走 method 的直接签名调用：
    // 通过保存在 QMOrigCellIMP 里的原始 IMP 调用。
    IMP orig = NULL;
    NSString *clsName = NSStringFromClass([self class]);
    NSValue *boxed = QMOrigCellIMP[clsName];
    if (boxed) orig = (IMP)[boxed pointerValue];

    UITableViewCell *cell = nil;
    if (orig) {
        cell = ((UITableViewCell *(*)(id, SEL, UITableView *, NSIndexPath *))orig)(self, _cmd, tv, ip);
    }
    if (!cell) return nil;

    @try {
        NSString *ccls = NSStringFromClass([cell class]);
        if ([ccls hasPrefix:@"QM"] || [ccls hasPrefix:@"Channel"]) {
            NSString *feature = QMFeatureInView(cell.contentView, 0);
            NSString *key = QMKeyForCell(ccls, feature);
            objc_setAssociatedObject(cell, &kQMCellKeyKey, key, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            // 按 indexPath 缓存，供 height 查询 O(1) 读取
            if (!QMKeyCacheByTable) {
                QMKeyCacheByTable = [NSMapTable weakToStrongObjectsMapTable];
            }
            NSMutableDictionary *byIndex = [QMKeyCacheByTable objectForKey:tv];
            if (!byIndex) {
                byIndex = [NSMutableDictionary dictionary];
                [QMKeyCacheByTable setObject:byIndex forKey:tv];
            }
            if (ip) [byIndex setObject:key forKey:ip];
            NSString *text = QMFindTextInView(cell.contentView, 0);
            [[QMRules shared] recordCellClass:ccls feature:feature text:text];
        }
    } @catch (__unused NSException *e) {
        // 采集失败绝不影响 cell 正常返回
    }
    return cell;
}

// hook delegate: tableView:heightForRowAtIndexPath: —— 只读关联缓存，绝不重建 cell
static CGFloat QMHeightHook(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    NSString *clsName = NSStringFromClass([self class]);
    NSValue *boxed = QMOrigHeightIMP[clsName];
    IMP orig = boxed ? (IMP)[boxed pointerValue] : NULL;
    CGFloat h = orig ? ((CGFloat (*)(id, SEL, UITableView *, NSIndexPath *))orig)(self, _cmd, tv, ip) : 0;

    QMRules *rules = [QMRules shared];
    if (!rules.enabled || !rules.whitelistMode) return h;
    // 最强兜底：用户没拉黑任何板块时，一律返回原始高度，彻底杜绝白屏。
    if ([rules excludedCount] == 0) return h;

    @try {
        // 只读 indexPath 缓存，绝不调用 cellForRow / 遍历 / 写盘。
        NSString *key = [[QMKeyCacheByTable objectForKey:tv] objectForKey:ip];
        if (key.length && ![rules cellAllowed:key]) return 0.01;
    } @catch (__unused NSException *e) {
        return h;
    }
    return h;
}

static void QMEnsureTableViewHooked(UITableView *tv) {
    QMRules *rules = [QMRules shared];
    if (!rules.whitelistMode) return;

    if (!QMHookedDelegates) QMHookedDelegates = [NSMutableSet set];
    if (!QMHookedDataSources) QMHookedDataSources = [NSMutableSet set];
    if (!QMOrigHeightIMP) QMOrigHeightIMP = [NSMutableDictionary dictionary];
    if (!QMOrigCellIMP) QMOrigCellIMP = [NSMutableDictionary dictionary];

    id delegate = tv.delegate;
    if (delegate) {
        NSString *dn = NSStringFromClass([delegate class]);
        if ([dn hasPrefix:@"QM"] && ![dn hasPrefix:@"QMDeclutter"] &&
            ![QMHookedDelegates containsObject:dn]) {
            SEL sel = @selector(tableView:heightForRowAtIndexPath:);
            if ([delegate respondsToSelector:sel]) {
                // 用实例方法：先取本类实现（可能继承自父类），保存为 orig，
                // class_replaceMethod 会在本类插入/替换，orig 保持原始实现。
                Method m = class_getInstanceMethod([delegate class], sel);
                IMP orig = method_getImplementation(m);
                QMOrigHeightIMP[dn] = [NSValue valueWithPointer:orig];
                class_replaceMethod([delegate class], sel, (IMP)QMHeightHook, "d@:@@");
                [QMHookedDelegates addObject:dn];
            }
        }
    }

    id dataSource = tv.dataSource;
    if (dataSource) {
        NSString *sn = NSStringFromClass([dataSource class]);
        if ([sn hasPrefix:@"QM"] && ![sn hasPrefix:@"QMDeclutter"] &&
            ![QMHookedDataSources containsObject:sn]) {
            SEL sel = @selector(tableView:cellForRowAtIndexPath:);
            if ([dataSource respondsToSelector:sel]) {
                Method m = class_getInstanceMethod([dataSource class], sel);
                IMP orig = method_getImplementation(m);
                QMOrigCellIMP[sn] = [NSValue valueWithPointer:orig];
                class_replaceMethod([dataSource class], sel, (IMP)QMDataSourceCellHook, "@@:@@");
                [QMHookedDataSources addObject:sn];
            }
        }
    }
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
    QMEnsureTableViewHooked(self);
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
