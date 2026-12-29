# 决策与约定

以下条目由回归测试或脚本锁定，文字只留指针。

## 界面

- 系统标题栏、红黄绿窗口按钮、工具栏与侧栏由 SwiftUI 和 AppKit 管理。真实窗口检查见 `Tests/NativeWindowRegression.swift`。
- 总览和服务器页共享余量、已用百分比和重置日期的呈现，回归检查见 `Tests/UICompositionRegression.swift` 和 `Tests/ForecastRegression.swift`。
- 客户端用量预警阈值由 `Tests/UsagePolicyRegression.swift` 覆盖。
- 客户端表格由系统分配列宽，点列标题切换排序。详情翻页沿用表格筛选和顺序，见 `Tests/ClientColumnRegression.swift`。

## 流程与工程（测试 / 脚本锁定）

- 尺寸用像素扫描量：`scripts/measure-screenshot.py`。
- 工程自包含、无外部依赖：`Tests/BuildConfigRegression.swift`。
- 连接凭据保存在仅当前用户可读写的设置文件中，偏好备份仅保留非敏感字段。需要恢复时再调用钥匙串辅助程序。见 `Tests/StateRegression.swift` 和 `Tests/SecurityRegression.swift`。
- 3X-UI 写操作夹具与请求体校验：`Tests/http_fixture.py`、`Tests/HTTPRegression.swift`。
- macOS 26 SDK 产物标记（`-platform_version … 27.0`）：`Tests/BuildConfigRegression.swift`。

## 发布兼容性

- 应用名、可执行文件、安装包和更新仓库使用 iServer。版本来自 `packaging/Info.plist`，打包脚本检查标签与应用版本是否相同。发布流程在打包前运行完整回归，手动运行时必须指定已有版本标签，发布前会再次核对该标签。
- 保留 `com.kun.bandwagon`、旧配置目录和凭据辅助程序的标识，确保能读取用户已有的设置和钥匙串副本。
- 更新程序只接受与标签匹配的 iServer 安装包，挂载前核对 GitHub 返回的 SHA-256，再检查应用标识、可执行文件名、版本和签名。见 `Tests/ReleaseUpdateRegression.swift`。
