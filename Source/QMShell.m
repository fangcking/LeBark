#import "QMShell.h"
#import <objc/runtime.h>

#pragma mark - 提取到的数据

@interface QMShellData : NSObject
@property (nonatomic, copy) NSString *nickname;
@property (nonatomic, copy) NSString *vipText;
@property (nonatomic, strong) UIImage *avatar;
@property (nonatomic, strong) NSArray<UIImage *> *covers;
@property (nonatomic, strong) NSArray<NSString *> *tileTexts;
@property (nonatomic, strong) NSArray<NSString *> *allTexts;
@end

@implementation QMShellData
@end

// 异步图片经常在第一次提取时还没到位。重绘时用旧数据补齐缺失项，
// 避免后一次提取把已经抓到的头像/封面又擦成灰色占位。
static QMShellData *QMMergeShellData(QMShellData *fresh, QMShellData *stored) {
    if (!fresh) return stored;
    if (!stored) return fresh;
    if (!fresh.nickname.length) fresh.nickname = stored.nickname;
    if (!fresh.vipText.length) fresh.vipText = stored.vipText;
    if (!fresh.avatar) fresh.avatar = stored.avatar;
    if (fresh.covers.count < 3 && stored.covers.count) {
        NSMutableArray *merged = [fresh.covers mutableCopy] ?: [NSMutableArray array];
        for (UIImage *img in stored.covers) {
            if (merged.count >= 3) break;
            if (![merged containsObject:img]) [merged addObject:img];
        }
        fresh.covers = merged;
    }
    return fresh;
}

#pragma mark - 通用视图收集

static void QMCollectViews(UIView *v,
                           NSMutableArray<UILabel *> *labels,
                           NSMutableArray<UIImageView *> *images,
                           NSMutableArray<UIView *> *all,
                           int depth) {
    if (!v || depth > 14) return;
    // 关键：跳过我们自己的自绘覆盖层，否则点击转发/数据提取都会命中自绘层的假控件，
    // 造成「自绘按钮 → 转发 → 又点自绘按钮」无限递归而闪退。
    NSString *cls = NSStringFromClass([v class]);
    if ([cls rangeOfString:@"QMShellView"].location != NSNotFound) return;
    [all addObject:v];
    if ([v isKindOfClass:[UILabel class]]) {
        UILabel *l = (UILabel *)v;
        if (l.text.length) [labels addObject:l];
    }
    if ([v isKindOfClass:[UIImageView class]]) {
        UIImageView *iv = (UIImageView *)v;
        // 不能只收 iv.image 非空的：QQ音乐的头像/封面大量用 layer.contents 或
        // YYAnimatedImageView.currentFrame 显示，image 属性本身是 nil。
        // 全部收进来，后面用 QMVisibleImage 统一取真正显示的图。
        if (!iv.hidden && iv.alpha > 0.01 && CGRectGetWidth(iv.bounds) > 1 && CGRectGetHeight(iv.bounds) > 1) {
            [images addObject:iv];
        }
    }
    for (UIView *sub in v.subviews) QMCollectViews(sub, labels, images, all, depth + 1);
}

static BOOL QMClassContains(UIView *v, NSString *fragment) {
    NSString *cls = NSStringFromClass([v class]);
    return [cls rangeOfString:fragment options:NSCaseInsensitiveSearch].location != NSNotFound;
}

static NSArray<UIView *> *QMFindAll(NSArray<UIView *> *views, NSString *fragment) {
    NSMutableArray *out = [NSMutableArray array];
    for (UIView *v in views) if (QMClassContains(v, fragment)) [out addObject:v];
    return out;
}

// 收集某个视图子树内的标签文字 / 图片
static void QMSubtree(UIView *root,
                      NSMutableArray<UILabel *> *labels,
                      NSMutableArray<UIImageView *> *images) {
    NSMutableArray *all = [NSMutableArray array];
    QMCollectViews(root, labels, images, all, 0);
}

#pragma mark - 数据提取辅助

// 取 ImageView 真正显示出来的图：UIView 自带 / YYAnimatedImageView 的 layer.contents / currentFrame
static UIImage *QMVisibleImage(UIImageView *iv) {
    if (!iv) return nil;
    if (iv.image) return iv.image;
    id contents = iv.layer.contents;
    if ([contents isKindOfClass:[UIImage class]]) return (UIImage *)contents;
    if (contents) {
        CGImageRef cg = (__bridge CGImageRef)contents;
        if (cg && CFGetTypeID(cg) == CGImageGetTypeID()) return [UIImage imageWithCGImage:cg];
    }
    UIImage *frame = nil;
    @try { frame = [iv valueForKey:@"currentFrame"]; } @catch (__unused NSException *e) {}
    if ([frame isKindOfClass:[UIImage class]]) return frame;
    return nil;
}

// template 图（箭头 / 图标）不能当头像或封面
static BOOL QMTemplateImage(UIImageView *iv) {
    UIImage *img = QMVisibleImage(iv);
    return img && img.renderingMode == UIImageRenderingModeAlwaysTemplate;
}

static CGRect QMFrameIn(UIView *v, UIView *root) {
    return [v convertRect:v.bounds toView:root];
}

