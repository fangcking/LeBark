#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 固定区域（顶部 tab、图标）的动作 —— 这类元素稳定，用黑名单直接隐藏
typedef NS_ENUM(NSInteger, QMAction) {
    QMActionHide = 0,
    QMActionHideSuperview,
};

@interface QMRule : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *group;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, copy) NSArray<NSString *> *classNames;
@property (nonatomic, copy) NSArray<NSString *> *texts;
@property (nonatomic, assign) QMAction action;
+ (instancetype)ruleWithDict:(NSDictionary *)dict;
- (NSDictionary *)dictValue;
- (BOOL)matchesView:(UIView *)view;
@end

// 采集到的一个板块（cell 类型）
@interface QMDiscoveredCell : NSObject
@property (nonatomic, copy) NSString *className;   // cell 类名
@property (nonatomic, copy) NSString *feature;     // 内部特征类名（区分同类的不同板块）
@property (nonatomic, copy) NSString *key;         // 白名单键（feature 优先，否则 className）
@property (nonatomic, copy) NSString *sampleText;  // 示例文字，便于识别
@property (nonatomic, assign) NSUInteger count;
@end

@interface QMRules : NSObject
+ (instancetype)shared;

@property (nonatomic, assign, readonly) BOOL enabled;
@property (nonatomic, assign, readonly) BOOL whitelistMode;

// —— 固定区域黑名单 ——
- (NSArray<QMRule *> *)allRules;
- (void)setRule:(QMRule *)rule enabled:(BOOL)enabled;
- (void)restoreDefaults;
- (void)setEnabled:(BOOL)enabled;

// —— 信息流板块过滤 ——
// v0.3 起改为「显式排除」：默认全部显示，只有用户在面板里关掉的板块才压缩高度。
// 这样切到尚未采集过的新页面时不会整页空白；新板块先显示，用户再决定是否关掉。
- (void)setWhitelistMode:(BOOL)on;                       // 信息流过滤总开关（兼容旧字段名）
- (BOOL)cellAllowed:(NSString *)key;                     // 是否被允许显示（未被用户排除）
- (NSUInteger)excludedCount;                              // 用户拉黑的板块数；为 0 时 hook 完全不介入
- (void)setCellClass:(NSString *)key allowed:(BOOL)allowed;
- (NSArray<QMDiscoveredCell *> *)discoveredCells;
- (void)recordCellClass:(NSString *)cls feature:(NSString *)feature text:(NSString *)text;  // hook 里采集，去重
- (void)selectAllDiscovered;                             // 全部显示（清空排除列表）
- (void)clearWhitelist;                                  // 全部显示（兼容旧调用）
- (void)hideAllDiscovered;                               // 全部隐藏（把已采集板块加入排除列表）

- (NSUInteger)hitCount;
- (void)resetHitCount;
@end

// 应用 / 还原（幂等）
void QMApplyRules(void);
void QMRestoreAll(void);
void QMApplyInstallHooks(void);

NS_ASSUME_NONNULL_END
