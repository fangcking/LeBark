#import "QMShell.h"
#import "QMTouchEngine.h"
#import <objc/runtime.h>
#import <math.h>

@class QMShellView;
@class QMShellData;
// 自绘壳层单例，前置声明供点击转发函数（定义在其之前）使用。
static QMShellView *QMShellOverlay;
// 当前展示的数据（含锚点），applyData 时同步，供定义在前的所有转发函数读取。
static QMShellData *QMShellCurrentData;
// 当前宿主 VC（弱引用）。前置声明：点击自愈重锚时需更新它。
static __weak UIViewController *QMShellHostVC;
// 前置声明：当前可见顶层 VC（定义在文件下方），供点击时自愈重锚使用。
static UIViewController *QMDiagTopViewController(void);

#pragma mark - 提取到的数据

@interface QMShellData : NSObject
@property (nonatomic, copy) NSString *nickname;
@property (nonatomic, copy) NSString *vipText;
@property (nonatomic, strong) UIImage *avatar;
// 固定 3 槽位：有效 UIImage 或 NSNull（官方无封面）。按槽位对齐卡片，避免缺图时索引错位。
@property (nonatomic, strong) NSArray<id> *covers;
@property (nonatomic, strong) NSArray<NSString *> *tileTexts;
@property (nonatomic, strong) NSArray<NSString *> *allTexts;
// 官方视图引用：点击直接转发到对应卡片；封面用官方视图截图，避免异步图抓不到。
@property (nonatomic, strong) UIView *avatarView;
@property (nonatomic, strong) NSArray<UIView *> *tileViews;
// 入口锚点：页面加载时一次性锚定到官方 view 对象，点击时直接对对象发真实触摸。
// 不再在点击瞬间搜索关键词/坐标——那是误跳、连跳、点击失效的根源。
@property (nonatomic, strong) UIView *likeAnchor;
@property (nonatomic, strong) UIView *recentAnchor;
@property (nonatomic, strong) UIView *purchasedAnchor;
@property (nonatomic, strong) UIView *memberAnchor;
@property (nonatomic, strong) UIView *settingAnchor;
@property (nonatomic, strong) UIView *createPlaylistAnchor;
@property (nonatomic, strong) UIView *selfPlaylistAnchor;
@property (nonatomic, strong) UIView *favPlaylistAnchor;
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
    if (!fresh.avatarView) fresh.avatarView = stored.avatarView;
    if (!fresh.tileViews.count) fresh.tileViews = stored.tileViews;
    // 锚点是官方 view 对象引用，必须继承：延迟重绘时官方结构可能暂时重建，
    // 别把已经锚定好的入口擦掉（擦掉后又退回关键词搜索 → 误跳/失效）。
    // 只继承仍挂在 window 上的锚点。切账号后官方 view 树重建，旧锚点脱离 window
    // （window==nil）——继承它会导致点击对着已销毁的 view 发触摸，全部静默失效。
    if (!fresh.likeAnchor && stored.likeAnchor.window) fresh.likeAnchor = stored.likeAnchor;
    if (!fresh.recentAnchor && stored.recentAnchor.window) fresh.recentAnchor = stored.recentAnchor;
    if (!fresh.purchasedAnchor && stored.purchasedAnchor.window) fresh.purchasedAnchor = stored.purchasedAnchor;
    if (!fresh.memberAnchor && stored.memberAnchor.window) fresh.memberAnchor = stored.memberAnchor;
    if (!fresh.settingAnchor && stored.settingAnchor.window) fresh.settingAnchor = stored.settingAnchor;
    if (!fresh.createPlaylistAnchor && stored.createPlaylistAnchor.window) fresh.createPlaylistAnchor = stored.createPlaylistAnchor;
    if (!fresh.selfPlaylistAnchor && stored.selfPlaylistAnchor.window) fresh.selfPlaylistAnchor = stored.selfPlaylistAnchor;
    if (!fresh.favPlaylistAnchor && stored.favPlaylistAnchor.window) fresh.favPlaylistAnchor = stored.favPlaylistAnchor;
    // 按槽位合并：某一格没抓到图，沿用上次同格的图，既保留异步加载结果又不串行错位。
    if (stored.covers.count) {
        NSMutableArray *merged = [fresh.covers mutableCopy] ?: [NSMutableArray array];
        for (NSInteger i = 0; i < 3; i++) {
            id slot = i < merged.count ? merged[i] : [NSNull null];
            if (![slot isKindOfClass:[UIImage class]] && i < stored.covers.count) {
                id old = stored.covers[i];
                if ([old isKindOfClass:[UIImage class]]) {
                    while (merged.count <= i) [merged addObject:[NSNull null]];
                    merged[i] = old;
                }
            }
        }
        while (merged.count < 3) [merged addObject:[NSNull null]];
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

// 判断一张图是不是"灰色占位图"（官方异步图未加载完时的默认灰块）。
// 缩到 6x6 采样：色彩变化极小且整体偏中性灰 → 视为无封面，改用语义图标。
static BOOL QMImageIsGrayPlaceholder(UIImage *img) {
    if (!img) return YES;
    CGSize s = CGSizeMake(6, 6);
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = YES;
    fmt.scale = 1;
    UIImage *tiny = [[[UIGraphicsImageRenderer alloc] initWithBounds:CGRectMake(0, 0, s.width, s.height) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [img drawInRect:CGRectMake(0, 0, s.width, s.height)];
        }];
    CGImageRef cg = tiny.CGImage;
    if (!cg) return YES;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, 6, 6, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!c) return NO;
    CGContextDrawImage(c, CGRectMake(0, 0, 6, 6), cg);
    unsigned char *px = CGBitmapContextGetData(c);
    CGFloat minSat = 1, maxSat = 0, minL = 1, maxL = 0;
    for (int i = 0; i < 36; i++) {
        CGFloat r = px[i * 4] / 255.0, g = px[i * 4 + 1] / 255.0, b = px[i * 4 + 2] / 255.0;
        CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
        CGFloat sat = mx - mn;
        minSat = MIN(minSat, sat); maxSat = MAX(maxSat, sat);
        minL = MIN(minL, mx); maxL = MAX(maxL, mx);
    }
    CGContextRelease(c);
    // 几乎无彩色 + 亮度集中（纯灰/浅灰块）→ 占位
    BOOL lowSat = (maxSat < 0.08);
    // 官方占位图可能是灰渐变（亮度跨度较大），放宽 flat 阈值；否则"喜欢"的灰渐变
    // 会被当成真封面显示成灰块。仍要求低饱和 + 中性灰范围，不会误伤彩色封面。
    BOOL flat = (maxL - minL < 0.50);
    BOOL grayRange = (minL > 0.25 && maxL < 0.99);
    return lowSat && flat && grayRange;
}

// 官方视图直接渲染成图：不管 image / layer.contents / currentFrame 怎么存，
// 只要官方页能看到，截图就能拿到。灰占位问题用这个兜底。
static UIImage *QMSnapshotView(UIView *v) {
    if (!v || CGRectIsEmpty(v.bounds) || !v.window) return nil;
    UIImage *img = nil;
    @try {
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
        fmt.opaque = NO;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:v.bounds format:fmt];
        img = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [v drawViewHierarchyInRect:v.bounds afterScreenUpdates:NO];
        }];
    } @catch (__unused NSException *e) {
        img = nil;
    }
    return img;
}

// 前置声明（定义在下方，QMLargestImageView 会用到）
static BOOL QMTemplateImage(UIImageView *iv);
static CGRect QMFrameIn(UIView *v, UIView *root);