// 昵称候选：排除所有已知的运营/入口文案
static BOOL QMIsNickname(NSString *t) {
    if (t.length < 1 || t.length > 20) return NO;
    NSArray *ban = @[@"VIP", @"绿钻", @"会员", @"领现金", @"勋章", @"自定义", @"布局",
                     @"设置", @"消息", @"金币", @"任务", @"装扮", @"登录", @"注册",
                     @"立即", @"开通", @"续费", @"福利", @"活动", @"下载", @"更多",
                     @"推荐", @"广场", @"直播", @"商城", @"听书", @"K歌", @"游戏",
                     @"歌单", @"收藏", @"已购", @"喜欢", @"最近", @"音乐馆"];
    for (NSString *b in ban) {
        if ([t rangeOfString:b].location != NSNotFound) return NO;
    }
    return YES;
}

#pragma mark - 数据提取

static QMShellData *QMExtractData(UIView *root) {
    QMShellData *data = [QMShellData new];
    if (!root) return data;

    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    NSMutableArray<UIImageView *> *images = [NSMutableArray array];
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    QMCollectViews(root, labels, images, all, 0);

    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (UILabel *l in labels) [texts addObject:l.text];
    data.allTexts = texts;

    // ---- 昵称：优先官方 QMIdentityNicknameLabel（类名即语义，最稳） ----
    Class nickCls = NSClassFromString(@"QMIdentityNicknameLabel");
    for (UIView *v in all) {
        if (nickCls && [v isKindOfClass:nickCls] && [v isKindOfClass:[UILabel class]]) {
            NSString *t = ((UILabel *)v).text;
            if (t.length) { data.nickname = t; break; }
        }
    }
    // ---- 兜底：按屏幕 y 排序，取顶部区域里字号最大的合格文字 ----
    NSMutableArray<UILabel *> *cands = [NSMutableArray array];
    for (UILabel *l in labels) {
        CGRect f = QMFrameIn(l, root);
        if (f.origin.y > 300 || f.size.width < 40) continue;
        if (l.font.pointSize < 14) continue;
        if (!QMIsNickname(l.text)) continue;
        [cands addObject:l];
    }
    [cands sortUsingComparator:^NSComparisonResult(UILabel *a, UILabel *b) {
        CGRect fa = QMFrameIn(a, root), fb = QMFrameIn(b, root);
        if (fa.origin.y < fb.origin.y - 20) return NSOrderedAscending;
        if (fa.origin.y > fb.origin.y + 20) return NSOrderedDescending;
        return b.font.pointSize > a.font.pointSize ? NSOrderedDescending : NSOrderedAscending;
    }];
    if (!data.nickname.length) data.nickname = cands.firstObject.text;

    // ---- VIP / 会员状态：优先「会员还有N天到期」，其次 VIP / 绿钻 ----
    for (UILabel *l in labels) {
        if ([l.text rangeOfString:@"会员还有"].location != NSNotFound &&
            [l.text rangeOfString:@"到期"].location != NSNotFound) {
            data.vipText = l.text;
            break;
        }
    }
    if (!data.vipText.length) {
        for (UILabel *l in labels) {
            CGRect f = QMFrameIn(l, root);
            if (f.origin.y > 320) continue;
            if ([l.text rangeOfString:@"VIP"].location != NSNotFound ||
                [l.text rangeOfString:@"绿钻"].location != NSNotFound) {
                data.vipText = l.text;
                break;
            }
        }
    }

    // ---- 头像：用户卡左侧，WithKeyInfo / QMSDWebImageView 优先 ----
    UIImageView *avatar = nil;
    CGFloat bestScore = -CGFLOAT_MAX;
    for (UIImageView *iv in images) {
        if (QMTemplateImage(iv)) continue;
        CGRect f = QMFrameIn(iv, root);
        if (f.origin.x > 100 || f.origin.y < 110 || f.origin.y > 230) continue;
        if (f.size.width < 36 || f.size.width > 120) continue;
        UIImage *img = QMVisibleImage(iv);
        if (!img) continue;
        CGSize s = img.size;
        if (s.width < 40 || s.height < 40) continue;
        if (s.width / s.height < 0.75 || s.width / s.height > 1.33) continue;
        NSString *cls = NSStringFromClass([iv class]);
        CGFloat score = ([cls rangeOfString:@"WithKeyInfo"].location != NSNotFound ? 1000 : 0)
                      + ([cls rangeOfString:@"WebImageView"].location != NSNotFound ? 800 : 0)
                      + 120 - f.origin.x - f.origin.y * 0.05;
        if (score > bestScore) { bestScore = score; avatar = iv; }
    }
    data.avatar = QMVisibleImage(avatar);

    // ---- 封面 ----
    // 诊断确认：官方三张卡片的封面是 tile 区 y≈165 处、宽高约 90 的方图；
    // 头像虽然也在 y≈162，但只有 50 宽，用 70 的宽度门槛即可排除。
    // 另外优先从 RecentPlay / CardTile / NicheSongList 容器里取，
    // 这些容器即使在屏幕外也能拿到已加载的封面。
    NSMutableArray<UIImageView *> *priority = [NSMutableArray array];
    NSMutableArray<UIView *> *containers = [NSMutableArray array];
    for (NSString *frag in @[@"RecentPlay", @"CardTile", @"NicheSongList", @"SongListCard"]) {
        [containers addObjectsFromArray:QMFindAll(all, frag)];
    }
    for (UIView *box in containers) {
        NSMutableArray<UILabel *> *tl = [NSMutableArray array];
        NSMutableArray<UIImageView *> *ti = [NSMutableArray array];
        QMSubtree(box, tl, ti);
        for (UIImageView *iv in ti) {
            if ([priority containsObject:iv] || QMTemplateImage(iv)) continue;
            UIImage *img = QMVisibleImage(iv);
            if (!img || img.size.width < 80 || img.size.height < 80) continue;
            CGFloat ratio = img.size.width / img.size.height;
            if (ratio < 0.7 || ratio > 1.4) continue;
            [priority addObject:iv];
        }
    }

    NSMutableArray<UIImageView *> *coverCands = [NSMutableArray array];
    if (priority.count >= 3) {
        [coverCands addObjectsFromArray:priority];
    } else {
        CGFloat pageW = root.bounds.size.width;
        for (UIImageView *iv in images) {
            if (QMTemplateImage(iv)) continue;
            CGRect f = QMFrameIn(iv, root);
            if (f.origin.y < 140 || f.origin.y > 260) continue;
            if (f.size.width < 70 || f.size.height < 70) continue;   // 排除 50x50 头像
            if (f.size.width > pageW * 0.6) continue;                // 排除整卡背景图
            UIImage *img = QMVisibleImage(iv);
            if (!img || img.size.width < 80 || img.size.height < 80) continue;
            CGFloat ratio = img.size.width / img.size.height;
            if (ratio < 0.7 || ratio > 1.4) continue;
            [coverCands addObject:iv];
        }
        for (UIImageView *iv in priority) {
            if (![coverCands containsObject:iv]) [coverCands addObject:iv];
        }
    }
    [coverCands sortUsingComparator:^NSComparisonResult(UIImageView *a, UIImageView *b) {
        CGRect fa = QMFrameIn(a, root), fb = QMFrameIn(b, root);
        return fa.origin.x < fb.origin.x ? NSOrderedAscending : NSOrderedDescending;
    }];
    NSMutableArray<UIImage *> *covers = [NSMutableArray array];
    NSInteger lastX = -1000;
    for (UIImageView *iv in coverCands) {
        CGRect f = QMFrameIn(iv, root);
        if (fabs(f.origin.x - lastX) < 40) continue;  // 同一列只取一张
        UIImage *img = QMVisibleImage(iv);
        if (img) { [covers addObject:img]; lastX = f.origin.x; }
        if (covers.count >= 3) break;
    }
    data.covers = covers;

    // ---- tile 文字：collect 所有卡片类视图内的文字（诊断用） ----
    NSMutableArray<NSString *> *tileTexts = [NSMutableArray array];
    NSArray<UIView *> *tiles = QMFindAll(all, @"CardTile");
    if (tiles.count < 3) tiles = QMFindAll(all, @"NicheSongList");
    for (UIView *tile in tiles) {
        NSMutableArray<UILabel *> *tl = [NSMutableArray array];
        NSMutableArray<UIImageView *> *ti = [NSMutableArray array];
        QMSubtree(tile, tl, ti);
        for (UILabel *l in tl) if (l.text.length) [tileTexts addObject:l.text];
    }
    data.tileTexts = tileTexts;
    return data;
}

