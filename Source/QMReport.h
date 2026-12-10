#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// 生成诊断文本（tab 结构 / 首页类名 / 广告模块 / 可用 scheme）
FOUNDATION_EXPORT NSString *QMReportBuildText(void);

// 把诊断文本写到 App 沙盒 Documents/QMDeclutterReport.txt，返回路径
FOUNDATION_EXPORT NSString *QMReportSaveText(NSString *text);

// 当前 key window（iOS 13+ 多场景安全）
FOUNDATION_EXPORT UIWindow *QMKeyWindow(void);

// 当前 App 的版本描述，如 "12.3.0 (1240)"
FOUNDATION_EXPORT NSString *QMAppVersionString(void);