// 在一个容器里取面积最大的图片控件（通常是真实的头像/封面，而不是小图标）
static UIImageView *QMLargestImageView(UIView *root) {
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    NSMutableArray<UIImageView *> *images = [NSMutableArray array];
    QMSubtree(root, labels, images);
    UIImageView *best = nil;
    CGFloat area = 0;
    for (UIImageView *iv in images) {
        if (QMTemplateImage(iv)) continue;
        CGRect f = QMFrameIn(iv, root);
        CGFloat a = f.size.width * f.size.height;
        if (a > area) { area = a; best = iv; }
    }
    return best;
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

#pragma mark - 入口锚定（一次绑定，点击时零搜索）

// 在子树里按关键字找 label，返回其可点击祖先（找不到可点击祖先则退化到 label 本身）。
static UIView *QMAnchorViewByTextInRange(UIView *root, NSArray<NSString *> *keywords, CGFloat minY, CGFloat maxY) {
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    NSMutableArray<UIImageView *> *images = [NSMutableArray array];
    QMSubtree(root, labels, images);
    // 精确匹配优先，其次包含匹配；同区间内取 y 最小（最靠上）的候选
    for (NSInteger pass = 0; pass < 2; pass++) {
        for (UILabel *l in labels) {
            if (!l.text.length) continue;
            CGRect f = QMFrameIn(l, root);
            if (minY > 0 && f.origin.y < minY) continue;
            if (maxY > 0 && f.origin.y > maxY) continue;
            for (NSString *k in keywords) {
                BOOL hit = pass == 0 ? [l.text isEqualToString:k]
                                     : ([l.text rangeOfString:k].location != NSNotFound);
                if (!hit) continue;
                // 直接返回文字 label 本身：真实触摸靠 hitTest 找响应者，
                // 上溯到容器反而会把坐标偏向容器中心（落到相邻入口）。
                return l;
            }
        }
    }
    return nil;
}

// 旧调用（不限 y 下界）保留兼容。
static UIView *QMAnchorViewByText(UIView *root, NSArray<NSString *> *keywords, CGFloat maxY) {
    return QMAnchorViewByTextInRange(root, keywords, 0, maxY);
}

// 最近播放标题行：官方是横跨整行的 UIButton（诊断 0,391 430x30），
// 位于 QMMyMusicV21RecentPlaySongView / QMMyMusicV4RecentPlayCardView 卡片区上方。
// 旧逻辑按文案在 y=445~515 找，完全错过标题行 → "最近未锚定"。
// 这里用结构判据：UIButton + 宽度≥70%屏宽 + 紧邻推荐卡上方，类名/结构比文案稳。
static UIView *QMAnchorRecentTitleButton(UIView *root, NSArray<UIView *> *all) {
    CGFloat W = root.bounds.size.width;
    if (W <= 0) W = [UIScreen mainScreen].bounds.size.width;
    CGFloat cardTop = CGFLOAT_MAX;
    for (UIView *v in all) {
        if (!QMClassContains(v, @"RecentPlay")) continue;
        CGRect f = QMFrameIn(v, root);
        if (f.origin.y < 300 || f.origin.y > 620) continue;
        cardTop = MIN(cardTop, f.origin.y);
    }
    UIView *best = nil;
    CGFloat bestScore = -CGFLOAT_MAX;
    for (UIView *v in all) {
        if (![v isKindOfClass:[UIButton class]]) continue;
        CGRect f = QMFrameIn(v, root);
        if (f.size.width < W * 0.7) continue;
        if (f.origin.y < 300 || f.origin.y > 560) continue;
        if (cardTop != CGFLOAT_MAX && (f.origin.y > cardTop || cardTop - f.origin.y > 140)) continue;
        CGFloat score = f.size.width;
        UIView *cell = v.superview;
        while (cell && ![cell isKindOfClass:[UITableViewCell class]]) cell = cell.superview;
        NSString *cellCls = cell ? NSStringFromClass([cell class]) : @"";
        if ([cellCls rangeOfString:@"RecommendTitle"].location != NSNotFound) score += 10000;
        if (score > bestScore) { bestScore = score; best = v; }
    }
    return best;
}

// 三张卡片的锚点：直接用已按位置排序的 tileViews，不再依赖文字顺序。
// 每个 tile 取其自身作为锚点；QMTapOfficialView 会对锚点中心发真实触摸，
// UIKit hitTest 官方页自己命中卡片，因此顺序正确即可，不会点错到会员中心。
static void QMAnchorEntrances(QMShellData *data, UIView *root) {
    // 设置齿轮：锚定官方右上角"菜单"图标。
    // 关键：显式排除"装扮"类图标（用户点设置误跳装扮中心的根源），
    // 并用 accessibilityLabel + 类名双重语义判定，不再用硬编码坐标。
    NSMutableArray<UIView *> *sAll = [NSMutableArray array];
    NSMutableArray<UILabel *> *sLabels = [NSMutableArray array];
    NSMutableArray<UIImageView *> *sImages = [NSMutableArray array];
    QMCollectViews(root, sLabels, sImages, sAll, 0);
    CGFloat W = root.bounds.size.width;
    UIView *settingBest = nil;
    CGFloat settingScore = -CGFLOAT_MAX;
    // 重要：不要求 actionable（UIControl/手势）。QQ音乐右上角图标的点击常由
    // 父容器或自定义 touchesEnded: 处理，图标本身既不 UIControl 也无手势。
    // QMTapOfficialView 靠 hitTest 找真正响应者，锚点只需提供图标的中心坐标。
    for (UIView *v in sAll) {
        CGRect f = QMFrameIn(v, root);
        if (f.origin.y < 45 || f.origin.y > 130) continue;
        if (f.size.width < 14 || f.size.width > 50 || f.size.height < 14 || f.size.height > 50) continue;
        if (CGRectGetMidX(f) < W - 80) continue;              // 右上角菜单区
        if (v.hidden || v.alpha < 0.05) continue;
        NSString *cls = NSStringFromClass([v class]) ?: @"";
        NSString *label = v.accessibilityLabel ?: @"";
        NSString *sig = [NSString stringWithFormat:@"%@ %@", cls, label];
        NSString *lower = [sig lowercaseString];
        // 装扮 / 皮肤 / 主题 = 直接排除，绝不当成设置
        if ([lower rangeOfString:@"装扮"].location != NSNotFound ||
            [lower rangeOfString:@"dress"].location != NSNotFound ||
            [lower rangeOfString:@"skin"].location != NSNotFound ||
            [lower rangeOfString:@"theme"].location != NSNotFound) continue;
        // 三条杠是右上角最右的图标（诊断：QMV21TintedAnimatedImageView）。
        // 越靠右得分越高；类名/语义命中再加权。
        CGFloat score = CGRectGetMidX(f);
        if ([lower rangeOfString:@"menu"].location != NSNotFound ||
            [lower rangeOfString:@"more"].location != NSNotFound ||
            [lower rangeOfString:@"setting"].location != NSNotFound ||
            [lower rangeOfString:@"菜单"].location != NSNotFound ||
            [lower rangeOfString:@"设置"].location != NSNotFound ||
            [lower rangeOfString:@"更多"].location != NSNotFound) score += 2000;
        if (score > settingScore) { settingScore = score; settingBest = v; }
    }
    data.settingAnchor = settingBest;

    // 三个主入口（真机红框确认）：收藏(心形) / 已购(购物袋) / 最近播放(标题行)。
    // 注意：这三个绝不是 tileViews——tileViews 是"最近播放"标题下面的三张封面
    // 卡片（已播歌曲/歌单/歌单），旧版错误地把它当喜欢/最近/已购，所以点错。
    // 新逻辑：按文案锚到红框里的 label/图标；收藏/已购限 y<445，最近播放限 y<500。
    // y 区间放宽：SVIP 账号顶部多一行，入口整体下移；原窄区间会抓空。
    data.likeAnchor      = QMAnchorViewByTextInRange(root, @[@"收藏"], 300, 560);
    data.purchasedAnchor = QMAnchorViewByTextInRange(root, @[@"已购", @"已购买"], 300, 560);
    // 最近播放：整行按钮，不用文案
    data.recentAnchor = QMAnchorRecentTitleButton(root, sAll);
    if (!data.recentAnchor) data.recentAnchor = QMAnchorViewByTextInRange(root, @[@"最近播放"], 300, 560);

    // 图标兜底：若文案锚定失败（图标+文字分属不同 view），在心形/购物袋位置
    // 找可点击图标。y 430~530 是红框图标区，按 x 左/右区分收藏与已购。
    if (!data.likeAnchor || !data.purchasedAnchor) {
        NSMutableArray<UIView *> *aAll = [NSMutableArray array];
        NSMutableArray<UILabel *> *aL = [NSMutableArray array];
        NSMutableArray<UIImageView *> *aI = [NSMutableArray array];
        QMCollectViews(root, aL, aI, aAll, 0);
        UIView *left = nil, *right = nil;
        CGFloat W = root.bounds.size.width;
        for (UIView *v in aAll) {
            CGRect f = QMFrameIn(v, root);
            if (f.origin.y < 380 || f.origin.y > 570) continue;
            if (f.size.width < 30 || f.size.width > 120) continue;
            BOOL act = [v isKindOfClass:[UIControl class]] || v.gestureRecognizers.count > 0;
            if (!act) continue;
            if (CGRectGetMidX(f) < W * 0.5) { if (!left || f.origin.y < QMFrameIn(left, root).origin.y) left = v; }
            else                            { if (!right || f.origin.y < QMFrameIn(right, root).origin.y) right = v; }
        }
        if (!data.likeAnchor && left) data.likeAnchor = left;
        if (!data.purchasedAnchor && right) data.purchasedAnchor = right;
    }

    // 会员中心 / 新建歌单 / 自建歌单 / 收藏歌单：按各自专属文案锚定。
    // 自建/收藏歌单在同一行，用文案+子串精确定位（见 QMLabelPointForKeyword）。
    data.memberAnchor = QMAnchorViewByText(root, @[@"会员中心", @"绿钻会员"], 520);
    data.createPlaylistAnchor = QMAnchorViewByText(root, @[@"新建歌单", @"创建歌单", @"导入歌单", @"+ 新建歌单"], 0);
    data.selfPlaylistAnchor = QMAnchorViewByText(root, @[@"自建歌单"], 0);
    data.favPlaylistAnchor = QMAnchorViewByText(root, @[@"收藏歌单"], 0);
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

    // ---- VIP / 会员状态：优先到期文案；其次 SVIP / 超级会员 / 豪华绿钻 / VIP ----
    // SVIP 账号顶部多一行会员标识、整页下移，y 上限放宽到 480（原 320 会漏抓）。
    for (UILabel *l in labels) {
        CGRect f = QMFrameIn(l, root);
        if (f.origin.y > 480) continue;
        if ([l.text rangeOfString:@"会员还有"].location != NSNotFound &&
            [l.text rangeOfString:@"到期"].location != NSNotFound) {
            data.vipText = l.text;
            break;
        }
    }
    if (!data.vipText.length) {
        NSArray *vipKeys = @[@"SVIP", @"超级会员", @"豪华绿钻", @"绿钻", @"VIP"];
        for (NSString *key in vipKeys) {
            for (UILabel *l in labels) {
                CGRect f = QMFrameIn(l, root);
                if (f.origin.y > 480 || l.text.length > 14) continue;
                if ([l.text rangeOfString:key options:NSCaseInsensitiveSearch].location != NSNotFound &&
                    [l.text rangeOfString:@"中心"].location == NSNotFound) {
                    data.vipText = l.text;
                    break;
                }
            }
            if (data.vipText.length) break;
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
    data.avatarView = avatar;
    UIImage *avatarSnap = QMSnapshotView(avatar);
    data.avatar = avatarSnap ?: QMVisibleImage(avatar);

    // ---- 官方卡片视图：优先按类名找，供截图取封面 + 点击直接转发 ----
    NSMutableArray<UIView *> *boxes = [NSMutableArray array];
    for (NSString *frag in @[@"CardTile", @"NicheSongList", @"RecentPlay", @"SongListCard"]) {
        [boxes addObjectsFromArray:QMFindAll(all, frag)];
    }
    NSMutableArray<UIView *> *uniqueBoxes = [NSMutableArray array];
    for (UIView *b in boxes) {
        BOOL covered = NO;
        for (UIView *u in uniqueBoxes) {
            if ([b isDescendantOfView:u]) { covered = YES; break; }
        }
        if (!covered && b.frame.size.width > 40) [uniqueBoxes addObject:b];
    }
    [uniqueBoxes sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGRect fa = QMFrameIn(a, root), fb = QMFrameIn(b, root);
        if (fabs(fa.origin.y - fb.origin.y) > 20) {
            return fa.origin.y < fb.origin.y ? NSOrderedAscending : NSOrderedDescending;
        }
        return fa.origin.x < fb.origin.x ? NSOrderedAscending : NSOrderedDescending;
    }];
    data.tileViews = [uniqueBoxes copy];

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
    // 固定 3 槽位，槽位 i 对应第 i 张卡片；缺图放 NSNull 让自绘层画语义图标。
    // 关键：官方"喜欢/已播歌曲"那张本就没有封面，绝不能把后面的图前移占位（会串行）。
    NSMutableArray *covers = [NSMutableArray arrayWithObjects:[NSNull null], [NSNull null], [NSNull null], nil];
    for (NSInteger i = 0; i < 3 && i < (NSInteger)data.tileViews.count; i++) {
        UIView *box = data.tileViews[i];
        UIImageView *iv = QMLargestImageView(box);
        UIImage *real = iv ? QMVisibleImage(iv) : nil;
        if (real && real.size.width >= 40 && !QMImageIsGrayPlaceholder(real)) covers[i] = real;
    }
    // 槽位补齐：仍为空的，按卡片 x 坐标在候选中找同列的真实图（不去重前移）。
    for (NSInteger i = 0; i < 3; i++) {
        if ([covers[i] isKindOfClass:[UIImage class]]) continue;
        if (i >= (NSInteger)data.tileViews.count) continue;
        CGRect bf = QMFrameIn(data.tileViews[i], root);
        for (UIImageView *iv in coverCands) {
            CGRect f = QMFrameIn(iv, root);
            if (fabs(f.origin.x - bf.origin.x) > 45) continue;
            UIImage *img = QMVisibleImage(iv);
            if (img && !QMImageIsGrayPlaceholder(img)) { covers[i] = img; break; }
        }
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

    // 一次性锚定所有入口对象。这是稳定性的关键：点击时直接对已锚定对象
    // 发真实触摸，彻底不依赖"点击瞬间"的关键词搜索和硬编码坐标。
    QMAnchorEntrances(data, root);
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
    // 只触发第一个 target：QQ音乐常把多个动作挂在同一手势上，
    // 全部触发会连跳两页（设置 → 装扮中心 → 设置）。
    for (id entry in entries) {
        id target = QMTryValue(entry, @"_target") ?: QMTryValue(entry, @"target");
        NSString *name = QMEntrySelectorName(entry);
        if (!target || !name.length) continue;
        fired = QMSendAction(target, NSSelectorFromString(name), g, nil);
        if (fired > 0) break;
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
            if (!path) return NO;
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
            if (!path) return NO;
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
            @try { [c sendActionsForControlEvents:UIControlEventTouchUpInside]; return 1; }
            @catch (__unused NSException *e) {}
        }
    }
    for (UIGestureRecognizer *g in v.gestureRecognizers) {
        if (QMInvokeGesture(g) > 0) return 1;
    }
    if (QMInvokeCellSelection(v)) return 1;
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

#pragma mark - 真实触摸（推荐路径）

// 找到 self 绘层（QMShellView），临时关掉交互，让官方页自己 hitTest。
static UIView *QMFindShellOverlay(UIViewController *vc) {
    for (UIView *s in vc.view.subviews) {
        if ([NSStringFromClass([s class]) rangeOfString:@"QMShellView"].location != NSNotFound) return s;
    }
    return nil;
}

// 把一个官方目标 view 的中心点换算到它在 window 上的真实落点。
// 用 view 自身中心而非固定坐标，既精确又不会点到相邻卡片。
// 在 window 上的某个精确坐标发一次真实触摸（核心）。
// 让官方页自己 hitTest 决定响应者——这是"走官方响应链"的关键，
// 命中后发 began -> ended（同一坐标满足 tap 判定），UIKit 驱动
// UIControl / 手势 / cell 代理 / 自定义 touchesEnded，返回栈与官方一致。
static BOOL QMTapAtWindowPoint(CGPoint center) {
    UIViewController *vc = [QMShell hostViewController];
    if (!vc || !vc.view) return NO;
    UIWindow *win = vc.view.window;
    if (!win || !CGRectContainsPoint(win.bounds, center)) return NO;

    UIView *overlay = QMFindShellOverlay(vc);
    BOOL prev = overlay.userInteractionEnabled;
    overlay.userInteractionEnabled = NO;

    UIView *hit = [win hitTest:center withEvent:nil];
    BOOL ok = NO;
    BOOL hitIsShell = [NSStringFromClass([hit class]) rangeOfString:@"QMShellView"].location != NSNotFound;
    if (hit && hit != overlay && !hitIsShell) {
        QMTEInstallHooks();
        UITouch *touch = QMTECreateTouch(win, hit, center);
        if (touch) {
            QMTETouchSetTapFlag(touch, YES);
            UIEvent *down = QMTECreateEvent(touch);
            [win sendEvent:down];
            QMTETouchSetPhase(touch, UITouchPhaseEnded);
            QMTETouchSetLocation(touch, center);
            UIEvent *up = QMTECreateEvent(touch);
            [win sendEvent:up];
            ok = YES;
        }
    }
    overlay.userInteractionEnabled = prev;
    return ok;
}

static BOOL QMTapOfficialView(UIView *target, NSInteger *outIdentifier) {
    if (!target || !target.window) return NO;
    UIWindow *win = target.window;
    CGPoint center = [target convertPoint:CGPointMake(target.bounds.size.width / 2,
                                                      target.bounds.size.height / 2)
                                   toView:win];
    BOOL ok = QMTapAtWindowPoint(center);
    if (ok && outIdentifier) *outIdentifier = 900000 + (arc4random_uniform(100000));
    return ok;
}

// 在同一个 label 里定位某个关键词的横向中心（"自建歌单 0 收藏歌单 0" 这类
// 一行多入口时，用整 label 中心会点到中间偏左，必须按子串位置精确取点）。
// 返回 NO 表示无法定位（关键词不在该 label 内）。
static BOOL QMLabelPointForKeyword(UILabel *l, NSString *keyword, CGPoint *outPoint) {
    NSString *text = l.text ?: @"";
    NSRange r = [text rangeOfString:keyword];
    if (r.location == NSNotFound) return NO;
    if (!l.window) return NO;
    // 用 NSString 的绘制尺寸估算子串横坐标（QQ音乐入口都是单行、左对齐）
    UIFont *font = l.font ?: [UIFont systemFontOfSize:14];
    NSString *before = [text substringToIndex:r.location];
    NSString *kw = [text substringWithRange:r];
    NSDictionary *attrs = @{NSFontAttributeName: font};
    CGFloat beforeW = [before boundingRectWithSize:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)
                                           options:NSStringDrawingUsesLineFragmentOrigin
                                           attributes:attrs context:nil].size.width;
    CGFloat kwW = [kw boundingRectWithSize:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)
                                   options:NSStringDrawingUsesLineFragmentOrigin
                                   attributes:attrs context:nil].size.width;
    CGFloat x = beforeW + kwW / 2.0;
    // 居中对齐时补上左侧偏移
    CGFloat fullW = [text boundingRectWithSize:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)
                                       options:NSStringDrawingUsesLineFragmentOrigin
                                       attributes:attrs context:nil].size.width;
    if (l.textAlignment == NSTextAlignmentCenter && fullW < l.bounds.size.width) {
        x += (l.bounds.size.width - fullW) / 2.0;
    } else if (l.textAlignment == NSTextAlignmentRight && fullW < l.bounds.size.width) {
        x += (l.bounds.size.width - fullW);
    }
    CGPoint local = CGPointMake(MIN(MAX(x, 2), l.bounds.size.width - 2),
                                l.bounds.size.height / 2.0);
    *outPoint = [l convertPoint:local toView:l.window];
    return YES;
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
                if (!match) continue;
                // 先用关键词在 label 内的精确横坐标（"收藏歌单"可能和"自建歌单"
                // 在同一行同一个 label，整 label 中心会点到隔壁）。
                CGPoint p;
                if (QMLabelPointForKeyword(l, keyword, &p) && QMTapAtWindowPoint(p)) return YES;
                if (QMTapOfficialView(l, NULL)) return YES;
                if (QMInvokeControl(l) > 0) return YES;
            }
        }
    }
    return NO;
}

