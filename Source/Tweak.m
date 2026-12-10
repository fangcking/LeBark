#import <Foundation/Foundation.h>
#import "QMOverlay.h"

// 不依赖 Substrate：constructor 在 dylib 加载时执行。
// 探测阶段什么都不 hook，只挂一个只读的诊断悬浮球。
__attribute__((constructor)) static void QMDeclutterEntry(void) {
    @autoreleasepool {
        QMOverlayPresent();
    }
}
