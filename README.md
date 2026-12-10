# QMDeclutter

QQ音乐界面净化插件（巨魔 / TrollStore 环境），Theos rootless 编译，不依赖 Substrate。

## 当前阶段：v1.2 自绘「我的」页（锚定直连 + 修复锚定失效）

- 在官方「我的」页上盖一层自绘简洁版视图，数据（昵称 / 会员 / 头像 / 封面）从官方视图树提取。
- 自绘外观不变；稳定性集中在操作层：
  - 加载时一次性把 8 个入口锚定到官方 view 对象，点击直接对锚点发合成真实触摸，走官方响应链。
  - 设置齿轮用可访问性标签 + 类名排除装扮图标，不再用坐标猜测，根治误跳装扮中心。
  - hook 前判断目标类是否自己实现方法，避免污染 UIViewController 父类；目标类不存在静默跳过。
  - 诊断报告输出每个入口的锚点命中情况，便于精确校准。
- 悬浮球与面板：诊断报告、板块开关、重新检测 / 重绘、收起 / 恢复壳层。

## 安装

- **TrollFools**：注入 `QMDeclutter.dylib` 到 QQ音乐。
- 注入工具只支持 dylib 格式，**本工程只生成 dylib，不再生成 deb**。

## 构建

推送到 `qmdeclutter-build` 分支触发 GitHub Actions，产物发布到 Release `qmdeclutter-latest`：

- `QMDeclutter.dylib`

## 边界

只做界面与广告，不碰版权内容、不逆向接口签名、不解密音频容器。
