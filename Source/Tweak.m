#import <Foundation/Foundation.h>
#import "QMOverlay.h"
#import "QMRules.h"

// 不依赖 Substrate：constructor 在 dylib 加载时执行。
// 安装 hook（cell 采集 + 白名单过滤 + 固定区域隐藏），并挂悬浮面板。
__attribute__((constructor)) static void QMDeclutterEntry(void) {
    @autoreleasepool {
        QMApplyInstallHooks();
        QMOverlayPresent();
    }
}
