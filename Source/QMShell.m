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
        if (iv.image) [images addObject:iv];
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

    // ---- 头像：优先 UIImageViewWithKeyInfo（QQ音乐专用头像控件），左上角用户卡内 ----
    UIImageView *avatar = nil;
    CGFloat bestScore = -CGFLOAT_MAX;
    for (UIImageView *iv in images) {
        if (QMTemplateImage(iv)) continue;
        CGRect f = QMFrameIn(iv, root);
        if (f.origin.x > 90 || f.origin.y < 120 || f.origin.y > 220) continue;  // 用户卡头像区
        if (f.size.width < 40 || f.size.width > 120) continue;
        UIImage *img = QMVisibleImage(iv);
        CGSize s = img.size;
        if (s.width < 40 || s.height < 40) continue;
        if (s.width / s.height < 0.75 || s.width / s.height > 1.33) continue;
        NSString *cls = NSStringFromClass([iv class]);
        // 头像控件加权最高，其次是画面里排在前面的（QQ企鹅那张）
        CGFloat score = ([cls rangeOfString:@"WithKeyInfo"].location != NSNotFound ? 1000 : 0)
                      + 120 - f.origin.x - f.origin.y * 0.05;
        if (score > bestScore) { bestScore = score; avatar = iv; }
    }
    data.avatar = QMVisibleImage(avatar);

    // ---- 封面：优先 QQ音乐专用封面控件 UIImageViewWithKeyInfo，位置在 tile 区 (y 140~260) ----
    // 诊断确认：真封面是 UIImageViewWithKeyInfo（150x150 / 300x300 / 600x600），
    // 普通 UIImageView 里的黑心/黑包是 tab 图标，绝不能当封面。
    NSMutableArray<UIImageView *> *coverCands = [NSMutableArray array];
    for (UIImageView *iv in images) {
        if (QMTemplateImage(iv)) continue;
        NSString *cls = NSStringFromClass([iv class]);
        BOOL isKey = [cls rangeOfString:@"WithKeyInfo"].location != NSNotFound;
        CGRect f = QMFrameIn(iv, root);
        if (f.origin.y < 130 || f.origin.y > 280) continue;             // tile 区
        if (f.size.width < 40) continue;
        UIImage *img = QMVisibleImage(iv);
        CGSize s = img.size;
        if (s.width < 60 || s.height < 60) continue;
        if (s.width / s.height < 0.7 || s.width / s.height > 1.4) continue;
        // 只收 WithKeyInfo；若该类太少再退而求其次收普通大图
        if (isKey || coverCands.count < 1) [coverCands addObject:iv];
    }
    // 若 WithKeyInfo 不足 3 张，补充 tile 区其他大图
    if (coverCands.count < 3) {
        for (UIImageView *iv in images) {
            if ([coverCands containsObject:iv] || QMTemplateImage(iv)) continue;
            CGRect f = QMFrameIn(iv, root);
            if (f.origin.y < 130 || f.origin.y > 280 || f.size.width < 60) continue;
            UIImage *img = QMVisibleImage(iv);
            if (img.size.width < 80) continue;
            [coverCands addObject:iv];
            if (coverCands.count >= 3) break;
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

// 触发一个 view 上所有可点击动作：UIControl + 手势。
// UIGestureRecognizer 的 target 存在私有 _targets 数组里（公开 target 属性通常为 nil），
// 用连点器项目验证过的写法：KVC 取 _targets -> _target/_action -> sendAction:to:from:。
// 全程 @try 保护，设手势 state 前后还原，避免破坏官方状态机。
static NSUInteger QMInvokeViewActions(UIView *v) {
    NSUInteger fired = 0;
    if ([v isKindOfClass:[UIControl class]]) {
        UIControl *c = (UIControl *)v;
        if (c.enabled) {
            @try { [c sendActionsForControlEvents:UIControlEventTouchUpInside]; fired++; }
            @catch (__unused NSException *e) {}
        }
    }
    for (UIGestureRecognizer *g in v.gestureRecognizers) {
        id entries = QMTryValue(g, @"_targets");
        if (![entries isKindOfClass:[NSArray class]] || ![(NSArray *)entries count]) continue;
        NSInteger prev = g.state;
        @try { [g setValue:@(UIGestureRecognizerStateRecognized) forKey:@"state"]; } @catch (__unused NSException *e) {}
        for (id entry in (NSArray *)entries) {
            id target = QMTryValue(entry, @"_target") ?: QMTryValue(entry, @"target");
            id action = QMTryValue(entry, @"_action") ?: QMTryValue(entry, @"action");
            NSString *name = nil;
            if ([action isKindOfClass:[NSString class]]) name = action;
            else if ([action isKindOfClass:[NSValue class]]) name = NSStringFromSelector([(NSValue *)action pointerValue]);
            if (!target || !name.length) continue;
            SEL sel = NSSelectorFromString(name);
            if ([[UIApplication sharedApplication] sendAction:sel to:target from:g forEvent:nil]) fired++;
        }
        @try { [g setValue:@(prev) forKey:@"state"]; } @catch (__unused NSException *e) {}
    }
    return fired;
}

static void QMInvokeControl(UIView *v) {
    if (!v) return;
    // 从 view 自身向上找最近的可点击对象并触发；一旦触发成功就停。
    UIView *cur = v;
    for (int i = 0; i < 8 && cur; i++) {
        if (QMInvokeViewActions(cur) > 0) return;
        cur = cur.superview;
    }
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
        QMInvokeControl(l);
        return;
    }
}

// 按屏幕坐标点击官方页面上的控件（设置齿轮触发右上角三条杠菜单）
static void QMForwardTapAtPoint(CGPoint screenPoint) {
    UIViewController *vc = [QMShell hostViewController];
    if (!vc) return;
    UIWindow *win = vc.view.window;
    if (!win) return;
    CGPoint p = [win convertPoint:screenPoint fromView:nil];
    UIView *hit = [win hitTest:p withEvent:nil];
    // 若命中自绘层，往官方层再找：遍历所有 view 找该点附近最合适的官方控件
    if (!hit || [NSStringFromClass([hit class]) rangeOfString:@"QMShellView"].location != NSNotFound) {
        NSMutableArray<UIView *> *all = [NSMutableArray array];
        NSMutableArray<UILabel *> *labels = [NSMutableArray array];
        NSMutableArray<UIImageView *> *images = [NSMutableArray array];
        QMCollectViews(vc.view, labels, images, all, 0);
        UIView *best = nil;
        CGFloat bestD = CGFLOAT_MAX;
        for (UIView *v in all) {
            CGRect f = QMFrameIn(v, vc.view);
            if (!CGRectContainsPoint(f, screenPoint)) continue;
            CGFloat cx = CGRectGetMidX(f), cy = CGRectGetMidY(f);
            CGFloat d = hypot(cx - screenPoint.x, cy - screenPoint.y);
            if (d < bestD && (v.gestureRecognizers.count || [v isKindOfClass:[UIControl class]])) {
                bestD = d; best = v;
            }
        }
        hit = best;
    }
    QMInvokeControl(hit);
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
        case 1:  // 喜欢：官方常在图标上无文字，按文字找不到就点 tile 区第一列坐标
            QMForwardTapToText(@"喜欢");
            QMForwardTapAtPoint(CGPointMake(70, 205));
            break;
        case 2: QMForwardTapToText(@"最近播放"); break;
        case 3: QMForwardTapToText(@"已购"); break;
        case 4: QMForwardTapToText(@"会员中心"); break;
        case 5: QMForwardTapToText(@"新建/导入歌单"); break;
        default: break;
    }
}

- (void)settingTapped {
    // 点齿轮 = 点官方右上角三条杠，打开菜单，不收起自绘层、不跳回原界面。
    // 右上角图标坐标（诊断：QMV21TintedAnimatedImageView 380,70 30x30 三条杠/装扮）。
    CGFloat sw = self.bounds.size.width;
    QMForwardTapAtPoint(CGPointMake(sw - 32, 82));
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

    // 头像 / 封面是异步网络图片，viewDidAppear 那一刻可能还没加载完 → 灰占位。
    // 延迟重取两次（0.6s / 1.8s），等图片到位后刷新自绘层。
    __weak UIViewController *weakVC = vc;
    __weak QMShellView *weakOverlay = QMShellOverlay;
    for (NSInteger i = 1; i <= 2; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(i == 1 ? 0.6 : 1.8) * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
            UIViewController *strongVC = weakVC;
            QMShellView *ov = weakOverlay;
            if (!strongVC || !ov || ov.superview != strongVC.view) return;
            QMShellData *d2 = QMExtractData(strongVC.view);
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
    QMShellData *data = QMExtractData(vc.view);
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
    QMShellData *d = QMExtractData(vc.view);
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
