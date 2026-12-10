#import "QMOverlay.h"
#import "QMReport.h"
#import <UIKit/UIKit.h>

static const CGFloat kBallSize = 44;
static const CGFloat kPanelWidth = 320;
static const CGFloat kPanelHeight = 452;
static const CGFloat kEdgeMargin = 8;

#pragma mark - 穿透视图：空白处让触摸穿过去

@interface QMPassthroughView : UIView
@end
@implementation QMPassthroughView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

#pragma mark - 置顶窗口：不抢 keyWindow，避免影响输入框和键盘

@interface QMOverlayWindow : UIWindow
@end
@implementation QMOverlayWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
- (BOOL)canBecomeKeyWindow {
    return NO;
}
@end

@interface QMOverlayRootViewController : UIViewController
@end
@implementation QMOverlayRootViewController
- (void)loadView {
    QMPassthroughView *root = [[QMPassthroughView alloc] init];
    root.backgroundColor = [UIColor clearColor];
    self.view = root;
}
@end

#pragma mark - Overlay

@interface QMOverlay : NSObject
@property (nonatomic, strong) QMOverlayWindow *window;
@property (nonatomic, strong) UIView *ball;
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UIButton *clipButton;
@property (nonatomic, assign) BOOL panelVisible;
@end

@implementation QMOverlay

+ (instancetype)shared {
    static QMOverlay *instance = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[self alloc] init]; });
    return instance;
}

- (UIButton *)makeButtonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
    btn.layer.cornerRadius = 8;
    btn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)buildIfNeeded {
    if (self.window) return;

    CGRect screen = [UIScreen mainScreen].bounds;
    QMOverlayWindow *win = [[QMOverlayWindow alloc] initWithFrame:screen];
    win.windowLevel = UIWindowLevelAlert + 10;
    win.backgroundColor = [UIColor clearColor];
    win.rootViewController = [[QMOverlayRootViewController alloc] init];

    QMPassthroughView *root = [[QMPassthroughView alloc] initWithFrame:screen];
    [win.rootViewController.view addSubview:root];

    // ---- 悬浮球 ----
    UIView *ball = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kBallSize, kBallSize)];
    UIColor *tint = [UIColor colorWithRed:0.30 green:0.58 blue:1.00 alpha:1];
    ball.backgroundColor = [tint colorWithAlphaComponent:0.20];
    ball.layer.cornerRadius = kBallSize / 2;
    ball.layer.borderWidth = 1;
    ball.layer.borderColor = [tint colorWithAlphaComponent:0.55].CGColor;
    ball.center = CGPointMake(screen.size.width - kEdgeMargin - kBallSize / 2,
                              screen.size.height * 0.30);

    UIImageView *icon = [[UIImageView alloc] initWithFrame:CGRectInset(ball.bounds, 12, 12)];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:17
                                                                                     weight:UIImageSymbolWeightSemibold];
    UIImage *img = [UIImage systemImageNamed:@"doc.text.magnifyingglass" withConfiguration:cfg];
    if (!img) img = [UIImage systemImageNamed:@"info.circle.fill" withConfiguration:cfg];
    if (!img) img = [UIImage systemImageNamed:@"magnifyingglass" withConfiguration:cfg];
    icon.image = img;
    icon.tintColor = [tint colorWithAlphaComponent:0.95];
    [ball addSubview:icon];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(ballTapped)];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(ballDragged:)];
    [ball addGestureRecognizer:tap];
    [ball addGestureRecognizer:pan];
    [root addSubview:ball];
    self.ball = ball;

    // ---- 面板 ----
    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kPanelWidth, kPanelHeight)];
    panel.backgroundColor = [UIColor colorWithRed:0.09 green:0.10 blue:0.13 alpha:0.97];
    panel.layer.cornerRadius = 14;
    panel.hidden = YES;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(14, 12, kPanelWidth - 28, 22)];
    title.text = @"界面诊断 · v0.1";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [panel addSubview:title];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(14, 34, kPanelWidth - 28, 16)];
    hint.text = @"只读不改动 · 首页 / 我的 各点一次检测";
    hint.textColor = [UIColor colorWithWhite:0.62 alpha:1];
    hint.font = [UIFont systemFontOfSize:11];
    [panel addSubview:hint];

    UITextView *tv = [[UITextView alloc] initWithFrame:CGRectMake(10, 54, kPanelWidth - 20, 340)];
    tv.backgroundColor = [UIColor colorWithRed:0.05 green:0.06 blue:0.08 alpha:1];
    tv.textColor = [UIColor colorWithWhite:0.88 alpha:1];
    tv.font = [UIFont fontWithName:@"Menlo" size:10] ?: [UIFont systemFontOfSize:10];
    tv.editable = NO;
    tv.selectable = YES;
    tv.showsVerticalScrollIndicator = YES;
    tv.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);
    tv.layer.cornerRadius = 8;
    [panel addSubview:tv];
    self.textView = tv;

    UIButton *copy = [self makeButtonWithTitle:@"复制全部" action:@selector(copyTapped)];
    copy.frame = CGRectMake(10, 402, 142, 36);
    copy.tag = 101;
    [panel addSubview:copy];
    self.clipButton = copy;

    UIButton *refresh = [self makeButtonWithTitle:@"重新检测" action:@selector(refreshTapped)];
    refresh.frame = CGRectMake(168, 402, 142, 36);
    [panel addSubview:refresh];

    [root addSubview:panel];
    self.panel = panel;

    win.hidden = NO;
    self.window = win;

    [self refreshReport];
}