// 会员中心：官方文案匹配失败时，按会员相关类名/视图再找一次。
static BOOL QMForwardVipTap(void) {
    UIViewController *vc = [QMShell hostViewController];
    if (!vc) return NO;
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    NSMutableArray<UIImageView *> *images = [NSMutableArray array];
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    QMCollectViews(vc.view, labels, images, all, 0);
    for (UIView *v in all) {
        NSString *cls = NSStringFromClass([v class]);
        if ([cls rangeOfString:@"Vip" options:NSCaseInsensitiveSearch].location == NSNotFound &&
            [cls rangeOfString:@"Member" options:NSCaseInsensitiveSearch].location == NSNotFound &&
            [cls rangeOfString:@"GreenDiamond" options:NSCaseInsensitiveSearch].location == NSNotFound) continue;
        if (CGRectGetMidY(QMFrameIn(v, vc.view)) > 400) continue;
        if (QMTapOfficialView(v, NULL)) return YES;
        if (QMInvokeControl(v) > 0) return YES;
    }
    return NO;
}

// 设置齿轮：锚定对象 QMMyTabSettingView 的点击由它自身的手势/action 处理，
// 合成真实触摸有时不吃（v1.5 只发触摸 → 无效）。改为先对锚点"自身"触发
// UIControl action / tap 手势（QMInvokeViewActions 不沿祖先冒泡，避免误触父容器的
// 装扮手势；QMInvokeGesture 只触发第一个 target，避免 v1.4 的连跳两页），
// 再退化到真实触摸覆盖自定义 touchesEnded。绝不用硬编码坐标兜底。
static BOOL QMForwardSettingsTap(void) {
    UIViewController *vc = [QMShell hostViewController];
    if (!vc || !vc.view) return NO;
    UIView *anchor = QMShellCurrentData.settingAnchor;
    if (!anchor || !anchor.window) return NO;
    if (QMInvokeViewActions(anchor) > 0) return YES;
    return QMTapOfficialView(anchor, NULL);
}

