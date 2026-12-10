#import "QMOverlay.h"
#import "QMReport.h"
#import "QMRules.h"
#import "QMShell.h"
#import <UIKit/UIKit.h>

static const CGFloat kBallSize = 44;
static const CGFloat kPanelWidth = 340;
static const CGFloat kPanelHeight = 500;
static const CGFloat kEdgeMargin = 8;

#pragma mark - 穿透视图

@interface QMPassthroughView : UIView
@end
@implementation QMPassthroughView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

#pragma mark - 置顶窗口：不抢 keyWindow

@interface QMOverlayWindow : UIWindow
@end
@implementation QMOverlayWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
- (BOOL)canBecomeKeyWindow { return NO; }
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

#pragma mark - 板块管理表格

@interface QMBoardCell : UITableViewCell
@property (nonatomic, strong) UISwitch *sw;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@end
@implementation QMBoardCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    self = [super initWithStyle:style reuseIdentifier:rid];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(10, 6, 220, 18)];
        _nameLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
        _nameLabel.textColor = [UIColor whiteColor];
        [self.contentView addSubview:_nameLabel];
        _detailLabel = [[UILabel alloc] initWithFrame:CGRectMake(10, 24, 220, 14)];
        _detailLabel.font = [UIFont systemFontOfSize:10];
        _detailLabel.textColor = [UIColor colorWithWhite:0.6 alpha:1];
        [self.contentView addSubview:_detailLabel];
        _sw = [[UISwitch alloc] initWithFrame:CGRectMake(0, 0, 46, 28)];
        _sw.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        _sw.frame = CGRectMake(kPanelWidth - 20 - 20 - 46, 9, 46, 28);
        [self.contentView addSubview:_sw];
    }
    return self;
}
@end

