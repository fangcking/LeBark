# QMDeclutter

QQ音乐界面净化插件（巨魔 / TrollStore 环境），Theos rootless 编译，不依赖 Substrate。

## 当前阶段：v0.8 自绘「我的」页

- 在官方「我的」页上盖一层自绘简洁版视图，数据（昵称 / 会员 / 头像 / 封面）从官方视图树提取。
- 喜欢 / 最近 / 已购 / 会员中心 / 新建歌单等卡片点击转发回官方入口。
- 设置齿轮打开官方右上角三条杠菜单，不收起自绘层。
- 悬浮球与面板：诊断报告、板块开关、重新检测 / 重绘、收起 / 恢复壳层。

## 安装

- **TrollFools**：注入 `QMDeclutter.dylib` 到 QQ音乐。
- 注入工具只支持 dylib 格式，**本工程只生成 dylib，不再生成 deb**。

## 构建

推送到 `qmdeclutter-build` 分支触发 GitHub Actions，产物发布到 Release `qmdeclutter-latest`：

- `QMDeclutter.dylib`

## 边界

只做界面与广告，不碰版权内容、不逆向接口签名、不解密音频容器。
