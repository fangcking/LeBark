#import <Foundation/Foundation.h>

FOUNDATION_EXPORT void QMVWriteDiag(NSString *msg);

@interface QMVPanel : NSObject
+ (instancetype)shared;
- (void)present;
@end
