# QMDeclutter

QQ音乐界面净化插件（巨魔 / TrollStore 环境），Theos rootless 编译，不依赖 Substrate。

## 当前阶段：v0.1 只读探测

这一版**不修改任何行为**，只挂一个悬浮球，点开显示：

- App 版本、Bundle、系统、机型
- Tab 结构（每个 tab 的标题、容器类名、内容类名）
- 首页导航栈
- 底部播放条相关视图类名
- 已加载的广告相关 framework / 模块
- 广告相关类名（最多 60 条）
- Info.plist 里开放的 qq / music 相关 scheme 查询

面板有「复制全部」按钮，结果同时写到 App 沙盒 `Documents/QMDeclutterReport.txt`。

拿到这份报告后，才能确定 v0.2 的壳层怎么做：按 tab 标题替换首页（不依赖类名），入口跳转优先走官方 scheme。

## 安装

- **TrollFools**：注入 `QMDeclutter.dylib` 到 QQ音乐（推荐）
- **TrollStore**：直接装 `QMDeclutter.deb`

## 设计路线

1. v0.1 探测（当前）
2. v0.2 壳层：替换首页 tab 内容为自建极简首页，入口走 scheme；tab 精简
3. v0.3 广告：初始化 / 加载 / 上报 / 跳转 四层禁用
4. v0.4 面板：分组开关、命中统计、一键总闸

## 边界

只做界面与广告，不碰版权内容、不逆向接口签名、不解密音频容器。
