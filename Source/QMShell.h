#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 「我的」页自绘壳层（QQ音乐简洁版风格）
// 安装后在 QMRootTabBarController 的「我的」tab 上盖一层自绘视图；
// 数据从官方视图树提取，点击卡片转发到官方入口，不碰账号/播放/版权。
@interface QMShell : NSObject
+ (void)install;
+ (BOOL)isInstalled;
+ (UIViewController *)hostViewController;
+ (void)refresh;   // 重新提取「我的」页数据并重绘（切到我的页后调用）
+ (void)toggleShell;  // 收起/恢复自绘壳层（设置齿轮用，露出官方页面）
// 供诊断报告调用：列出从我的页提取到的数据
+ (NSString *)debugDescriptionOfMyPage;
@end

NS_ASSUME_NONNULL_END