// 自建/收藏歌单：整行只有一个 UIButton（诊断 0,595 430x35），左右 tab 靠
// 触点 x 坐标区分。sendActions（无坐标）和 cell didSelect 都判不出左右 → 切不了。
// 唯一正确路径：用关键词在官方 label 内的精确横坐标，发"带坐标"的真实触摸，
// 让官方 UIButton 的 action 从 event 里读到正确的 x。绝不走 QMInvokeControl。
static BOOL QMTapPlaylistTab(UIView *anchor, NSString *keyword) {
    if (!anchor || !anchor.window) return NO;
    UIWindow *win = anchor.window;
    CGRect af = [anchor convertRect:anchor.bounds toView:win];
    CGFloat safeMaxX = win.bounds.size.width * 0.6;

    // 收藏/自建在同一行 UIButton 上靠触点 x 区分左右 tab。
    // 必须按关键词在 label 内的「子串位置」取点，取整个 label 中心会落到两 tab 中间
    // → 点了没反应。所有落点 clamp 在 60% 宽度内，避免误触最右的"+"新建。
    if ([anchor isKindOfClass:[UILabel class]]) {
        CGPoint lp = CGPointZero;
        if (QMLabelPointForKeyword((UILabel *)anchor, keyword, &lp) &&
            lp.x <= safeMaxX && QMTapAtWindowPoint(lp)) return YES;
    }
    CGPoint p = CGPointMake(CGRectGetMidX(af), CGRectGetMidY(af));
    if (p.x > safeMaxX) p.x = safeMaxX;
    if (QMTapAtWindowPoint(p)) return YES;
    if (QMForwardTapToKeywords(@[keyword])) return YES;
    return NO;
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

- (UIButton *)tileAtX:(CGFloat)x y:(CGFloat)y width:(CGFloat)w title:(NSString *)title count:(NSString *)count image:(UIImage *)image tag:(NSInteger)tag symbol:(NSString *)symbol {
    // 三卡片保留用户认可的大封面铺满布局（比简洁版好看，不动）
    CGFloat coverSide = w - 12;
    CGFloat cardH = coverSide + 48;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(x, y, w, cardH)];
    card.backgroundColor = [UIColor whiteColor];
    card.layer.cornerRadius = 14;
    card.clipsToBounds = YES;
    [_scroll addSubview:card];

    UIImageView *cover = [[UIImageView alloc] initWithFrame:CGRectMake(6, 6, coverSide, coverSide)];
    cover.contentMode = UIViewContentModeScaleAspectFill;
    cover.layer.cornerRadius = 10;
    cover.clipsToBounds = YES;
    cover.backgroundColor = [UIColor colorWithWhite:0.9 alpha:1];
    if (image && !QMImageIsGrayPlaceholder(image)) {
        cover.image = image;
    } else {
        // 官方无封面（喜欢那张本就没有图）→ 用彩色渐变 + 语义图标，不再是灰块。
        CAGradientLayer *grad = [CAGradientLayer layer];
        grad.frame = cover.bounds;
        NSArray *cols;
        UIColor *ico;
        switch (tag) {
            case 1: cols = @[(id)[UIColor colorWithRed:1.0 green:0.42 blue:0.48 alpha:1].CGColor,
                             (id)[UIColor colorWithRed:0.95 green:0.64 blue:0.55 alpha:1].CGColor];
                    ico = [UIColor whiteColor]; break;
            case 3: cols = @[(id)[UIColor colorWithRed:0.98 green:0.72 blue:0.30 alpha:1].CGColor,
                             (id)[UIColor colorWithRed:1.0 green:0.86 blue:0.52 alpha:1].CGColor];
                    ico = [UIColor whiteColor]; break;
            default:cols = @[(id)[UIColor colorWithRed:0.42 green:0.62 blue:0.95 alpha:1].CGColor,
                             (id)[UIColor colorWithRed:0.62 green:0.78 blue:0.98 alpha:1].CGColor];
                    ico = [UIColor whiteColor]; break;
        }
        grad.colors = cols;
        [cover.layer insertSublayer:grad atIndex:0];
        UIImageView *glyph = [[UIImageView alloc] initWithFrame:CGRectMake((cover.bounds.size.width - 56) / 2,
                                                                            (cover.bounds.size.height - 56) / 2, 56, 56)];
        glyph.image = [UIImage systemImageNamed:symbol ?: @"music.note"];
        glyph.contentMode = UIViewContentModeScaleAspectFit;
        glyph.tintColor = ico;
        [cover addSubview:glyph];
    }
    [card addSubview:cover];

    CGFloat textY = coverSide + 12;                  // 标题行从封面下方开始
    UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(10, textY, w - 20, 20)];
    name.text = title;
    name.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    name.textColor = [UIColor colorWithWhite:0.16 alpha:1];
    [card addSubview:name];

    if (count.length) {
        UILabel *num = [[UILabel alloc] initWithFrame:CGRectMake(10, textY + 21, w - 20, 15)];
        num.text = count;
        num.font = [UIFont systemFontOfSize:12];
        num.textColor = [UIColor colorWithWhite:0.5 alpha:1];
        [card addSubview:num];
    }

    UIButton *play = [UIButton buttonWithType:UIButtonTypeSystem];
    play.frame = CGRectMake(w - 36, textY + 2, 28, 28);  // 标题行右侧播放键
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
    QMShellCurrentData = d;  // 同步全局，供 cardTapped/settingTapped 读取锚点
    for (UIView *v in [_scroll.subviews copy]) [v removeFromSuperview];

    CGFloat W = self.bounds.size.width;
    if (W <= 0) W = [UIScreen mainScreen].bounds.size.width;
    CGFloat pad = 22;
    CGFloat boxW = W - pad * 2;

    // ===== 照抄参考图：一个白色大框包住头像区+会员条，齿轮在框外上方 =====
    // 齿轮：框上方右侧小灰圆。参考直径约24pt、右边距22pt、顶部约77pt。
    UIView *settingBg = [[UIView alloc] initWithFrame:CGRectMake(W - pad - 24, 77, 24, 24)];
    settingBg.backgroundColor = [UIColor colorWithWhite:0.95 alpha:1];
    settingBg.layer.cornerRadius = 12;
    [_scroll addSubview:settingBg];
    UIButton *setting = [UIButton buttonWithType:UIButtonTypeSystem];
    setting.frame = settingBg.bounds;
    [setting setImage:[UIImage systemImageNamed:@"gearshape"] forState:UIControlStateNormal];
    setting.tintColor = [UIColor colorWithWhite:0.55 alpha:1];
    [setting addTarget:self action:@selector(settingTapped) forControlEvents:UIControlEventTouchUpInside];
    [settingBg addSubview:setting];

    // 大外框：参考 y=130~288pt（高约158），左右各22。
    CGFloat y = 130;
    UIView *profileBox = [[UIView alloc] initWithFrame:CGRectMake(pad, y, boxW, 158)];
    profileBox.backgroundColor = [UIColor whiteColor];
    profileBox.layer.cornerRadius = 18;
    [_scroll addSubview:profileBox];

    // 头像：参考直径约44、框内左上留白约14/12
    UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(14, 12, 44, 44)];
    avatar.contentMode = UIViewContentModeScaleAspectFill;
    avatar.layer.cornerRadius = 22;
    avatar.clipsToBounds = YES;
    avatar.image = d.avatar ?: [UIImage systemImageNamed:@"person.circle.fill"];
    avatar.tintColor = [UIColor colorWithWhite:0.75 alpha:1];
    [profileBox addSubview:avatar];

    UILabel *nick = [[UILabel alloc] initWithFrame:CGRectMake(68, 14, boxW - 82, 22)];
    nick.text = d.nickname.length ? d.nickname : @"我的音乐";
    nick.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
    nick.textColor = [UIColor colorWithWhite:0.12 alpha:1];
    [profileBox addSubview:nick];

    if (d.vipText.length) {
        UILabel *vip = [[UILabel alloc] initWithFrame:CGRectMake(68, 39, boxW - 82, 15)];
        vip.text = d.vipText;
        vip.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
        vip.textColor = [UIColor colorWithRed:0.65 green:0.45 blue:0.13 alpha:1];
        [profileBox addSubview:vip];
    }

    // 分隔线：头像区与会员条之间的一道浅灰细线（参考可见）
    UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(13, 72, boxW - 26, 1)];
    sep.backgroundColor = [UIColor colorWithWhite:0.94 alpha:1];
    [profileBox addSubview:sep];

    // 浅黄会员条：上接分隔线，四周留白，底部仍是白框留白。
    UIView *member = [[UIView alloc] initWithFrame:CGRectMake(13, 80, boxW - 26, 64)];
    member.backgroundColor = [UIColor colorWithRed:1 green:0.965 blue:0.85 alpha:1];
    member.layer.cornerRadius = 12;
    [profileBox addSubview:member];

    UIImageView *star = [[UIImageView alloc] initWithFrame:CGRectMake(14, 16, 24, 24)];
    star.image = [UIImage systemImageNamed:@"sparkles"];
    star.tintColor = [UIColor colorWithRed:0.75 green:0.6 blue:0.2 alpha:1];
    [member addSubview:star];

    UILabel *mt = [[UILabel alloc] initWithFrame:CGRectMake(48, 13, 240, 20)];
    mt.text = @"会员中心";
    mt.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    mt.textColor = [UIColor colorWithRed:0.5 green:0.38 blue:0.13 alpha:1];
    [member addSubview:mt];

    UILabel *ms = [[UILabel alloc] initWithFrame:CGRectMake(48, 33, 260, 15)];
    ms.text = @"会员畅享千万好歌";
    ms.font = [UIFont systemFontOfSize:10];
    ms.textColor = [UIColor colorWithRed:0.62 green:0.52 blue:0.28 alpha:1];
    [member addSubview:ms];

    UIButton *memberHit = [UIButton buttonWithType:UIButtonTypeCustom];
    memberHit.frame = member.bounds;
    memberHit.tag = 4;
    [memberHit addTarget:self action:@selector(cardTapped:) forControlEvents:UIControlEventTouchUpInside];
    [member addSubview:memberHit];

    // 三卡片顶部：参考约 314pt
    y = 314;

    // 三卡片
    CGFloat gap = 14;
    CGFloat cw = (W - pad * 2 - gap * 2) / 3;
    // "喜欢"入口官方只有 40x40 图标、没有封面，抓到的都是灰渐变块；
    // 强制用语义图标（红渐变+心形），绝不用抓来的图，否则又是灰方块。
    UIImage *cov1 = nil;
    UIImage *cov2 = d.covers.count > 1 && [d.covers[1] isKindOfClass:[UIImage class]] ? d.covers[1] : nil;
    UIImage *cov3 = d.covers.count > 2 && [d.covers[2] isKindOfClass:[UIImage class]] ? d.covers[2] : nil;
    [self tileAtX:pad y:y width:cw title:@"喜欢" count:@"1" image:cov1 tag:1 symbol:@"heart.fill"];
    [self tileAtX:pad + cw + gap y:y width:cw title:@"最近" count:@"100" image:cov2 tag:2 symbol:@"clock.fill"];
    [self tileAtX:pad + (cw + gap) * 2 y:y width:cw title:@"已购" count:@"40" image:cov3 tag:3 symbol:@"bag.fill"];
    y += (cw - 12 + 48) + 22;  // 卡片高度(coverSide+48) + 间距

    // 歌单入口：对齐简洁版——灰色常规细字、两个 tab 靠得近，不再粗黑大字
    UIButton *mineList = [UIButton buttonWithType:UIButtonTypeCustom];
    mineList.frame = CGRectMake(pad, y, 60, 30);
    mineList.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [mineList setTitle:@"自建歌单" forState:UIControlStateNormal];
    [mineList setTitleColor:[UIColor colorWithWhite:0.42 alpha:1] forState:UIControlStateNormal];
    mineList.titleLabel.font = [UIFont systemFontOfSize:14];
    mineList.tag = 6;
    [mineList addTarget:self action:@selector(cardTapped:) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:mineList];

    UIButton *favList = [UIButton buttonWithType:UIButtonTypeCustom];
    favList.frame = CGRectMake(pad + 66, y, 60, 30);
    favList.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [favList setTitle:@"收藏歌单" forState:UIControlStateNormal];
    [favList setTitleColor:[UIColor colorWithWhite:0.42 alpha:1] forState:UIControlStateNormal];
    favList.titleLabel.font = [UIFont systemFontOfSize:14];
    favList.tag = 7;
    [favList addTarget:self action:@selector(cardTapped:) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:favList];
    y += 30 + 12;

    // 新建歌单：对齐简洁版——无白色大卡片，浅灰方块 + 深色文字直接落在页面底色上
    UIView *newRow = [[UIView alloc] initWithFrame:CGRectMake(pad, y, W - pad * 2, 52)];
    newRow.backgroundColor = [UIColor clearColor];
    [_scroll addSubview:newRow];

    UIView *plus = [[UIView alloc] initWithFrame:CGRectMake(0, 6, 40, 40)];
    plus.backgroundColor = [UIColor colorWithWhite:0.88 alpha:1];
    plus.layer.cornerRadius = 10;
    [newRow addSubview:plus];
    UILabel *plusLabel = [[UILabel alloc] initWithFrame:plus.bounds];
    plusLabel.text = @"+";
    plusLabel.font = [UIFont systemFontOfSize:26];
    plusLabel.textAlignment = NSTextAlignmentCenter;
    plusLabel.textColor = [UIColor colorWithWhite:0.45 alpha:1];
    [plus addSubview:plusLabel];

    UILabel *nl = [[UILabel alloc] initWithFrame:CGRectMake(52, 14, 240, 24)];
    nl.text = @"新建歌单";
    nl.font = [UIFont systemFontOfSize:14];
    nl.textColor = [UIColor colorWithWhite:0.35 alpha:1];
    [newRow addSubview:nl];

    UIButton *newHit = [UIButton buttonWithType:UIButtonTypeCustom];
    newHit.frame = newRow.bounds;
    newHit.tag = 5;
    [newHit addTarget:self action:@selector(cardTapped:) forControlEvents:UIControlEventTouchUpInside];
    [newRow addSubview:newHit];
    y += 52 + 30;

    _scroll.contentSize = CGSizeMake(W, y);
}