#pragma mark - 点击转发：把事件送回官方对应控件

static id QMTryValue(id obj, NSString *key) {
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

// 按 selector 的真实参数个数调用，避免 sendAction:to:from:forEvent: 在
// 1 参 / 2 参私有 action 上因 event 为 nil 或参数不匹配而崩溃。
static NSUInteger QMSendAction(id target, SEL sel, id sender, UIEvent *event) {
    if (!target || !sel || ![target respondsToSelector:sel]) return 0;
    NSMethodSignature *sig = [target methodSignatureForSelector:sel];
    if (!sig || sig.numberOfArguments < 2 || sig.numberOfArguments > 4) return 0;
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
    [inv setTarget:target];
    [inv setSelector:sel];
    if (sig.numberOfArguments >= 3) {
        id arg = sender;
        [inv setArgument:&arg atIndex:2];
    }
    if (sig.numberOfArguments >= 4) {
        id arg = event;
        [inv setArgument:&arg atIndex:3];
    }
    @try { [inv invoke]; return 1; }
    @catch (__unused NSException *e) { return 0; }
}

// iOS 15/16 手势 target 存储位置不一致，两个 key 都试。
static NSArray *QMGestureEntries(UIGestureRecognizer *g) {
    for (NSString *key in @[@"_targets", @"_targetActions"]) {
        id v = QMTryValue(g, key);
        if ([v isKindOfClass:[NSArray class]] && [(NSArray *)v count]) return (NSArray *)v;
    }
    return @[];
}

static NSString *QMEntrySelectorName(id entry) {
    id a = QMTryValue(entry, @"_action") ?: QMTryValue(entry, @"action");
    if ([a isKindOfClass:[NSString class]]) return (NSString *)a;
    if ([a isKindOfClass:[NSValue class]]) {
        SEL sel = (SEL)[(NSValue *)a pointerValue];
        return sel ? NSStringFromSelector(sel) : nil;
    }
    return nil;
}

static NSUInteger QMInvokeGesture(UIGestureRecognizer *g) {
    if (!g.enabled) return 0;
    // 只模拟 tap 类手势；pan / longPress 的 action 常依赖真实 touch 状态，强行触发容易崩。
    NSString *gcls = [NSStringFromClass([g class]) lowercaseString];
    if (![g isKindOfClass:[UITapGestureRecognizer class]] &&
        [gcls rangeOfString:@"tap"].location == NSNotFound) return 0;
    NSArray *entries = QMGestureEntries(g);
    if (!entries.count) return 0;
    NSInteger prev = g.state;
    @try { [g setValue:@(UIGestureRecognizerStateRecognized) forKey:@"state"]; } @catch (__unused NSException *e) {}
    NSUInteger fired = 0;
    for (id entry in entries) {
        id target = QMTryValue(entry, @"_target") ?: QMTryValue(entry, @"target");
        NSString *name = QMEntrySelectorName(entry);
        if (!target || !name.length) continue;
        fired += QMSendAction(target, NSSelectorFromString(name), g, nil);
    }
    @try { [g setValue:@(prev) forKey:@"state"]; } @catch (__unused NSException *e) {}
    return fired;
}

// 很多 tile / cell 的点击走 tableView:didSelectRowAtIndexPath: 或
// collectionView:didSelectItemAtIndexPath:，没有 UIControl 也没有手势 target。
static BOOL QMInvokeCellSelection(UIView *v) {
    UIView *cell = nil;
    for (UIView *cur = v; cur && !cell; cur = cur.superview) {
        if ([cur isKindOfClass:[UITableViewCell class]] || [cur isKindOfClass:[UICollectionViewCell class]]) cell = cur;
    }
    if (!cell) return NO;
    for (UIView *ancestor = cell.superview; ancestor; ancestor = ancestor.superview) {
        if ([ancestor isKindOfClass:[UITableView class]] && [cell isKindOfClass:[UITableViewCell class]]) {
            UITableView *table = (UITableView *)ancestor;
            NSIndexPath *path = [table indexPathForCell:(UITableViewCell *)cell];
            if (!path || !table.allowsSelection) return NO;
            id<UITableViewDelegate> delegate = table.delegate;
            if ([delegate respondsToSelector:@selector(tableView:willSelectRowAtIndexPath:)]) {
                NSIndexPath *wanted = [delegate tableView:table willSelectRowAtIndexPath:path];
                if (!wanted) return NO;
                path = wanted;
            }
            [table selectRowAtIndexPath:path animated:NO scrollPosition:UITableViewScrollPositionNone];
            if ([delegate respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)]) {
                [delegate tableView:table didSelectRowAtIndexPath:path];
                return YES;
            }
        }
        if ([ancestor isKindOfClass:[UICollectionView class]] && [cell isKindOfClass:[UICollectionViewCell class]]) {
            UICollectionView *collection = (UICollectionView *)ancestor;
            NSIndexPath *path = [collection indexPathForCell:(UICollectionViewCell *)cell];
            if (!path || !collection.allowsSelection) return NO;
            id<UICollectionViewDelegate> delegate = collection.delegate;
            if ([delegate respondsToSelector:@selector(collectionView:shouldSelectItemAtIndexPath:)] &&
                ![delegate collectionView:collection shouldSelectItemAtIndexPath:path]) return NO;
            [collection selectItemAtIndexPath:path animated:NO scrollPosition:UICollectionViewScrollPositionNone];
            if ([delegate respondsToSelector:@selector(collectionView:didSelectItemAtIndexPath:)]) {
                [delegate collectionView:collection didSelectItemAtIndexPath:path];
                return YES;
            }
        }
    }
    return NO;
}

