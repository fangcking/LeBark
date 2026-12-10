#import "QMVPanel.h"
#import "QMVHook.h"
#import <UIKit/UIKit.h>

#if !__has_feature(objc_arc)
#error QMVPanel must be compiled with -fobjc-arc
#endif

static const CGFloat kBall   = 46;
static const CGFloat kWidth  = 320;
static const CGFloat kHeight = 372;
static const CGFloat kEdge   = 10;

#pragma mark - 穿透视图：空白处让触摸穿过，不吞 App 点击

@interface QMVPassthroughView : UIView
@end
@implementation QMVPassthroughView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

@interface QMVOverlayWindow : UIWindow
@end
@implementation QMVOverlayWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
- (BOOL)canBecomeKeyWindow { return NO; }
@end

@interface QMVOverlayVC : UIViewController
@end
@implementation QMVOverlayVC
- (void)loadView {
    QMVPassthroughView *v = [[QMVPassthroughView alloc] init];
    v.backgroundColor = [UIColor clearColor];
    self.view = v;
}
@end

#pragma mark - 面板

@interface QMVPanel ()
@property (nonatomic, strong) QMVOverlayWindow *window;
@property (nonatomic, strong) UIView *ball;
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, strong) UITextField *versionField;
@property (nonatomic, strong) UITextField *buildField;
@property (nonatomic, strong) UISwitch *enableSwitch;
@property (nonatomic, strong) UILabel *currentLabel;
@end

@implementation QMVPanel

+ (instancetype)shared {
    static QMVPanel *o; static dispatch_once_t once;
    dispatch_once(&once, ^{ o = [[QMVPanel alloc] init]; });
    return o;
}

// SceneDelegate 架构关键：iOS 13+ 新建 UIWindow 必须 initWithWindowScene: 绑定场景，
// 否则窗口不在任何 scene 的 windows 列表里，系统根本不渲染——表现为"注入成功但球不显示"。
// 前台激活的 scene 优先；尚未激活但有 scene 也接受（启动早期即可挂载）。
- (UIWindowScene *)activeScene {
    if (@available(iOS 13.0, *)) {
        UIApplication *app = [UIApplication sharedApplication];
        UIWindowScene *fallback = nil;
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
            if (!fallback) fallback = ws;
        }
        return fallback;
    }
    return nil;
}

- (UIWindow *)keyWindow {
    UIApplication *app = [UIApplication sharedApplication];
    UIWindowScene *scene = [self activeScene];
    if (scene) {
        for (UIWindow *w in scene.windows) {
            if (w.isKeyWindow && w != self.window) return w;
        }
        for (UIWindow *w in scene.windows) {
            if (w != self.window && w.bounds.size.width > 0) return w;
        }
    }
    for (UIWindow *w in app.windows) {
        if (w != self.window && w.bounds.size.width > 0) return w;
    }
    return nil;
}

