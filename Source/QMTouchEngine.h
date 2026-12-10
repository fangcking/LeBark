// 合成真实 UITouch / UIEvent，让点击走 UIKit 官方响应链。
// 移植自连点器项目已验证的实现，改前缀避免与连点器符号冲突。
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

void QMTEInstallHooks(void);
UITouch * _Nullable QMTECreateTouch(UIWindow *window, UIView * _Nullable view, CGPoint windowPoint);
void QMTETouchSetWindowAndView(UITouch *touch, UIWindow *window, UIView * _Nullable view);
void QMTETouchSetPhase(UITouch *touch, UITouchPhase phase);
void QMTETouchSetLocation(UITouch *touch, CGPoint windowPoint);
void QMTETouchSetTapFlag(UITouch *touch, BOOL isTap);
UIEvent * _Nullable QMTECreateEvent(UITouch *touch);

NS_ASSUME_NONNULL_END