// 触发一个官方 view 上的动作：UIControl -> 手势 -> cell 代理。
static NSUInteger QMInvokeViewActions(UIView *v) {
    NSUInteger fired = 0;
    if ([v isKindOfClass:[UIControl class]]) {
        UIControl *c = (UIControl *)v;
        if (c.enabled && c.allTargets.count) {
            @try { [c sendActionsForControlEvents:UIControlEventTouchUpInside]; fired++; }
            @catch (__unused NSException *e) {}
        }
    }
    for (UIGestureRecognizer *g in v.gestureRecognizers) {
        fired += QMInvokeGesture(g);
    }
    if (QMInvokeCellSelection(v)) fired++;
    return fired;
}

static NSUInteger QMInvokeControl(UIView *v) {
    if (!v) return 0;
    UIView *cur = v;
    for (int i = 0; i < 8 && cur; i++) {
        NSUInteger n = QMInvokeViewActions(cur);
        if (n > 0) return n;
        cur = cur.superview;
    }
    return 0;
}

// 按候选关键字依次找官方 label（先精确、再包含），触发其所在控件。
// 绝不按固定坐标兜底——之前"喜欢"按坐标点到了会员中心卡片。
static BOOL QMForwardTapToKeywords(NSArray<NSString *> *keywords) {
    UIViewController *vc = [QMShell hostViewController];
    if (!vc) return NO;
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    NSMutableArray<UIImageView *> *images = [NSMutableArray array];
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    QMCollectViews(vc.view, labels, images, all, 0);

    for (NSInteger pass = 0; pass < 2; pass++) {
        for (NSString *keyword in keywords) {
            if (!keyword.length) continue;
            for (UILabel *l in labels) {
                BOOL match = pass == 0 ? [l.text isEqualToString:keyword]
                                       : ([l.text rangeOfString:keyword].location != NSNotFound);
                if (match && QMInvokeControl(l) > 0) return YES;
            }
        }
    }
    return NO;
}

