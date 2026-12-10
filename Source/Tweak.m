#import <Foundation/Foundation.h>
#import "QMVHook.h"
#import "QMVPanel.h"

// 不依赖 Substrate：constructor 在 dylib 加载时执行。
// hook 必须在 package_info_plus 读版本号之前装好，所以放 constructor 最前。
__attribute__((constructor)) static void QMVersionSpoofEntry(void) {
    @autoreleasepool {
        [QMVHook install];

        // 等 App 首屏就绪再挂悬浮球，避免过早取不到 keyWindow。
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [[QMVPanel shared] present];
        });
    }
}
