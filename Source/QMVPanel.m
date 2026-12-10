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

// 诊断日志：同时写到 App 的 tmp 和 Documents，用户可用 Filza 查看。
// 目的是定位"注入后没球"到底卡在哪一步（constructor / 找窗口 / 挂载）。
void QMVWriteDiag(NSString *msg) {
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm:ss";
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [df stringFromDate:[NSDate date]], msg];
    // 剪贴板兜底：用户打开任意输入框长按粘贴即可看到诊断，不必去找 App 沙盒目录。
    @try {
        UIPasteboard *pb = [UIPasteboard generalPasteboard];
        NSString *prev = pb.string ?: @"";
        if ([prev rangeOfString:@"QMVersionSpoof DIAG"].location == NSNotFound) {
            prev = @"QMVersionSpoof DIAG =====";
        }
        pb.string = [prev stringByAppendingFormat:@"\n%@", line];
    } @catch (NSException *e) { /* 剪贴板失败不影响功能 */ }

    NSArray *paths = @[
        @"/tmp/qmvspoof_diag.log",
        @"/private/tmp/qmvspoof_diag.log",
        [NSTemporaryDirectory() stringByAppendingPathComponent:@"qmvspoof_diag.log"],
        [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/qmvspoof_diag.log"]
    ];
    for (NSString *p in paths) {
        @try {
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:p];
            if (!fh) {
                [[NSData data] writeToFile:p atomically:YES];
                fh = [NSFileHandle fileHandleForWritingAtPath:p];
            }
            if (fh) {
                [fh seekToEndOfFile];
                [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
                [fh closeFile];
            }
        } @catch (NSException *e) { /* 日志失败不影响功能 */ }
    }
}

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
@property (nonatomic, strong) UIWindow *window;      // 宿主窗口（App 现有窗口，不新建）
@property (nonatomic, strong) UIView *hostRoot;      // 挂在宿主窗口上的穿透容器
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

// 找 App 现有主窗口作为宿主：不新建任何窗口，直接把穿透容器挂上去。
// 遍历顺序：keyWindow → scene.windows 里第一个可见的 → app.windows → delegate.window。
// 用 app.windows/delegate 兜底是关键——某些 Flutter 应用 connectedScenes 拿不到 UIWindowScene。
- (UIWindow *)keyWindow {
    UIApplication *app = [UIApplication sharedApplication];
    UIWindow *result = nil;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    result = app.keyWindow;
#pragma clang diagnostic pop
    if (result && result.bounds.size.width > 0) return result;

    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (w.isKeyWindow && w.bounds.size.width > 0) return w;
            }
        }
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (!w.hidden && w.bounds.size.width > 0) return w;
            }
        }
    }
    for (UIWindow *w in app.windows) {
        if (!w.hidden && w.bounds.size.width > 0) return w;
    }
    id<UIApplicationDelegate> del = app.delegate;
    if ([del respondsToSelector:@selector(window)]) {
        UIWindow *dw = (UIWindow *)[del performSelector:@selector(window)];
        if (dw && dw.bounds.size.width > 0) return dw;
    }
    return nil;
}

// 球是否真的在一个"当前可见窗口"上（防止挂到临时窗口 / rootView 被替换后丢失）。
- (BOOL)ballIsOnLiveWindow {
    if (!self.ball || !self.ball.superview) return NO;
    UIWindow *ballWin = self.ball.window;
    UIWindow *live = [self keyWindow];
    return ballWin && !ballWin.hidden && ballWin == live;
}