- (void)present {
    // 幂等：已经建好且可见就跳过。
    if (self.window && !self.window.hidden) return;

    UIWindow *key = [self keyWindow];
    UIWindowScene *scene = [self activeScene];
    if (@available(iOS 13.0, *)) {
        // 没有 scene 就别硬建窗口：initWithFrame: 出来的窗口不在任何场景里，不会显示，
        // 还会被 self.window 幂等逻辑挡住后续重试。直接返回，等下一轮通知/重试。
        if (!scene) return;
    }
    CGRect bounds = key.bounds;
    if (bounds.size.width <= 0 && scene) bounds = scene.coordinateSpace.bounds;
    if (bounds.size.width <= 0) bounds = [UIScreen mainScreen].bounds;

    QMVOverlayWindow *win = nil;
    if (@available(iOS 13.0, *)) {
        if (scene) {
            win = [[QMVOverlayWindow alloc] initWithWindowScene:scene];
            win.frame = bounds;
        }
    }
    if (!win) win = [[QMVOverlayWindow alloc] initWithFrame:bounds];
    win.windowLevel = UIWindowLevelAlert + 10;
    win.backgroundColor = [UIColor clearColor];
    QMVOverlayVC *vc = [[QMVOverlayVC alloc] init];
    win.rootViewController = vc;

    // 关键：不 makeKeyAndVisible、不抢 keyWindow（Flutter/SceneDelegate 下会立刻失去显示）。
    // 绑定 scene + 设 rootVC + win.hidden=NO 即可显示。
    UIView *root = vc.view;  // 触发 loadView 建立 passthrough 根视图
    win.hidden = NO;
    self.window = win;

    // 悬浮球（可拖动）
    CGFloat by = CGRectGetMidY(bounds) - kBall/2;
    UIView *ball = [[UIView alloc] initWithFrame:CGRectMake(CGRectGetWidth(bounds)-kBall-kEdge, by, kBall, kBall)];
    ball.backgroundColor = [UIColor colorWithRed:0.10 green:0.11 blue:0.14 alpha:0.92];
    ball.layer.cornerRadius = kBall/2;
    ball.layer.shadowColor = [UIColor blackColor].CGColor;
    ball.layer.shadowOpacity = 0.35;
    ball.layer.shadowRadius = 6;
    ball.userInteractionEnabled = YES;
    UILabel *icon = [[UILabel alloc] initWithFrame:ball.bounds];
    icon.text = @"V";
    icon.textColor = [UIColor colorWithRed:0.98 green:0.78 blue:0.28 alpha:1];
    icon.font = [UIFont boldSystemFontOfSize:22];
    icon.textAlignment = NSTextAlignmentCenter;
    [ball addSubview:icon];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(ballTapped)];
    [ball addGestureRecognizer:tap];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(ballPanned:)];
    [ball addGestureRecognizer:pan];
    [root addSubview:ball];
    self.ball = ball;

    // 配置面板
    UIView *p = [[UIView alloc] initWithFrame:CGRectMake(CGRectGetWidth(bounds)-kWidth-kEdge, by-40, kWidth, kHeight)];
    p.backgroundColor = [UIColor colorWithRed:0.08 green:0.09 blue:0.12 alpha:0.97];
    p.layer.cornerRadius = 16;
    p.layer.shadowColor = [UIColor blackColor].CGColor;
    p.layer.shadowOpacity = 0.4;
    p.layer.shadowRadius = 10;
    p.hidden = YES;
    [root addSubview:p];
    self.panel = p;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, 12, kWidth-32, 24)];
    title.text = @"版本号配置 · 注入插件";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont boldSystemFontOfSize:16];
    [p addSubview:title];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(16, 38, kWidth-32, 32)];
    sub.text = @"改完需完全退出 App 再重开，服务器才会读到新版本";
    sub.textColor = [UIColor colorWithWhite:0.65 alpha:1];
    sub.font = [UIFont systemFontOfSize:11];
    sub.numberOfLines = 2;
    [p addSubview:sub];

    self.currentLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 76, kWidth-32, 34)];
    self.currentLabel.textColor = [UIColor colorWithRed:0.55 green:0.85 blue:0.62 alpha:1];
    self.currentLabel.font = [UIFont systemFontOfSize:12];
    self.currentLabel.numberOfLines = 2;
    [p addSubview:self.currentLabel];

    // 版本号输入
    UILabel *vl = [[UILabel alloc] initWithFrame:CGRectMake(16, 122, 76, 30)];
    vl.text = @"版本号"; vl.textColor = [UIColor lightGrayColor]; vl.font = [UIFont systemFontOfSize:13];
    [p addSubview:vl];
    self.versionField = [self makeField:CGRectMake(92, 122, kWidth-108, 30) placeholder:@"例：2.5.0" into:p];

    // 构建号输入
    UILabel *bl = [[UILabel alloc] initWithFrame:CGRectMake(16, 160, 76, 30)];
    bl.text = @"构建号"; bl.textColor = [UIColor lightGrayColor]; bl.font = [UIFont systemFontOfSize:13];
    [p addSubview:bl];
    self.buildField = [self makeField:CGRectMake(92, 160, kWidth-108, 30) placeholder:@"例：250000（可留空）" into:p];

    // 启用开关
    UILabel *el = [[UILabel alloc] initWithFrame:CGRectMake(16, 204, 180, 30)];
    el.text = @"启用版本覆盖"; el.textColor = [UIColor whiteColor]; el.font = [UIFont systemFontOfSize:13];
    [p addSubview:el];
    self.enableSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(kWidth-70, 204, 50, 30)];
    [self.enableSwitch addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
    [p addSubview:self.enableSwitch];

    [self makeButton:@"保存" frame:CGRectMake(16, 246, kWidth-32, 40) tag:1 into:p];
    [self makeButton:@"关闭覆盖（恢复原版）" frame:CGRectMake(16, 294, kWidth-32, 36) tag:2 into:p];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(16, 340, kWidth-32, 24)];
    hint.text = @"留空并关闭 = 完全不干预；仅填版本号即可";
    hint.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    hint.font = [UIFont systemFontOfSize:11];
    [p addSubview:hint];

    [self refresh];
}