// 对已锚定的官方对象发真实触摸；锚点必须仍在窗口里，失效就静默跳过。
static BOOL QMTapAnchor(UIView *anchor) {
    if (!anchor || !anchor.window) return NO;
    return QMTapOfficialView(anchor, NULL);
}

// 可靠入口：合成触摸只发给 hitTest 命中的那一个 view，不会往响应链上传。
// 最近播放标题/歌单 tab 这类入口，命中的是无 target 的 UIButton 或 cell，
// 合成触摸"命中但无动作"。先沿祖先找真正有 action 的 UIControl / cell 代理，
// 再退化到合成触摸（覆盖自定义 touchesEnded）。
static BOOL QMTapAnchorReliable(UIView *anchor) {
    if (!anchor || !anchor.window) return NO;
    if (QMInvokeControl(anchor) > 0) return YES;
    return QMTapOfficialView(anchor, NULL);
}

// 切账号后官方"我的"页 view 树整体重建，旧锚点全部脱离 window（window==nil），
// 直接点击会静默失效。这里在点击瞬间校验：关键入口锚点任一失效，就从当前可见的
// 官方页重新提取数据并重锚，再把新锚点写回 self.data / 全局，随后照常走点击流程。
// 注意 QMCollectViews 已跳过 QMShellView，重提取不会把自绘层文字误当官方控件。
static void QMReanchorIfStale(QMShellView *ov) {
    if (!ov) return;
    QMShellData *d = ov.data;
    if (!d) return;
    BOOL stale = !d.likeAnchor.window || !d.recentAnchor.window || !d.purchasedAnchor.window;
    if (!stale) return;
    UIViewController *vc = QMDiagTopViewController();
    if (!vc || !vc.isViewLoaded || !vc.view.window) return;
    NSString *cls = NSStringFromClass([vc class]);
    if ([cls rangeOfString:@"MyMusic"].location == NSNotFound) return;  // 只认"我的"页
    QMShellHostVC = vc;
    QMShellData *fresh = QMExtractData(vc.view);
    if (!fresh) return;
    // 只替换锚点引用；头像/封面等展示数据保持不变，避免闪烁。
    d.likeAnchor = fresh.likeAnchor;
    d.recentAnchor = fresh.recentAnchor;
    d.purchasedAnchor = fresh.purchasedAnchor;
    d.memberAnchor = fresh.memberAnchor;
    d.settingAnchor = fresh.settingAnchor;
    d.createPlaylistAnchor = fresh.createPlaylistAnchor;
    d.selfPlaylistAnchor = fresh.selfPlaylistAnchor;
    d.favPlaylistAnchor = fresh.favPlaylistAnchor;
    // VIP/昵称若新数据抓到了也同步（切账号文案变化）。
    if (fresh.vipText.length) d.vipText = fresh.vipText;
    if (fresh.nickname.length) d.nickname = fresh.nickname;
    QMShellCurrentData = d;
}

