# Via 通行密钥

> P7 暂停系统通行密钥功能，隐藏了 Via 的授权入口。以下保留此前构建的验收说明和将来启用的条件。

在设置的“隐私”页查看 Passkeys。Via 菜单中的“本地存储与安全”也会显示状态。查看状态不列出通行密钥，不发起系统授权。

| 项目 | 检查范围 |
| --- | --- |
| 系统通行密钥 | 检查当前签名中的浏览器授权。具备授权后再看 macOS 的提供方配置和用户许可。仅在点击“允许 Via 使用通行密钥…”后向系统请求。已拒绝时可通过系统设置重新授权。 |
| Touch ID 本机通行密钥 | 检查当前应用是否声明 Chromium 使用的专属钥匙串组。还需要设备支持并完成本人验证。 |

两项能力分别检查。开发包没有对应授权时，安装普通开发证书或修改系统开关无法补齐它们。不要用其他浏览器的身份、授权描述文件或密钥组。重新安装、换机和恢复浏览器备份前，请先确认网站还有可用的备用登录方式。

## 发行条件

Apple 要求组织开发者账号持有人为浏览器申请[受管通行密钥授权](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.web-browser.public-key-credential)。发行目标需要在 Info.plist 声明 HTTP、HTTPS 并按网页预期打开链接。确认授权已对 Via 的 App ID 生效，再更新签名描述文件。仅声明网页协议不会更改用户的默认浏览器。

系统提供方的访问状态由 [AuthenticationServices](https://developer.apple.com/documentation/authenticationservices/asauthorizationwebbrowserpublickeycredentialmanager) 提供。Chromium 本机存储的密钥组由[引擎补丁](../../engine/chromium/patches/webauthn-keychain-access-group.patch)按当前应用标识加 `.webauthn` 计算。系统许可和本地组均不代表网站必然提供通行密钥登录。

## 隔离验收

使用独立的 ViaTest 源码构建，在仓库外的临时 Python 环境安装 [py_webauthn](https://github.com/duo-labs/py_webauthn) 2.8.0。在仓库根目录用该环境运行以下命令。

```sh
swift test --package-path Packages/CraCore --filter PasskeyAccessTests
python3 -IB scripts/via-passkey-tests.py
```

脚本仅对本机 localhost 上的临时站点启用 [Chromium 虚拟认证器](https://developer.chrome.com/docs/devtools/webauthn)。检查可发现凭据注册、取消时无凭据提交和再次登录。服务端验证来源、挑战、签名、用户验证结果及账号绑定。关掉测试进程后，临时资料目录随之清理。

本测试不申请系统通行密钥权限。实际的 iCloud 钥匙串、Touch ID、外部安全密钥及手机跨设备验证仍需在相应设备上由本人验收。
