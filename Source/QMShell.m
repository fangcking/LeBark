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

#pragma mark - 通用视图收集

static void QMCollectViews(UIView *v,
                           NSMutableArray<UILabel *> *labels,
                           NSMutableArray<UIImageView *> *images,
                           NSMutableArray<UIView *> *all,
                           int depth) {
    if (!v || depth > 14) return;
    [all addObject:v];
    if ([v isKindOfClass:[UILabel class]]) {
        UILabel *l = (UILabel *)v;
        if (l.text.length) [labels addObject:l];
    }
    if ([v isKindOfClass:[UIImageView class]]) {
        UIImageView *iv = (UIImageView *)v;
        if (iv.image) [images addObject:iv];
    }
    for (UIView *sub in v.subviews) QMCollectViews(sub, labels, images, all, depth + 1);
}

static BOOL QMClassContains(UIView *v, NSString *fragment) {
    NSString *cls = NSStringFromClass([v class]);
    return [cls rangeOfString:fragment options:NSCaseInsensitiveSearch].location != NSNotFound;
}

static UIView *QMFindFirst(NSArray<UIView *> *views, NSString *fragment) {
    for (UIView *v in views) if (QMClassContains(v, fragment)) return v;
    return nil;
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

    // 用户卡：SNCUserInfoCardViewV21 / UserInfoCard
    UIView *card = QMFindFirst(all, @"UserInfoCard");
    NSMutableArray<UILabel *> *cardLabels = [NSMutableArray array];
    NSMutableArray<UIImageView *> *cardImages = [NSMutableArray array];
    if (card) {
        QMSubtree(card, cardLabels, cardImages);
    } else {
        cardLabels = [labels mutableCopy];
        cardImages = [images mutableCopy];
    }

    // 昵称：用户卡里第一个「像昵称」的文字（排除 VIP / 领现金 / 会员 / 数字过长）
    for (UILabel *l in cardLabels) {
        NSString *t = l.text;
        if (!t.length) continue;
        if ([t rangeOfString:@"VIP"].location != NSNotFound) continue;
        if ([t rangeOfString:@"领现金"].location != NSNotFound) continue;
        if ([t rangeOfString:@"会员"].location != NSNotFound) continue;
        if ([t rangeOfString:@"勋章"].location != NSNotFound) continue;
        if (t.length > 24) continue;
        data.nickname = t;
        break;
    }

    // VIP：用户卡里含 VIP 的文字
    for (UILabel *l in cardLabels) {
        if ([l.text rangeOfString:@"VIP"].location != NSNotFound ||
            [l.text rangeOfString:@"绿钻"].location != NSNotFound) {
            data.vipText = l.text;
            break;
        }
    }

    // 头像：用户卡里最小的方形图片（头像是卡片里尺寸最小的方图）
    UIImageView *best = nil;
    CGFloat bestArea = CGFLOAT_MAX;
    for (UIImageView *iv in cardImages) {
        CGSize s = iv.image.size;
        if (s.width <= 0 || s.height <= 0) continue;
        CGFloat ratio = s.width / s.height;
        if (ratio < 0.7 || ratio > 1.4) continue;
        CGFloat area = s.width * s.height;
        if (area < bestArea) { bestArea = area; best = iv; }
    }
    data.avatar = best.image;

    // 三张封面：来自收藏/最近/已购的 tile 视图
    NSMutableArray<UIImage *> *covers = [NSMutableArray array];
    NSMutableArray<NSString *> *tileTexts = [NSMutableArray array];
    NSArray<UIView *> *tiles = QMFindAll(all, @"CardTile");
    if (tiles.count < 3) {
        tiles = QMFindAll(all, @"NicheSongList");
    }
    for (UIView *tile in tiles) {
        NSMutableArray<UILabel *> *tl = [NSMutableArray array];
        NSMutableArray<UIImageView *> *ti = [NSMutableArray array];
        QMSubtree(tile, tl, ti);
        for (UILabel *l in tl) [tileTexts addObject:l.text];
        // 取 tile 内面积最大的方图当封面
        UIImageView *cover = nil;
        CGFloat area = 0;
        for (UIImageView *iv in ti) {
            CGSize s = iv.image.size;
            CGFloat a = s.width * s.height;
            if (a > area && s.width > 30) { area = a; cover = iv; }
        }
        if (cover.image) [covers addObject:cover.image];
    }
    data.covers = covers;
    data.tileTexts = tileTexts;
    return data;
}