- (void)cardTapped:(UIButton *)sender {
    QMReanchorIfStale(self);  // 切账号后锚点失效 → 现场重锚
    QMShellData *d = self.data;
    BOOL done = NO;
    switch (sender.tag) {
        case 1:  // 收藏（红框心形，不是封面卡片）
            done = QMTapAnchor(d.likeAnchor);
            if (!done) done = QMForwardTapToKeywords(@[@"收藏"]);
            break;
        case 2:  // 最近播放（红框标题行 = 整行 UIButton，不是封面卡片）
            done = QMTapAnchorReliable(d.recentAnchor);
            if (!done) done = QMForwardTapToKeywords(@[@"最近播放"]);
            break;
        case 3:  // 已购（红框购物袋）
            done = QMTapAnchor(d.purchasedAnchor);
            if (!done) done = QMForwardTapToKeywords(@[@"已购买", @"已购"]);
            break;
        case 4:  // 会员中心
            done = QMTapAnchor(d.memberAnchor);
            if (!done) done = QMForwardTapToKeywords(@[@"会员中心", @"绿钻会员"]);
            if (!done) done = QMForwardVipTap();
            break;
        // 歌单入口走可靠路径：label 命中的是无 target 的 UIButton，
        // 真实动作在 cell 的 didSelect，优先沿响应链找 cell/control 触发。
        case 5:  // 新建歌单
            done = QMTapAnchorReliable(d.createPlaylistAnchor);
            if (!done) done = QMForwardTapToKeywords(@[@"新建歌单", @"创建歌单"]);
            break;
        case 6:  // 自建歌单：靠触点 x 区分的 tab，必须带精确坐标
            done = QMTapPlaylistTab(d.selfPlaylistAnchor, @"自建歌单");
            break;
        case 7:  // 收藏歌单：同上
            done = QMTapPlaylistTab(d.favPlaylistAnchor, @"收藏歌单");
            break;
        default: break;
    }
    (void)done;
}

