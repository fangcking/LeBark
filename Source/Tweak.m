#import <Foundation/Foundation.h>
#import "QMOverlay.h"
#import "QMRules.h"
#import "QMShell.h"

// 不依赖 Substrate：constructor 在 dylib 加载时执行。
// v0.7：已改为自绘壳层方案，不再安装 cell 高度过滤 hook——
// 那个 hook 会把官方 cell 压成 0.01，导致收起壳层后官方页空白、
// tile view 尺寸异常、数据提取/点击转发全部失效。官方页保持原样即可。
__attribute__((constructor)) static void QMDeclutterEntry(void) {
    @autoreleasepool {
        [QMShell install];
        QMOverlayPresent();
    }
}