// 设置齿轮：先按类名找右上角菜单，再按位置找最右侧可点击 view，
// 最后才在宿主 VC 上找无参 menu / setting 方法。不再盲目 hitTest 坐标。
static BOOL QMForwardSettingsTap(void) {
    UIViewController *vc = [QMShell hostViewController];
    if (!vc) return NO;
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    NSMutableArray<UIImageView *> *images = [NSMutableArray array];
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    QMCollectViews(vc.view, labels, images, all, 0);
    CGFloat W = vc.view.bounds.size.width;

    NSMutableArray<UIView *> *named = [NSMutableArray array];
    NSMutableArray<UIView *> *positional = [NSMutableArray array];
    for (UIView *v in all) {
        CGRect f = QMFrameIn(v, vc.view);
        if (f.origin.y > 140 || f.size.width < 18 || f.size.width > 60) continue;
        NSString *cls = NSStringFromClass([v class]);
        BOOL isMenuClass = ([cls rangeOfString:@"Menu" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                            [cls rangeOfString:@"More" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                            [cls rangeOfString:@"Setting" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                            [cls rangeOfString:@"Drawer" options:NSCaseInsensitiveSearch].location != NSNotFound);
        BOOL hasTap = NO;
        for (UIGestureRecognizer *g in v.gestureRecognizers) {
            if ([g isKindOfClass:[UITapGestureRecognizer class]]) { hasTap = YES; break; }
        }
        BOOL actionable = (hasTap || [v isKindOfClass:[UIControl class]]);
        if (isMenuClass && f.origin.x > W - 150 && actionable) [named addObject:v];
        else if (actionable && f.origin.x > W - 110) [positional addObject:v];
    }
    [named sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        return QMFrameIn(a, vc.view).origin.x > QMFrameIn(b, vc.view).origin.x ? NSOrderedAscending : NSOrderedDescending;
    }];
    [positional sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        return QMFrameIn(a, vc.view).origin.x > QMFrameIn(b, vc.view).origin.x ? NSOrderedAscending : NSOrderedDescending;
    }];
    for (UIView *v in [[named arrayByAddingObjectsFromArray:positional] copy]) {
        if (QMInvokeControl(v) > 0) return YES;
    }

    NSArray *patterns = @[@"settingbutton", @"morebutton", @"menubutton", @"showmenu",
                          @"opendrawer", @"settingsclick", @"menusclick"];
    unsigned int count = 0;
    Method *methods = class_copyMethodList([vc class], &count);
    BOOL done = NO;
    for (unsigned int i = 0; i < count && !done; i++) {
        NSString *name = NSStringFromSelector(method_getName(methods[i]));
        if ([name rangeOfString:@":"].location != NSNotFound) continue;
        NSString *lower = [name lowercaseString];
        for (NSString *p in patterns) {
            if ([lower rangeOfString:p].location != NSNotFound) {
                done = QMSendAction(vc, NSSelectorFromString(name), nil, nil) > 0;
                break;
            }
        }
    }
    free(methods);
    return done;
}

#pragma mark - 自绘视图

@interface QMShellView : UIView
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) QMShellData *data;
- (void)applyData:(QMShellData *)data;
@end

@implementation QMShellView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithRed:0.945 green:0.945 blue:0.965 alpha:1];
        _scroll = [[UIScrollView alloc] initWithFrame:self.bounds];
        _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _scroll.alwaysBounceVertical = YES;
        [self addSubview:_scroll];
    }
    return self;
}