- (void)settingTapped {
    QMReanchorIfStale(self);  // 切账号后锚点失效 → 现场重锚
    // 点齿轮 = 官方右上角三条杠菜单；不收起自绘层、不跳回原界面。
    QMForwardSettingsTap();
}

@end

#pragma mark - Hook 安装

static NSMutableSet<NSString *> *QMHookedShellClasses;
static NSMutableDictionary<NSString *, NSValue *> *QMOrigViewDidAppear;
static BOOL QMShellInstalled = NO;

static void QMAttachShell(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    // 旧逻辑在这里直接 return：切账号后"我的"页重新出现却不刷新，VIP/昵称/
    // 锚点全是上一个账号的（锚点已脱离 window → 点击全失效）。改为重新提取刷新。
    BOOL reattach = (QMShellOverlay && QMShellOverlay.superview == vc.view);

    QMShellData *freshData = QMExtractData(vc.view);
    // 换账号检测：昵称变了 → 账号切换，丢弃旧账号的头像/封面/VIP，避免串数据。
    BOOL accountChanged = NO;
    if (reattach && QMShellCurrentData.nickname.length && freshData.nickname.length &&
        ![QMShellCurrentData.nickname isEqualToString:freshData.nickname]) {
        accountChanged = YES;
    }
    QMShellData *data = accountChanged ? freshData
                    : QMMergeShellData(freshData, QMShellCurrentData);

    if (!QMShellOverlay) {
        QMShellOverlay = [[QMShellView alloc] initWithFrame:vc.view.bounds];
        QMShellOverlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    QMShellOverlay.frame = vc.view.bounds;
    if (!reattach) {
        [vc.view addSubview:QMShellOverlay];
        [vc.view bringSubviewToFront:QMShellOverlay];
    }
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

    SEL sel = @selector(viewDidAppear:);
    const char *types = "v@:@";
    for (NSString *name in names) {
        Class cls = NSClassFromString(name);
        if (!cls) continue;  // 目标类不存在 → 静默跳过，官方改版也不会崩

        // 稳定性关键：class_getInstanceMethod 会沿继承链返回父类实现。
        // 若目标类没有自己覆写 viewDidAppear:，直接 method_setImplementation
        // 会改掉 UIViewController 的实现，造成全局污染。
        // 正确做法：先 class_addMethod 给它加一个专属实现（成功=原本没有），
        // 原来的 IMP 用 class_getMethodImplementation(superclass) 兜底。
        Method inherited = class_getInstanceMethod(cls, sel);
        if (!inherited) continue;
        IMP orig = method_getImplementation(inherited);
        BOOL added = class_addMethod(cls, sel, (IMP)QMMyViewDidAppearHook, method_getTypeEncoding(inherited));
        if (added) {
            // 原本继承父类实现：新增的 hook 已就位，原 IMP 就是继承来的那个
            QMOrigViewDidAppear[name] = [NSValue valueWithPointer:orig];
        } else {
            // 类自己已实现：安全替换它自己的 Method，不影响父类
            Method own = class_getInstanceMethod(cls, sel);
            QMOrigViewDidAppear[name] = [NSValue valueWithPointer:method_getImplementation(own)];
            method_setImplementation(own, (IMP)QMMyViewDidAppearHook);
        }
        (void)types;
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
    QMShellData *data = QMMergeShellData(QMExtractData(vc.view), QMShellCurrentData);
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

// 诊断用：取当前可见的顶层 VC（首页 or 我的页），不受自绘盖层 hostVC 限制。
// 这样在首页点「重新检测」也能拿到首页的详细控件清单（类名/frame/图尺寸），
// 是给首页做简洁页时精确锚定每日30首/百万收藏/猜你喜欢的关键依据。
static UIViewController *QMDiagTopViewController(void) {
    UIWindow *key = nil;
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (w.isKeyWindow) key = w;
            }
        }
    }
    if (!key) key = [[UIApplication sharedApplication] keyWindow];
    UIViewController *vc = key.rootViewController;
    if ([vc isKindOfClass:[UITabBarController class]]) {
        vc = ((UITabBarController *)vc).selectedViewController;
    }
    if ([vc isKindOfClass:[UINavigationController class]]) {
        vc = ((UINavigationController *)vc).visibleViewController ?: vc;
    }
    return vc;
}