- (void)present {
    // 幂等：球确实在当前可见窗口上才跳过；否则（挂到临时窗/宿主被换）重挂。
    if ([self ballIsOnLiveWindow]) return;
    UIView *curHostView = self.window.rootViewController ? self.window.rootViewController.view : self.window;
    if (self.hostRoot && curHostView && self.hostRoot.superview != curHostView) {
        [self.hostRoot removeFromSuperview];
        self.hostRoot = nil; self.ball = nil; self.panel = nil;
    } else if (self.ball && self.ball.superview) {
        [self.ball removeFromSuperview];
        self.ball = nil; self.panel = nil;
    }

    UIWindow *host = [self keyWindow];
    if (!host) {
        QMVWriteDiag(@"present: 找不到宿主窗口，等下一轮重试");
        return;
    }
    CGRect bounds = host.bounds;
    if (bounds.size.width <= 0) bounds = [UIScreen mainScreen].bounds;

    // 核心：不新建 UIWindow。直接把穿透容器挂到 App 现有主窗口上，
    // 宿主可见 → 球必然可见；也不存在 scene 绑定 / keyWindow 抢占问题。
    QMVPassthroughView *root = [[QMVPassthroughView alloc] initWithFrame:bounds];
    root.backgroundColor = [UIColor clearColor];
    root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    UIView *hostView = host.rootViewController ? host.rootViewController.view : host;
    [hostView addSubview:root];
    self.window = host;
    self.hostRoot = root;
    QMVWriteDiag([NSString stringWithFormat:@"present: 已挂载到宿主 %@ / root=%@ / bounds=%@",
                  NSStringFromClass([host class]), NSStringFromClass([hostView class]), NSStringFromCGRect(bounds)]);

    // 悬浮球（可拖动）
    CGFloat by = CGRectGetMidY(bounds) - kBall/2;
    UIView *ball = [[UIView alloc] initWithFrame:CGRectMake(CGRectGetWidth(bounds)-kBall-kEdge, by, kBall, kBall)];
    ball.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];  // 透黑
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

    // 配置面板：整体左移，避开右侧的球，保证球始终可点（点球也能收起面板）。
    CGFloat panelX = MAX(kEdge, CGRectGetWidth(bounds)-kWidth-kEdge-kBall-kEdge);
    UIView *p = [[UIView alloc] initWithFrame:CGRectMake(panelX, by-40, kWidth, kHeight)];
    p.backgroundColor = [UIColor colorWithRed:0.08 green:0.09 blue:0.12 alpha:0.97];
    p.layer.cornerRadius = 16;
    p.layer.shadowColor = [UIColor blackColor].CGColor;
    p.layer.shadowOpacity = 0.4;
    p.layer.shadowRadius = 10;
    p.hidden = YES;
    [root addSubview:p];
    self.panel = p;

    // 明确的关闭按钮（面板右上角），点它必定收起面板。
    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.frame = CGRectMake(kWidth-40, 8, 32, 32);
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:18];
    [closeBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    closeBtn.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
    closeBtn.layer.cornerRadius = 16;
    [closeBtn addTarget:self action:@selector(closePanel) forControlEvents:UIControlEventTouchUpInside];
    [p addSubview:closeBtn];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, 12, kWidth-52, 24)];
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

- (void)closePanel {
    self.panel.hidden = YES;
    [self.versionField resignFirstResponder];
    [self.buildField resignFirstResponder];
}

- (void)ballTapped {
    self.panel.hidden = !self.panel.hidden;
    if (!self.panel.hidden) {
        [self refresh];
        // 球浮到面板上层：即使有重叠，点球也一定能收起面板。
        [self.hostRoot bringSubviewToFront:self.ball];
    }
}

- (void)ballPanned:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self.window];
    CGPoint c = self.ball.center;
    c.x += t.x; c.y += t.y;
    CGRect b = self.window.bounds;
    c.x = MAX(kBall/2+kEdge, MIN(c.x, CGRectGetWidth(b)-kBall/2-kEdge));
    c.y = MAX(kBall/2+kEdge, MIN(c.y, CGRectGetHeight(b)-kBall/2-kEdge));
    self.ball.center = c;
    // 面板放到球左侧；空间不够（球靠左）时才放右侧，始终尽量不遮球。
    CGFloat px = c.x - kBall/2 - kEdge - kWidth;
    if (px < kEdge) px = c.x + kBall/2 + kEdge;
    px = MAX(kEdge, MIN(px, CGRectGetWidth(b)-kWidth-kEdge));
    CGFloat py = MIN(MAX(c.y-kHeight/2, kEdge), CGRectGetHeight(b)-kHeight-kEdge);
    self.panel.frame = CGRectMake(px, py, kWidth, kHeight);
    [g setTranslation:CGPointZero inView:self.window];
}

#pragma mark - UITextFieldDelegate
- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

@end