- (void)refreshReport {
    NSString *text = QMReportBuildText();
    NSString *path = QMReportSaveText(text);
    if (path.length) {
        text = [text stringByAppendingFormat:@"\n已保存到：\n%@\n", path];
    }
    self.textView.text = text;
    [self.textView setContentOffset:CGPointZero animated:NO];
}

- (void)copyTapped {
    UIPasteboard *pb = [UIPasteboard generalPasteboard];
    pb.string = self.textView.text ?: @"";
    [self.clipButton setTitle:@"已复制 ✓" forState:UIControlStateNormal];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self.clipButton setTitle:@"复制全部" forState:UIControlStateNormal];
    });
}

- (void)refreshTapped {
    [self refreshReport];
}

- (void)ballTapped {
    self.panelVisible = !self.panelVisible;
    self.panel.hidden = !self.panelVisible;
    if (!self.panelVisible) return;

    if (!self.textView.text.length) [self refreshReport];

    CGPoint c = self.ball.center;
    CGRect area = self.window.bounds;
    CGFloat px = MIN(MAX(c.x - kPanelWidth / 2, kEdgeMargin), area.size.width - kPanelWidth - kEdgeMargin);
    CGFloat py = c.y + kBallSize / 2 + 10;
    if (py + kPanelHeight > area.size.height - kEdgeMargin) {
        py = c.y - kBallSize / 2 - 10 - kPanelHeight;
    }
    py = MIN(MAX(py, kEdgeMargin), area.size.height - kPanelHeight - kEdgeMargin);
    self.panel.frame = CGRectMake(px, py, kPanelWidth, kPanelHeight);
}

- (void)ballDragged:(UIPanGestureRecognizer *)gesture {
    CGPoint delta = [gesture translationInView:self.window];
    CGPoint c = self.ball.center;
    c.x += delta.x;
    c.y += delta.y;
    self.ball.center = c;
    [gesture setTranslation:CGPointZero inView:self.window];

    if (gesture.state == UIGestureRecognizerStateEnded) {
        CGRect area = self.window.bounds;
        CGFloat x = MIN(MAX(c.x, kEdgeMargin + kBallSize / 2), area.size.width - kEdgeMargin - kBallSize / 2);
        CGFloat y = MIN(MAX(c.y, kEdgeMargin + kBallSize / 2 + 46), area.size.height - kEdgeMargin - kBallSize / 2);
        [UIView animateWithDuration:0.2 animations:^{
            self.ball.center = CGPointMake(x, y);
        }];
    }
}

@end

static void QMPresentAttempt(int attempt) {
    if (attempt > 12) return;
    UIWindow *key = QMKeyWindow();
    if (!key) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            QMPresentAttempt(attempt + 1);
        });
        return;
    }
    [[QMOverlay shared] buildIfNeeded];
}

void QMOverlayPresent(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        QMPresentAttempt(1);
    });
}
