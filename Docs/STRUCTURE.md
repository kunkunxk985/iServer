# 项目结构

主程序入口位于 `Sources/iServer/IServerApp.swift`。`Models` 描述流量、客户端和连接状态，`Services` 负责请求、配置与更新，`Views` 组织原生窗口、工具栏、侧边栏和各页面。

`Tests/` 包含离线夹具和窗口交互测试。`scripts/package-release.sh` 使用 `packaging/Info.plist` 生成应用、磁盘映像和校验文件。

## 凭据辅助程序

真正安装的是 `ReleaseAssets/BandwagonCredentialBridge-v1` 这份冻结件（`Tests/SecurityRegression.swift` 锁定摘要三处一致）；要出新版本用 `scripts/build-credential-bridge.sh`，它绝不触碰已安装的辅助程序。

## 3X-UI 写操作

接口见 `Sources/iServer/Services/XUIClient.swift`，请求体由 `Tests/HTTPRegression.swift` 逐字节校验。

## 视觉语言

颜色常量统一放在 `Views/DesignSystem/Theme.swift`。脚本 `scripts/lint-no-hardcoded-colors.sh` 检查视图里的 `Color(`、十六进制色值和 `.white`，二维码底色和徽标前景色也使用主题常量。
