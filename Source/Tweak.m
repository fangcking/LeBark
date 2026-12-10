#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "QMVHook.h"
#import "QMVPanel.h"

// 不依赖 Substrate：constructor 在 dylib 加载时执行。
// hook 必须在 package_info_plus 读版本号之前装好，所以放 constructor 最前。
__attribute__((constructor)) static void QMVersionSpoofEntry(void) {
    @autoreleasepool {
        QMVWriteDiag(@"===== constructor 执行：dylib 已加载 =====");
        BOOL hooked = [QMVHook install];
        QMVWriteDiag([NSString stringWithFormat:@"QMVHook install=%d", hooked]);

        // 这个 App 是 SceneDelegate / Flutter，constructor 阶段还没有可用的 keyWindow。
        // 之前只 delay 2s 挂一次，时机不对就永远没球。改为：
        //   1) 监听"启动完成/进入前台"通知，每次都尝试挂；
        //   2) 多个时间点兜底重试；
        // present 内部幂等 + 自检可见性，重复调用安全。
        void (^tryPresent)(void) = ^{
            [[QMVPanel shared] present];
        };

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        // observer 必须强引用持有，否则 addObserverForName 返回的 token 立即释放 → 收不到通知。
        static id launchObs __attribute__((unused)) = nil, activeObs __attribute__((unused)) = nil;
        static id sceneObs __attribute__((unused)) = nil;
        launchObs = [nc addObserverForName:UIApplicationDidFinishLaunchingNotification
                                    object:nil queue:[NSOperationQueue mainQueue]
                               usingBlock:^(NSNotification *note) { tryPresent(); }];
        activeObs = [nc addObserverForName:UIApplicationDidBecomeActiveNotification
                                    object:nil queue:[NSOperationQueue mainQueue]
                               usingBlock:^(NSNotification *note) { tryPresent(); }];
        if (@available(iOS 13.0, *)) {
            sceneObs = [nc addObserverForName:UISceneDidActivateNotification
                                       object:nil queue:[NSOperationQueue mainQueue]
                                  usingBlock:^(NSNotification *note) { tryPresent(); }];
        }

        // 启动早期 scene / keyWindow 都可能还没就绪，密集重试到 15 秒；present 内部幂等，
        // 成功后后续 block 直接返回，不会重复建窗。
        for (NSInteger i = 1; i <= 30; i++) {
            double delay = 0.5 * (double)i;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), tryPresent);
        }
    }
}