- (UIButton *)tileAtX:(CGFloat)x y:(CGFloat)y width:(CGFloat)w title:(NSString *)title count:(NSString *)count image:(UIImage *)image tag:(NSInteger)tag {
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(x, y, w, 148)];
    card.backgroundColor = [UIColor whiteColor];
    card.layer.cornerRadius = 14;
    card.clipsToBounds = YES;
    [_scroll addSubview:card];

    UIImageView *cover = [[UIImageView alloc] initWithFrame:CGRectMake(10, 10, w - 20, w - 20)];
    cover.contentMode = UIViewContentModeScaleAspectFill;
    cover.layer.cornerRadius = 10;
    cover.clipsToBounds = YES;
    cover.backgroundColor = [UIColor colorWithWhite:0.9 alpha:1];
    cover.image = image;
    [card addSubview:cover];

    UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(10, w + 6, w - 20, 18)];
    name.text = title;
    name.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    name.textColor = [UIColor colorWithWhite:0.16 alpha:1];
    [card addSubview:name];

    if (count.length) {
        UILabel *num = [[UILabel alloc] initWithFrame:CGRectMake(10, w + 24, w - 20, 14)];
        num.text = count;
        num.font = [UIFont systemFontOfSize:11];
        num.textColor = [UIColor colorWithWhite:0.5 alpha:1];
        [card addSubview:num];
    }

    UIButton *play = [UIButton buttonWithType:UIButtonTypeSystem];
    play.frame = CGRectMake(w - 38, w - 4, 26, 26);  // 收进卡片内(高148)，避免被裁成半圆
    [play setImage:[UIImage systemImageNamed:@"play.circle.fill"] forState:UIControlStateNormal];
    play.tintColor = [UIColor colorWithWhite:0.3 alpha:1];
    play.tag = tag;
    [play addTarget:self action:@selector(cardTapped:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:play];

    UIButton *hit = [UIButton buttonWithType:UIButtonTypeCustom];
    hit.frame = card.bounds;
    hit.tag = tag;
    [hit addTarget:self action:@selector(cardTapped:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:hit];
    return hit;
}

- (void)applyData:(QMShellData *)d {
    self.data = d;
    for (UIView *v in [_scroll.subviews copy]) [v removeFromSuperview];

    CGFloat W = self.bounds.size.width;
    if (W <= 0) W = [UIScreen mainScreen].bounds.size.width;
    CGFloat pad = 20;
    CGFloat y = 56;

    // 标题：简洁版不要英文 Mine 大标题，仅保留顶部小标题（更干净）
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, 200, 30)];
    title.text = @"";
    title.font = [UIFont boldSystemFontOfSize:22];
    title.textColor = [UIColor colorWithWhite:0.1 alpha:1];
    [_scroll addSubview:title];

    UIButton *setting = [UIButton buttonWithType:UIButtonTypeSystem];
    setting.frame = CGRectMake(W - pad - 34, y + 4, 30, 30);
    [setting setImage:[UIImage systemImageNamed:@"gearshape"] forState:UIControlStateNormal];
    setting.tintColor = [UIColor colorWithWhite:0.45 alpha:1];
    [setting addTarget:self action:@selector(settingTapped) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:setting];
    y += 56;

    // 用户信息卡
    UIView *user = [[UIView alloc] initWithFrame:CGRectMake(pad, y, W - pad * 2, 78)];
    user.backgroundColor = [UIColor whiteColor];
    user.layer.cornerRadius = 18;
    [_scroll addSubview:user];

    UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(14, 13, 52, 52)];
    avatar.contentMode = UIViewContentModeScaleAspectFill;
    avatar.layer.cornerRadius = 26;
    avatar.clipsToBounds = YES;
    avatar.image = d.avatar ?: [UIImage systemImageNamed:@"person.circle.fill"];
    avatar.tintColor = [UIColor colorWithWhite:0.75 alpha:1];
    [user addSubview:avatar];

    UILabel *nick = [[UILabel alloc] initWithFrame:CGRectMake(78, 20, W - pad * 2 - 92, 24)];
    nick.text = d.nickname.length ? d.nickname : @"我的音乐";
    nick.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
    nick.textColor = [UIColor colorWithWhite:0.12 alpha:1];
    [user addSubview:nick];

    if (d.vipText.length) {
        UILabel *vip = [[UILabel alloc] initWithFrame:CGRectMake(78, 46, W - pad * 2 - 92, 18)];
        vip.text = d.vipText;
        vip.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
        vip.textColor = [UIColor colorWithRed:0.65 green:0.45 blue:0.12 alpha:1];
        [user addSubview:vip];
    }
    y += 78 + 14;

    // 会员中心
    UIView *member = [[UIView alloc] initWithFrame:CGRectMake(pad, y, W - pad * 2, 62)];
    member.backgroundColor = [UIColor colorWithRed:1 green:0.965 blue:0.85 alpha:1];
    member.layer.cornerRadius = 16;
    [_scroll addSubview:member];

    UIImageView *star = [[UIImageView alloc] initWithFrame:CGRectMake(18, 19, 24, 24)];
    star.image = [UIImage systemImageNamed:@"sparkles"];
    star.tintColor = [UIColor colorWithRed:0.75 green:0.6 blue:0.2 alpha:1];
    [member addSubview:star];

    UILabel *mt = [[UILabel alloc] initWithFrame:CGRectMake(54, 13, 200, 20)];
    mt.text = @"会员中心";
    mt.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    mt.textColor = [UIColor colorWithRed:0.5 green:0.38 blue:0.13 alpha:1];
    [member addSubview:mt];

    UILabel *ms = [[UILabel alloc] initWithFrame:CGRectMake(54, 34, 220, 16)];
    ms.text = @"会员畅享千万好歌";
    ms.font = [UIFont systemFontOfSize:11];
    ms.textColor = [UIColor colorWithRed:0.62 green:0.52 blue:0.28 alpha:1];
    [member addSubview:ms];

    UIButton *memberHit = [UIButton buttonWithType:UIButtonTypeCustom];
    memberHit.frame = member.bounds;
    memberHit.tag = 4;
    [memberHit addTarget:self action:@selector(cardTapped:) forControlEvents:UIControlEventTouchUpInside];
    [member addSubview:memberHit];
    y += 62 + 18;

    // 三卡片
    CGFloat gap = 12;
    CGFloat cw = (W - pad * 2 - gap * 2) / 3;
    [self tileAtX:pad y:y width:cw title:@"喜欢" count:@"1" image:d.covers.count > 0 ? d.covers[0] : nil tag:1];
    [self tileAtX:pad + cw + gap y:y width:cw title:@"最近" count:@"100" image:d.covers.count > 1 ? d.covers[1] : nil tag:2];
    [self tileAtX:pad + (cw + gap) * 2 y:y width:cw title:@"已购" count:@"40" image:d.covers.count > 2 ? d.covers[2] : nil tag:3];
    y += 148 + 22;

    // 歌单标题
    UILabel *pl = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, 200, 24)];
    pl.text = @"自建歌单   收藏歌单";
    pl.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    pl.textColor = [UIColor colorWithWhite:0.16 alpha:1];
    [_scroll addSubview:pl];
    y += 40;

    // 新建歌单
    UIView *newRow = [[UIView alloc] initWithFrame:CGRectMake(pad, y, W - pad * 2, 58)];
    newRow.backgroundColor = [UIColor whiteColor];
    newRow.layer.cornerRadius = 14;
    [_scroll addSubview:newRow];

    UIView *plus = [[UIView alloc] initWithFrame:CGRectMake(14, 11, 36, 36)];
    plus.backgroundColor = [UIColor colorWithWhite:0.9 alpha:1];
    plus.layer.cornerRadius = 8;
    [newRow addSubview:plus];
    UILabel *plusLabel = [[UILabel alloc] initWithFrame:plus.bounds];
    plusLabel.text = @"+";
    plusLabel.font = [UIFont systemFontOfSize:24];
    plusLabel.textAlignment = NSTextAlignmentCenter;
    plusLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    [plus addSubview:plusLabel];

    UILabel *nl = [[UILabel alloc] initWithFrame:CGRectMake(62, 17, 200, 24)];
    nl.text = @"新建歌单";
    nl.font = [UIFont systemFontOfSize:14];
    nl.textColor = [UIColor colorWithWhite:0.25 alpha:1];
    [newRow addSubview:nl];

    UIButton *newHit = [UIButton buttonWithType:UIButtonTypeCustom];
    newHit.frame = newRow.bounds;
    newHit.tag = 5;
    [newHit addTarget:self action:@selector(cardTapped:) forControlEvents:UIControlEventTouchUpInside];
    [newRow addSubview:newHit];
    y += 58 + 40;

    _scroll.contentSize = CGSizeMake(W, y);
}