@interface QMBoardList : UIView <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, weak) id switchTarget;
@end
@implementation QMBoardList
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _tableView = [[UITableView alloc] initWithFrame:self.bounds style:UITableViewStylePlain];
        _tableView.backgroundColor = [UIColor clearColor];
        _tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.08];
        _tableView.dataSource = self;
        _tableView.delegate = self;
        _tableView.rowHeight = 46;
        [_tableView registerClass:[QMBoardCell class] forCellReuseIdentifier:@"board"];
        [self addSubview:_tableView];
    }
    return self;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return [QMRules shared].discoveredCells.count;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    QMBoardCell *cell = [tv dequeueReusableCellWithIdentifier:@"board" forIndexPath:ip];
    QMDiscoveredCell *item = [QMRules shared].discoveredCells[ip.row];
    NSString *shown = item.feature.length ? item.feature : item.className;
    cell.nameLabel.text = [shown stringByReplacingOccurrencesOfString:@"QM" withString:@""];
    cell.detailLabel.text = item.sampleText.length
        ? [NSString stringWithFormat:@"%@ · ×%lu", item.sampleText, (unsigned long)item.count]
        : [NSString stringWithFormat:@"×%lu", (unsigned long)item.count];
    cell.sw.tag = ip.row;
    cell.sw.on = [[QMRules shared] cellAllowed:item.key];
    [cell.sw removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
    [cell.sw addTarget:self.switchTarget action:@selector(boardSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    return cell;
}
@end

#pragma mark - Overlay

@interface QMOverlay : NSObject <UITableViewDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UIView *ball;
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) QMBoardList *boardList;
@property (nonatomic, strong) UIButton *clipButton;
@property (nonatomic, strong) UISegmentedControl *tabSwitch;
@property (nonatomic, assign) BOOL showingBoard;
@end

@implementation QMOverlay

- (void)makeButtonWithTitle:(NSString *)title action:(SEL)action frame:(CGRect)frame into:(UIView *)parent tag:(NSInteger)tag {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = frame;
    b.tag = tag;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
    b.layer.cornerRadius = 8;
    b.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [parent addSubview:b];
    if (tag == 101) self.clipButton = b;
}

- (void)buildIfNeeded {
    if (self.window) return;
    UIWindow *key = QMKeyWindow();
    if (!key) return;
    CGRect screen = key.bounds;

    // 必须用 QMOverlayWindow（重写了 hitTest 让空白处穿透）。
    // 用普通 UIWindow 会在空白处返回 window 自己，吞掉整屏触摸。
    QMOverlayWindow *win = [[QMOverlayWindow alloc] initWithFrame:screen];
    win.windowLevel = UIWindowLevelAlert + 10;
    win.backgroundColor = [UIColor clearColor];
    QMOverlayRootViewController *rc = [QMOverlayRootViewController new];
    win.rootViewController = rc;

    QMPassthroughView *root = (QMPassthroughView *)rc.view;

    // 悬浮球
    UIView *ball = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kBallSize, kBallSize)];
    ball.backgroundColor = [UIColor colorWithRed:0.2 green:0.35 blue:0.6 alpha:0.24];
    ball.layer.cornerRadius = kBallSize / 2;
    ball.layer.borderWidth = 1;
    ball.layer.borderColor = [UIColor colorWithRed:0.3 green:0.5 blue:0.9 alpha:0.5].CGColor;
    ball.center = CGPointMake(screen.size.width - kEdgeMargin - kBallSize / 2, screen.size.height * 0.28);
    UIImageView *icon = [[UIImageView alloc] initWithFrame:CGRectInset(ball.bounds, 12, 12)];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold];
    UIImage *img = [UIImage systemImageNamed:@"sparkles" withConfiguration:cfg] ?: [UIImage systemImageNamed:@"wand.curve.diag" withConfiguration:cfg];
    if (!img) img = [UIImage systemImageNamed:@"info.circle.fill" withConfiguration:cfg];
    icon.image = img;
    icon.tintColor = [UIColor colorWithRed:0.4 green:0.65 blue:1 alpha:0.95];
    [ball addSubview:icon];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(ballTapped)];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(ballDragged:)];
    [ball addGestureRecognizer:tap];
    [ball addGestureRecognizer:pan];
    [root addSubview:ball];
    self.ball = ball;

    // 面板
    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kPanelWidth, kPanelHeight)];
    panel.backgroundColor = [UIColor colorWithRed:0.09 green:0.10 blue:0.13 alpha:0.97];
    panel.layer.cornerRadius = 14;
    panel.hidden = YES;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(14, 10, kPanelWidth - 28, 20)];
    title.text = @"QQ音乐界面净化 · v1.4 类名锚定诊断";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [panel addSubview:title];

    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"板块", @"诊断"]];
    seg.frame = CGRectMake(10, 34, kPanelWidth - 20, 26);
    seg.selectedSegmentIndex = 0;
    seg.tintColor = [UIColor colorWithRed:0.3 green:0.5 blue:0.9 alpha:1];
    [seg addTarget:self action:@selector(tabChanged:) forControlEvents:UIControlEventValueChanged];
    [panel addSubview:seg];
    self.tabSwitch = seg;

    // 诊断文本
    UITextView *tv = [[UITextView alloc] initWithFrame:CGRectMake(10, 66, kPanelWidth - 20, 330)];
    tv.backgroundColor = [UIColor colorWithRed:0.05 green:0.06 blue:0.08 alpha:1];
    tv.textColor = [UIColor colorWithWhite:0.88 alpha:1];
    tv.font = [UIFont fontWithName:@"Menlo" size:9] ?: [UIFont systemFontOfSize:9];
    tv.editable = NO;
    tv.selectable = YES;
    tv.layer.cornerRadius = 8;
    tv.hidden = YES;
    [panel addSubview:tv];
    self.textView = tv;

    // 板块列表
    QMBoardList *bl = [[QMBoardList alloc] initWithFrame:CGRectMake(10, 66, kPanelWidth - 20, 330)];
    bl.layer.cornerRadius = 8;
    bl.switchTarget = self;
    bl.hidden = NO;
    [panel addSubview:bl];
    self.boardList = bl;

    // 按钮区
    [self makeButtonWithTitle:@"全部显示" action:@selector(selectAllTapped) frame:CGRectMake(10, 404, 104, 32) into:panel tag:0];
    [self makeButtonWithTitle:@"全部隐藏" action:@selector(hideAllTapped) frame:CGRectMake(120, 404, 96, 32) into:panel tag:0];
    [self makeButtonWithTitle:@"重新检测" action:@selector(refreshTapped) frame:CGRectMake(222, 404, 108, 32) into:panel tag:0];

    [self makeButtonWithTitle:@"复制报告" action:@selector(copyTapped) frame:CGRectMake(10, 442, 104, 32) into:panel tag:101];
    [self makeButtonWithTitle:@"总开关 开" action:@selector(masterTapped) frame:CGRectMake(120, 442, 96, 32) into:panel tag:102];
    [self makeButtonWithTitle:@"过滤 开" action:@selector(wlTapped) frame:CGRectMake(222, 442, 108, 32) into:panel tag:103];

    UILabel *foot = [[UILabel alloc] initWithFrame:CGRectMake(12, 480, kPanelWidth - 24, 16)];
    foot.text = @"绿色=显示，灰色=隐藏；新板块默认显示";
    foot.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    foot.font = [UIFont systemFontOfSize:10];
    [panel addSubview:foot];

    [root addSubview:panel];
    self.panel = panel;
    win.hidden = NO;
    self.window = win;
    [self refreshMasterButtons];
}

