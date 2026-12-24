# Via · Mac 发行与公证

本机开发包沿用 Apple Development。正式发行需要独立的 Developer ID Application 证书和私钥，公证还需要获授权的 Apple 开发者账号。签名证书会公开其中的开发者和团队信息。发布前请分别核对应用包内容与分发范围。P8 不启用系统 Passkeys。

## 本机开发

按[源码构建说明](P3.md)准备对应产品的 Chromium 和 `CHROMIUM_ROOT`。通过本地环境变量 `VIA_SIGN_IDENTITY` 指定原开发证书的指纹。保留身份和资料绑定，避免把真实账号的唯一凭据交给测试包。不要把证书、开发者信息、描述文件、日志、构建产物或环境变量值提交到仓库。

```sh
VIA_BUILD=local VIA_ENGINE=source scripts/dev.sh --stage
```

`--stage` 只在本机私有目录创建候选包。原有 `--bundle` 仍适用于已退出的开发版或 `VIA_BUILD=test` 的隔离测试版。它与更新工具共用安装锁，拒绝覆盖发行版。开发模式不声明 URL 协议，不请求浏览器 Passkeys 权限。Via 不使用上游自动更新源。

## 发行预检与签名

在单独的终端会话将 `VIA_SIGN_IDENTITY` 设为所选 Developer ID Application 证书的完整指纹。只读预检检查 Xcode 工具、有效身份、现有应用的团队及可选描述文件。缺少正式身份会停止。团队一致仍需验证[切换签名后的钥匙串访问](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)。更换通道前先用隔离资料演练恢复，避免直接覆盖现用开发包。

```sh
python3 -I scripts/via-release.py preflight
VIA_DISTRIBUTION=1 VIA_BUILD=local VIA_ENGINE=source scripts/dev.sh --stage
```

第二条命令需要已就绪的源码引擎和可用的 Apple 时间戳服务。构建使用 release 配置，剥离调试符号和构建机加载路径，从嵌套代码到主应用依次签名。签名后逐项检查 Developer ID 用途、团队、Hardened Runtime、时间戳、调试权限和允许的 Chromium 例外。参见 [Apple 代码签名证书](https://developer.apple.com/documentation/technotes/tn3161-inside-code-signing-certificates)和[公证要求](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。

### 可选的浏览器 Passkeys 权限

Apple 要求符合条件的组织账号持有人通过[申请表](https://developer.apple.com/contact/request/macos-browsers-passkeys/)请求[浏览器 Passkeys 权限](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.web-browser.public-key-credential)。只有发行模式设置 `ViaDistribution`，声明 HTTP 和 HTTPS。此步骤不会设置系统默认浏览器。

- 未设置 `VIA_PASSKEYS_PROFILE` 时，发行脚本不添加浏览器专属权限或 Chromium 钥匙串组。
- Apple 批准后，在预检前把 `VIA_PASSKEYS_PROFILE` 指向仓库外的 Developer ID 描述文件，使用无符号链接的绝对路径。脚本核对有效期、平台、签名证书、团队、精确的 Via App ID、浏览器授权和钥匙串组。当前只支持 App ID 前缀与团队标识相同的配置。匹配失败会停止。
- 仅在主应用中嵌入该文件，并为 Chromium 声明 App ID 下的 `webauthn`、`webauthn-uvk`、`unexportable-keys` 和 `secure-payment-confirmation` 四组。[描述文件内容检查](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)用于排查配置，实际授权由 macOS 判定。还需通过真实授权包和测试站点验证注册、登录与恢复。

## 公证与票据

将 `APP` 指向上一步输出的暂存 Via.app 绝对路径。将 `VIA_NOTARY_PROFILE` 设为已配置的钥匙串凭据名称。不要传明文密码、密钥或账号。以下命令仅复核已签名应用和本地参数，不验证账号凭据，不上传。

```sh
python3 -I scripts/via-release.py signed "$APP"
python3 -I scripts/via-release.py notarize "$APP" --dry-run
```

**下一条命令会向 Apple 上传应用。** 只有确认包内内容可以提交并取得明确授权后再运行。压缩范围仅限应用包，包含签名和可选的嵌入式描述文件。暂存目录旁的调试符号、个人浏览器资料均不应在包内。

```sh
python3 -I scripts/via-release.py notarize "$APP" --submit-to-apple
```

按 [Apple 自定义公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)，工具等待服务返回 Accepted 后把票据附到应用，使用 stapler 和 syspolicy_check 验证，再将带票据的应用重新打包为同一暂存目录下的 `Via-notarized.zip`。送审和发行压缩包均排除本机扩展属性、资源分支和 ACL。签名证书中的开发者信息依然可见。失败时不生成最终压缩包，不自动安装、发布或覆盖同名文件。重新检查解压后的发行包可使用以下命令，系统可能连接 Apple 服务。

```sh
python3 -I scripts/via-release.py verify "$APP"
```

从开发版首次切入发行版请使用[一次性切换流程](UPDATES.md#首次切换到-developer-id)。[隔离测试](../../scripts/via-release-tests.py)可运行 `python3 -I scripts/via-release-tests.py`。测试使用内存中的策略输入与模拟工具响应，不生成证书、签名或公证票据。