- (void)cardTapped:(UIButton *)sender {
    switch (sender.tag) {
        case 1:  // 喜欢：只走官方文字/控件查找，不再按坐标兜底（会误点会员中心）
            QMForwardTapToKeywords(@[@"我喜欢的音乐", @"喜欢的音乐", @"喜欢"]);
            break;
        case 2:
            QMForwardTapToKeywords(@[@"最近播放", @"最近"]);
            break;
        case 3:
            QMForwardTapToKeywords(@[@"已购买", @"已购"]);
            break;
        case 4:
            QMForwardTapToKeywords(@[@"会员中心", @"绿钻会员", @"开通会员"]);
            break;
        case 5:
            QMForwardTapToKeywords(@[@"新建歌单", @"创建歌单", @"导入歌单"]);
            break;
        default: break;
    }
}

- (void)settingTapped {
    // 点齿轮 = 官方右上角三条杠菜单；不收起自绘层、不跳回原界面。
    QMForwardSettingsTap();
}

@end

#pragma mark - Hook 安装

static NSMutableSet<NSString *> *QMHookedShellClasses;
static NSMutableDictionary<NSString *, NSValue *> *QMOrigViewDidAppear;
static QMShellView *QMShellOverlay;
static __weak UIViewController *QMShellHostVC;
static BOOL QMShellInstalled = NO;

static void QMAttachShell(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    if (QMShellOverlay && QMShellOverlay.superview == vc.view) return;

    QMShellData *data = QMMergeShellData(QMExtractData(vc.view), QMShellOverlay.data);

    if (!QMShellOverlay) {
        QMShellOverlay = [[QMShellView alloc] initWithFrame:vc.view.bounds];
        QMShellOverlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    QMShellOverlay.frame = vc.view.bounds;
    [vc.view addSubview:QMShellOverlay];
    [vc.view bringSubviewToFront:QMShellOverlay];
    [QMShellOverlay applyData:data];
    QMShellHostVC = vc;

    // 头像 / 封面是异步网络图片，进入页面时可能还没加载完。
    // 多次延迟重取，并用 QMMergeShellData 保留已经抓到的图，避免越刷越空。
    __weak UIViewController *weakVC = vc;
    __weak QMShellView *weakOverlay = QMShellOverlay;
    NSArray *delays = @[@0.4, @1.0, @2.0, @4.0];
    for (NSNumber *delay in delays) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            UIViewController *strongVC = weakVC;
            QMShellView *ov = weakOverlay;
            if (!strongVC || !ov || ov.superview != strongVC.view) return;
            QMShellData *d2 = QMMergeShellData(QMExtractData(strongVC.view), ov.data);
            [ov applyData:d2];
        });
    }
}

static void QMMyViewDidAppearHook(id self, SEL _cmd, BOOL animated) {
    NSValue *box = QMOrigViewDidAppear[NSStringFromClass([self class])];
    if (box) {
        IMP orig = (IMP)[box pointerValue];
        ((void (*)(id, SEL, BOOL))orig)(self, _cmd, animated);
    }
    UIViewController *vc = (UIViewController *)self;
    // 只处理「我的」根页，避免详情页被盖住
    NSString *cls = NSStringFromClass([vc class]);
    if ([cls rangeOfString:@"MyMusic"].location == NSNotFound) return;
    if (vc.navigationController && vc.navigationController.viewControllers.count > 1) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        QMAttachShell(vc);
    });
}