+ (NSString *)debugDescriptionOfMyPage {
    UIViewController *vc = [QMShell hostViewController];
    // 锚点段仍用「我的」页 hostVC；详细控件清单改用当前可见页，
    // 于是切到首页点重新检测就能抓到首页那三块的真实控件信息。
    // 可能还没进过「我的」页（vc 为 nil），此时只输出当前页的详细清单。
    UIViewController *detailVC = QMDiagTopViewController() ?: vc;
    if (!detailVC) return @"（尚未取到可见页面）";
    QMShellData *d = QMMergeShellData(vc ? QMExtractData(vc.view) : nil, QMShellCurrentData);
    if (!d) d = [[QMShellData alloc] init];
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"昵称: %@\n", d.nickname ?: @"-"];
    [s appendFormat:@"VIP : %@\n", d.vipText ?: @"-"];
    [s appendFormat:@"头像: %@\n", d.avatar ? @"已取到" : @"未取到"];
    NSUInteger validCovers = 0;
    for (id c in d.covers) if ([c isKindOfClass:[UIImage class]]) validCovers++;
    [s appendFormat:@"封面: %lu 张（3 槽位，缺图用语义图标）\n", (unsigned long)validCovers];
    [s appendFormat:@"Tile 文字: %@\n", [d.tileTexts componentsJoinedByString:@" | "]];
    [s appendFormat:@"全部文字(前40): %@\n", [[d.allTexts subarrayWithRange:NSMakeRange(0, MIN(40, d.allTexts.count))] componentsJoinedByString:@" | "]];

    // 锚点命中情况：下次若某入口点不动/跳错，看这里就知道锚到了哪个官方对象。
    // 这些是「我的」页专属锚点，首页场景（vc 为 nil）没有意义，跳过。
    [s appendFormat:@"\n【入口锚点 · ✓=已锚定 ✗=未锚定】\n"];
    if (!vc || !vc.view.window) {
        [s appendString:@"  （当前不在「我的」页，无「我的」页锚点）\n"];
    } else {
    NSArray<NSString *> *anchorNames = @[@"喜欢", @"最近", @"已购", @"会员中心", @"设置", @"新建歌单", @"自建歌单", @"收藏歌单"];
    NSArray *anchorViews = @[
        d.likeAnchor ?: [NSNull null], d.recentAnchor ?: [NSNull null],
        d.purchasedAnchor ?: [NSNull null], d.memberAnchor ?: [NSNull null],
        d.settingAnchor ?: [NSNull null], d.createPlaylistAnchor ?: [NSNull null],
        d.selfPlaylistAnchor ?: [NSNull null], d.favPlaylistAnchor ?: [NSNull null]
    ];
    for (NSUInteger i = 0; i < anchorNames.count && i < anchorViews.count; i++) {
        id av = anchorViews[i];
        UIView *a = [av isKindOfClass:[UIView class]] ? (UIView *)av : nil;
        if (a) {
            CGRect af = QMFrameIn(a, vc.view);
            // 同时显示该坐标 hitTest 命中的官方控件，一眼定位"点到了谁"。
            UIView *ov = QMFindShellOverlay(vc);
            BOOL prev = ov.userInteractionEnabled;
            ov.userInteractionEnabled = NO;
            CGPoint ac = [a convertPoint:CGPointMake(a.bounds.size.width / 2, a.bounds.size.height / 2)
                                  toView:vc.view.window];
            UIView *hit = [vc.view.window hitTest:ac withEvent:nil];
            ov.userInteractionEnabled = prev;
            [s appendFormat:@"  ✓ %@ → %@ | %.0f,%.0f | 命中:%@\n", anchorNames[i],
                NSStringFromClass([a class]), af.origin.x, af.origin.y,
                hit ? NSStringFromClass([hit class]) : @"(nil)"];
        } else {
            [s appendFormat:@"  ✗ %@ → 未锚定\n", anchorNames[i]];
        }
        }
    }

    // 详细图像清单：抓当前可见页（首页 or 我的页），供首页简洁页精确锚定。
    NSString *detailCls = NSStringFromClass([detailVC class]);
    [s appendFormat:@"\n>>> 以下详细清单抓取页面: %@ <<<\n", detailCls];
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    NSMutableArray<UIImageView *> *images = [NSMutableArray array];
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    QMCollectViews(detailVC.view, labels, images, all, 0);
    [s appendFormat:@"\n【图像清单 %lu 个 · 类名|屏幕frame|图尺寸|template】\n", (unsigned long)images.count];
    int shown = 0;
    for (UIImageView *iv in images) {
        UIImage *img = QMVisibleImage(iv);
        if (!img) continue;
        CGRect f = QMFrameIn(iv, detailVC.view);
        if (f.size.width < 24) continue;  // 过滤小图标
        [s appendFormat:@"  %@ | %.0f,%.0f %.0fx%.0f | %.0fx%.0f | %@\n",
            NSStringFromClass([iv class]), f.origin.x, f.origin.y, f.size.width, f.size.height,
            img.size.width, img.size.height, QMTemplateImage(iv) ? @"TPL" : @"-"];
        if (++shown >= 90) break;
    }

    [s appendFormat:@"\n【文字清单 %lu 个 · 类名|屏幕frame|字号|文字】\n", (unsigned long)labels.count];
    shown = 0;
    for (UILabel *l in labels) {
        CGRect f = QMFrameIn(l, detailVC.view);
        if (f.origin.y > 900) continue;  // 覆盖整屏
        [s appendFormat:@"  %@ | %.0f,%.0f | %.0fpt | %@\n",
            NSStringFromClass([l class]), f.origin.x, f.origin.y, l.font.pointSize, l.text];
        if (++shown >= 90) break;
    }

    // 可点击控件清单：类名 / frame / 内部文字 / action 名。
    // 这是"类名锚定"的关键依据——每个入口对应唯一控件类，官方改版也稳定。
    [s appendFormat:@"\n【可点击控件清单 · 类名|屏幕frame|文字|手势action】\n"];
    shown = 0;
    for (UIView *v in all) {
        CGRect f = QMFrameIn(v, detailVC.view);
        if (f.origin.y > 900 || f.size.width < 20 || f.size.height < 20) continue;
        BOOL act = [v isKindOfClass:[UIControl class]] || v.gestureRecognizers.count > 0;
        if (!act) continue;
        NSMutableArray<NSString *> *acts = [NSMutableArray array];
        for (UIGestureRecognizer *g in v.gestureRecognizers) {
            for (id e in QMGestureEntries(g)) {
                NSString *n = QMEntrySelectorName(e);
                if (n.length) [acts addObject:n];
            }
        }
        // 收集控件子树里的文字
        NSMutableArray<UILabel *> *subL = [NSMutableArray array];
        NSMutableArray<UIImageView *> *subI = [NSMutableArray array];
        QMSubtree(v, subL, subI);
        NSMutableArray<NSString *> *txts = [NSMutableArray array];
        for (UILabel *sl in subL) if (sl.text.length) [txts addObject:sl.text];
        NSString *tx = [txts componentsJoinedByString:@"/"];
        NSString *ac = [acts componentsJoinedByString:@","];
        if (tx.length > 40) tx = [tx substringToIndex:40];
        if (ac.length > 60) ac = [ac substringToIndex:60];
        [s appendFormat:@"  %@%@ | %.0f,%.0f %.0fx%.0f | %@ | %@\n",
            NSStringFromClass([v class]), ([v isKindOfClass:[UIControl class]] ? @"(UIControl)" : @""),
            f.origin.x, f.origin.y, f.size.width, f.size.height, tx, ac];
        if (++shown >= 90) break;
    }
    return s;
}

@end