- (UITextField *)makeField:(CGRect)frame placeholder:(NSString *)ph into:(UIView *)parent {
    UITextField *f = [[UITextField alloc] initWithFrame:frame];
    f.placeholder = ph;
    f.textColor = [UIColor whiteColor];
    f.font = [UIFont systemFontOfSize:13];
    f.borderStyle = UITextBorderStyleRoundedRect;
    f.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1];
    f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    f.returnKeyType = UIReturnKeyDone;
    f.delegate = (id<UITextFieldDelegate>)self;
    [parent addSubview:f];
    return f;
}

- (void)makeButton:(NSString *)title frame:(CGRect)frame tag:(NSInteger)tag into:(UIView *)parent {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = frame;
    b.tag = tag;
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.backgroundColor = tag == 1 ? [UIColor colorWithRed:0.16 green:0.52 blue:0.86 alpha:1]
                                 : [UIColor colorWithWhite:0.22 alpha:1];
    b.layer.cornerRadius = 10;
    [b addTarget:self action:@selector(buttonTapped:) forControlEvents:UIControlEventTouchUpInside];
    [parent addSubview:b];
}

- (void)refresh {
    self.enableSwitch.on = [QMVHook isEnabled];
    self.versionField.text = [QMVHook configuredVersion] ?: @"";
    self.buildField.text = [QMVHook configuredBuild] ?: @"";
    self.currentLabel.text = [NSString stringWithFormat:@"当前 App 读到：版本 %@  /  构建 %@",
                              [QMVHook effectiveVersion], [QMVHook effectiveBuild]];
}

- (void)switchChanged:(UISwitch *)sender {
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn forKey:kQMVEnabledKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self refresh];
}

- (void)buttonTapped:(UIButton *)b {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (b.tag == 1) { // 保存
        NSString *v = [self.versionField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *build = [self.buildField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        [ud setObject:v forKey:kQMVVersionKey];
        [ud setObject:build forKey:kQMVBuildKey];
        [ud setBool:YES forKey:kQMVEnabledKey];
        [ud synchronize];
        [self refresh];
        [self flashLabel:@"已保存，请完全退出 App 再重开"];
    } else if (b.tag == 2) { // 关闭
        [ud setBool:NO forKey:kQMVEnabledKey];
        [ud synchronize];
        [self refresh];
        [self flashLabel:@"已关闭覆盖，重启后恢复原版"];
    }
}

- (void)flashLabel:(NSString *)msg {
    self.currentLabel.text = msg;
    self.currentLabel.textColor = [UIColor colorWithRed:1 green:0.8 blue:0.3 alpha:1];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refresh];
    });
}

- (void)ballTapped {
    self.panel.hidden = !self.panel.hidden;
    if (!self.panel.hidden) [self refresh];
}

- (void)ballPanned:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self.window];
    CGPoint c = self.ball.center;
    c.x += t.x; c.y += t.y;
    CGRect b = self.window.bounds;
    c.x = MAX(kBall/2+kEdge, MIN(c.x, CGRectGetWidth(b)-kBall/2-kEdge));
    c.y = MAX(kBall/2+kEdge, MIN(c.y, CGRectGetHeight(b)-kBall/2-kEdge));
    self.ball.center = c;
    self.panel.frame = CGRectMake(MIN(c.x+kBall/2+kEdge, CGRectGetWidth(b)-kWidth-kEdge),
                                  MIN(MAX(c.y-kHeight/2, kEdge), CGRectGetHeight(b)-kHeight-kEdge),
                                  kWidth, kHeight);
    [g setTranslation:CGPointZero inView:self.window];
}

#pragma mark - UITextFieldDelegate
- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

@end