@implementation QMShell

+ (BOOL)isInstalled { return QMShellInstalled; }

+ (UIViewController *)hostViewController { return QMShellHostVC; }

+ (void)install {
    if (QMShellInstalled) return;
    QMShellInstalled = YES;

    NSArray *names = @[ @"QMMyMusicRootViewControllerV3", @"QMMyMusicRootViewController", @"QMMyMusicViewController" ];
    QMHookedShellClasses = [NSMutableSet set];
    QMOrigViewDidAppear = [NSMutableDictionary dictionary];

    for (NSString *name in names) {
        Class cls = NSClassFromString(name);
        if (!cls) continue;
        SEL sel = @selector(viewDidAppear:);
        Method m = class_getInstanceMethod(cls, sel);
        if (!m) continue;
        IMP orig = method_getImplementation(m);
        QMOrigViewDidAppear[name] = [NSValue valueWithPointer:orig];
        // method_setImplementation 保留原类型编码，避免 hook 类型错误
        method_setImplementation(m, (IMP)QMMyViewDidAppearHook);
        [QMHookedShellClasses addObject:name];
    }

    // 兜底：若 class 名字对不上，用通知在 tab 切换时扫描一次
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                      object:nil queue:[NSOperationQueue mainQueue]
                                                 usingBlock:^(NSNotification *note) {
        UITabBarController *tab = nil;
        UIWindow *key = nil;
        if (@available(iOS 13.0, *)) {
            for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
                if (![scene isKindOfClass:[UIWindowScene class]]) continue;
                for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                    if (w.isKeyWindow) key = w;
                }
            }
        }
        UIViewController *root = key.rootViewController;
        if ([root isKindOfClass:[UITabBarController class]]) tab = (UITabBarController *)root;
        if (tab && tab.selectedIndex == 1) {
            QMAttachShell(tab.selectedViewController);
        }
    }];
}

+ (void)refresh {
    UIViewController *vc = [QMShell hostViewController];
    if (!vc) return;
    // 若盖层已被移除则重新挂上，否则重绘
    if (!QMShellOverlay || QMShellOverlay.superview != vc.view) {
        QMAttachShell(vc);
        return;
    }
    QMShellData *data = QMMergeShellData(QMExtractData(vc.view), QMShellOverlay.data);
    [QMShellOverlay applyData:data];
}

+ (void)toggleShell {
    if (QMShellOverlay && QMShellOverlay.superview) {
        [QMShellOverlay removeFromSuperview];
    } else {
        UIViewController *vc = [QMShell hostViewController];
        if (vc) QMAttachShell(vc);
    }
}

+ (NSString *)debugDescriptionOfMyPage {
    UIViewController *vc = [QMShell hostViewController];
    if (!vc) return @"（尚未进入「我的」页）";
    QMShellData *d = QMMergeShellData(QMExtractData(vc.view), QMShellOverlay.data);
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"昵称: %@\n", d.nickname ?: @"-"];
    [s appendFormat:@"VIP : %@\n", d.vipText ?: @"-"];
    [s appendFormat:@"头像: %@\n", d.avatar ? @"已取到" : @"未取到"];
    [s appendFormat:@"封面: %lu 张\n", (unsigned long)d.covers.count];
    [s appendFormat:@"Tile 文字: %@\n", [d.tileTexts componentsJoinedByString:@" | "]];
    [s appendFormat:@"全部文字(前40): %@\n", [[d.allTexts subarrayWithRange:NSMakeRange(0, MIN(40, d.allTexts.count))] componentsJoinedByString:@" | "]];

    // 详细图像清单：类名 / frame / 图片尺寸 / 是否 template（用于精确校准封面和头像）
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    NSMutableArray<UIImageView *> *images = [NSMutableArray array];
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    QMCollectViews(vc.view, labels, images, all, 0);
    [s appendFormat:@"\n【图像清单 %lu 个 · 类名|屏幕frame|图尺寸|template】\n", (unsigned long)images.count];
    int shown = 0;
    for (UIImageView *iv in images) {
        UIImage *img = QMVisibleImage(iv);
        if (!img) continue;
        CGRect f = QMFrameIn(iv, vc.view);
        if (f.size.width < 24) continue;  // 过滤小图标
        [s appendFormat:@"  %@ | %.0f,%.0f %.0fx%.0f | %.0fx%.0f | %@\n",
            NSStringFromClass([iv class]), f.origin.x, f.origin.y, f.size.width, f.size.height,
            img.size.width, img.size.height, QMTemplateImage(iv) ? @"TPL" : @"-"];
        if (++shown >= 45) break;
    }

    [s appendFormat:@"\n【文字清单 %lu 个 · 类名|屏幕frame|字号|文字】\n", (unsigned long)labels.count];
    shown = 0;
    for (UILabel *l in labels) {
        CGRect f = QMFrameIn(l, vc.view);
        if (f.origin.y > 380) continue;  // 只看顶部区域
        [s appendFormat:@"  %@ | %.0f,%.0f | %.0fpt | %@\n",
            NSStringFromClass([l class]), f.origin.x, f.origin.y, l.font.pointSize, l.text];
        if (++shown >= 50) break;
    }
    return s;
}

@end