#pragma mark - 交互

- (void)refreshMasterButtons {
    UIButton *m = [self.panel viewWithTag:102];
    [m setTitle:[QMRules shared].enabled ? @"总开关 开" : @"总开关 关" forState:UIControlStateNormal];
    UIButton *w = [self.panel viewWithTag:103];
    [w setTitle:[QMRules shared].whitelistMode ? @"过滤 开" : @"过滤 关" forState:UIControlStateNormal];
}

- (void)tabChanged:(UISegmentedControl *)seg {
    self.showingBoard = (seg.selectedSegmentIndex == 0);
    self.boardList.hidden = !self.showingBoard;
    self.textView.hidden = self.showingBoard;
    if (!self.showingBoard && !self.textView.text.length) [self refreshReport];
    [self.boardList.tableView reloadData];
}

- (void)boardSwitchChanged:(UISwitch *)sw {
    NSArray *items = [QMRules shared].discoveredCells;
    if (sw.tag >= (NSInteger)items.count) return;
    QMDiscoveredCell *item = items[sw.tag];
    [[QMRules shared] setCellClass:item.key allowed:sw.on];
    // 刷新立即生效：待用户切页/滚动时 hook 会重新计算高度
}

- (void)selectAllTapped {
    [[QMRules shared] selectAllDiscovered];
    [self.boardList.tableView reloadData];
}

- (void)hideAllTapped {
    [[QMRules shared] hideAllDiscovered];
    [self.boardList.tableView reloadData];
}

- (void)masterTapped {
    QMRules *r = [QMRules shared];
    [r setEnabled:!r.enabled];
    if (!r.enabled) QMRestoreAll();
    [self refreshMasterButtons];
}

- (void)wlTapped {
    QMRules *r = [QMRules shared];
    [r setWhitelistMode:!r.whitelistMode];
    [self refreshMasterButtons];
}

- (void)refreshReport {
    NSString *text = QMReportBuildText();
    NSString *path = QMReportSaveText(text);
    if (path.length) text = [text stringByAppendingFormat:@"\n已保存到：\n%@\n", path];
    self.textView.text = text;
    [self.textView setContentOffset:CGPointZero animated:NO];
}

- (void)copyTapped {
    UIPasteboard *pb = [UIPasteboard generalPasteboard];
    pb.string = self.textView.text ?: @"";
    [self.clipButton setTitle:@"已复制 ✓" forState:UIControlStateNormal];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self.clipButton setTitle:@"复制报告" forState:UIControlStateNormal];
    });
}

- (void)refreshTapped {
    [self refreshReport];
    [self.boardList.tableView reloadData];
    [QMShell refresh];
}

- (void)ballTapped {
    if (!self.panel.superview) {
        [self buildIfNeeded];
        if (!self.window) return;
    }
    self.panel.hidden = !self.panel.hidden;
    if (self.panel.hidden) return;
    [self.boardList.tableView reloadData];
    [self refreshMasterButtons];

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
        [UIView animateWithDuration:0.2 animations:^{ self.ball.center = CGPointMake(x, y); }];
    }
}

@end

static QMOverlay *QMOverlayInstance(void) {
    static QMOverlay *o;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ o = [QMOverlay new]; });
    return o;
}

static void QMPresentAttempt(int attempt) {
    if (attempt > 12) return;
    if (!QMKeyWindow()) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ QMPresentAttempt(attempt + 1); });
        return;
    }
    [QMOverlayInstance() buildIfNeeded];
}

void QMOverlayPresent(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ QMPresentAttempt(1); });
}
