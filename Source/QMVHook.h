#import <Foundation/Foundation.h>

// 版本号欺骗开关与配置。默认关闭（未写入过配置时返回 NO / 空）。
// 配置存 NSUserDefaults，键名固定，便于后续从面板或外部写入。
FOUNDATION_EXPORT NSString *const kQMVEnabledKey;      // BOOL
FOUNDATION_EXPORT NSString *const kQMVVersionKey;      // NSString, 例 2.5.0
FOUNDATION_EXPORT NSString *const kQMVBuildKey;        // NSString, 例 250000

@interface QMVHook : NSObject
+ (BOOL)isEnabled;
+ (NSString *)configuredVersion;
+ (NSString *)configuredBuild;
+ (NSString *)effectiveVersion;   // hook 后对外可见的版本（用于面板显示）
+ (NSString *)effectiveBuild;
// 安装 hook（幂等）。返回是否成功安装到 NSBundle。
+ (BOOL)install;
@end
