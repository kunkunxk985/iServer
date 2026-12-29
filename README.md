# iServer

在 Mac 上查看 Bandwagon VPS 的流量余量、下次重置日期和服务器状态，管理 3X-UI 客户端。iServer 使用 SwiftUI、AppKit 和 Swift Charts，窗口、侧边栏、工具栏和表格都使用 macOS 原生控件。

**[下载 iServer 0.1.4](https://github.com/kunkunxk985/iServer/releases/download/v0.1.4/iServer-0.1.4-macOS.dmg)** · [版本说明与校验文件](https://github.com/kunkunxk985/iServer/releases/latest) · macOS 26 或更高版本 · Apple 芯片

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/overview-dark.png">
  <img src="Docs/Images/overview.png" alt="iServer 总览，使用示例数据展示剩余流量、近七天用量、客户端排行和服务器状态">
</picture>

## 日常使用

- **总览**显示本月还剩多少流量，按近七天用量估算重置时的余额。菜单栏也能查看进度。
- **服务器**展示流量趋势、内存和磁盘占用。无法连接 Bandwagon 时，可查看代理诊断提示。
- **客户端**支持按名称、邮箱、入站名称或协议搜索，也可按状态筛选，按用量、名称、上次在线或配额排序。宽窗口中单击一行可预览剩余额度和上下行流量。打开详情可以复制订阅链接、查看二维码、编辑限额和到期时间，或重置流量。

## 安装和更新

1. 下载 DMG，打开后将 **iServer** 拖入「应用程序」。安装包使用临时签名，未经 Apple 公证。
2. 启动 iServer，按引导连接 Bandwagon，或点按「稍后设置」。3X-UI 可在「设置 → 连接」中添加。
3. 在「设置 → 软件更新」中检查更新或调整自动更新。应用内安装更新要求应用位于 `/Applications/iServer.app`。

**从 Bandwagon 迁移**时，先退出旧应用，再手动安装 iServer。iServer 沿用已有设置和缓存。旧应用不会自动切换到 iServer，请勿同时运行两个版本。

如需核对安装包，请将 DMG 和同名的 `.sha256` 文件下载到同一目录，在该目录中执行以下命令。

```bash
shasum -a 256 -c iServer-0.1.4-macOS.dmg.sha256
```

## 连接 Bandwagon

- 选择「账号登录」，输入 Bandwagon 注册邮箱和密码。需要设备验证时，在弹窗输入邮件中的验证码，按回车或点按「验证」。如需重发验证码或完成额外检查，可点按「在官网验证」。
- 登录窗口会显示本次使用的域名 `bwh81.net`。官网确认登录后，iServer 会读取在用主机和对应的 API 密钥。若只有一台在用主机且密钥可用，iServer 会向 KiwiVM 确认主机信息并保存连接，首次设置后直接进入总览。若有多台在用主机，请选择要连接的那一台。
- 也可直接选择「API 密钥」，手动填写 KiwiVM 的 VEID 和 API Key。自定义 API 地址仅用于手动连接。

Bandwagon 账号密码和验证码仅用于当前登录，不写入设置。登录使用独立的临时网页会话，取消或完成时会清除。选定主机的 API 密钥按下方的本机数据规则保存。

## 快捷键

| 操作 | 快捷键 |
| --- | --- |
| 总览、服务器、全部客户端 | ⌘1、⌘2、⌘3 |
| 展开或收起侧边栏 | ⌃⌘S |
| 打开设置、保存设置 | ⌘,、⌘S |
| 查找客户端、快速跳转 | ⌘F、⌘K |
| 在搜索框中选中首条结果 | 回车 |
| 刷新 | ⌘R |
| 打开客户端详情 | 回车、⌘I 或双击 |
| 切换详情中的客户端 | ↑、↓ |
| 取消选择、取消编辑或关闭详情 | Esc |

## 本机数据

配置目录保留为 `~/Library/Application Support/Bandwagon/`，方便从旧应用迁移。

- `settings.json` 会以明文保存连接信息，包括 API Key 和面板密码。应用将目录权限设为 `0700`，文件权限设为 `0600`。请勿公开此文件。偏好备份仅保留刷新、更新、外观和连接提示，加载时会清除旧备份里的账号、密码和密钥。
- `cache.json` 保存上次成功获取的数据快照。
- `BandwagonCredentialBridge` 是可选的钥匙串同步辅助程序。现有签名版本要求 macOS 27 或更高版本，主应用仍可通过 `settings.json` 加载配置。

## 本地构建

使用支持 macOS 26 的 SDK 和 Swift 6.2 或更高版本。项目没有第三方 Swift 包依赖。完整 Xcode 使用 SwiftPM 和原生 SwiftUI 宏。仅有命令行工具且缺少宏时，测试和打包会在临时源码副本上使用兼容写法。

```bash
./scripts/test.sh
./scripts/package-release.sh
open .build/Release/iServer.app
```

打包命令在 `.build/Release/` 下生成应用、DMG 和校验文件，不会改动「应用程序」中的版本。`./scripts/test-window.sh` 可在已登录的 Mac 桌面上用示例数据检查真实窗口和快捷键。

版本号和构建号由 [Info.plist](packaging/Info.plist) 定义。发布前更新这两个字段，在 `Docs/ReleaseNotes/` 添加同版本号的 Markdown 文件。推送对应的 `vX.Y.Z` 标签后，GitHub Actions 会先运行回归测试，再核对版本并打包发布。手动运行 Release 工作流时也需要指定已有版本标签。

[项目结构](Docs/STRUCTURE.md) · [界面设计](Docs/DESIGN.md) · [工程约定](Docs/DECISIONS.md) · [连接排查](Docs/TROUBLESHOOTING.md)