#pragma mark - 点击转发：把事件送回官方对应控件

static void QMInvokeControl(UIView *v) {
    if ([v isKindOfClass:[UIControl class]]) {
        UIControl *c = (UIControl *)v;
        [c sendActionsForControlEvents:UIControlEventTouchUpInside];
        return;
    }
    // 找手势识别器的 target/action
    for (UIGestureRecognizer *g in v.gestureRecognizers) {
        NSArray *targets = [g valueForKey:@"_targets"];
        for (id t in targets) {
            id target = [t valueForKey:@"_target"];
            NSString *selName = [t valueForKey:@"_action"];
            if (!target || !selName) continue;
            SEL sel = NSSelectorFromString(selName);
            if ([target respondsToSelector:sel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [target performSelector:sel withObject:g];
#pragma clang diagnostic pop
                return;
            }
        }
    }
    // 再向父视图找一层
    if (v.superview && v.superview != v) QMInvokeControl(v.superview);
}

// 在官方视图树里找含关键字的文字，然后触发它所在的控件
static void QMForwardTapToText(NSString *keyword) {
    UIViewController *vc = [QMShell hostViewController];
    if (!vc) return;
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    NSMutableArray<UIImageView *> *images = [NSMutableArray array];
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    QMCollectViews(vc.view, labels, images, all, 0);

    for (UILabel *l in labels) {
        if ([l.text rangeOfString:keyword].location == NSNotFound) continue;
        UIView *v = l;
        for (int i = 0; i < 5 && v; i++) {
            if ([v isKindOfClass:[UIControl class]] || v.gestureRecognizers.count) {
                QMInvokeControl(v);
                return;
            }
            v = v.superview;
        }
        // 没找到控件，直接找同级可点击父视图
        if (l.superview) QMInvokeControl(l.superview);
        return;
    }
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
    play.frame = CGRectMake(w - 40, w + 16, 26, 26);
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

    // 标题
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, 200, 40)];
    title.text = @"Mine";
    title.font = [UIFont boldSystemFontOfSize:30];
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
        case 1: QMForwardTapToText(@"喜欢"); break;
        case 2: QMForwardTapToText(@"最近"); break;
        case 3: QMForwardTapToText(@"已购"); break;
        case 4: QMForwardTapToText(@"会员中心"); break;
        case 5: QMForwardTapToText(@"新建歌单"); break;
        default: break;
    }
}

- (void)settingTapped {
    QMForwardTapToText(@"设置");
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

    QMShellData *data = QMExtractData(vc.view);

    if (!QMShellOverlay) {
        QMShellOverlay = [[QMShellView alloc] initWithFrame:vc.view.bounds];
        QMShellOverlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    QMShellOverlay.frame = vc.view.bounds;
    [vc.view addSubview:QMShellOverlay];
    [vc.view bringSubviewToFront:QMShellOverlay];
    [QMShellOverlay applyData:data];
    QMShellHostVC = vc;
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
    QMShellData *data = QMExtractData(vc.view);
    [QMShellOverlay applyData:data];
}

+ (NSString *)debugDescriptionOfMyPage {
    UIViewController *vc = [QMShell hostViewController];
    if (!vc) return @"（尚未进入「我的」页）";
    QMShellData *d = QMExtractData(vc.view);
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"昵称: %@\n", d.nickname ?: @"-"];
    [s appendFormat:@"VIP : %@\n", d.vipText ?: @"-"];
    [s appendFormat:@"头像: %@\n", d.avatar ? @"已取到" : @"未取到"];
    [s appendFormat:@"封面: %lu 张\n", (unsigned long)d.covers.count];
    [s appendFormat:@"Tile 文字: %@\n", [d.tileTexts componentsJoinedByString:@" | "]];
    [s appendFormat:@"全部文字(前40): %@\n", [[d.allTexts subarrayWithRange:NSMakeRange(0, MIN(40, d.allTexts.count))] componentsJoinedByString:@" | "]];
    return s;
}

@end
