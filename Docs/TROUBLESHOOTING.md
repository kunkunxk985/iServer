# 连接排查

## 搬瓦工登录

- 若收到设备验证邮件，请在 iServer 的「验证邮箱」弹窗中输入本次登录的验证码。需要重发时，点按「在官网验证」，使用官网提供的选项。
- 如果验证页还有人机验证、确认选项或其它步骤，请在同一个官网页面内完成。按 Esc 会取消当前登录。再次登录时请使用新一轮验证对应的验证码。
- 若官网已显示主机但无法读取列表，先确认能在官网的「Manage Services」看到相应主机，再选择「API 密钥」手动填写 VEID 和密钥。不要把验证码、密钥或包含密钥的导出文件发给别人。

## 网络和代理

自动判断见 `Sources/iServer/Services/ProxyDiagnosis.swift`（`Tests/ProxyDiagnosisRegression.swift` 锁定行为）。
