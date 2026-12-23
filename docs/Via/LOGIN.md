# Via 登录与密码回归

[登录测试](../../scripts/via-login-tests.py)在本机随机端口运行临时站点，使用真正的 ViaTest 窗口、Chromium 表单填充、保存与更新提示、会话 Cookie 和两个独立 Profile。服务器检查实际提交的登录信息，并按会话返回账号或 HTTP 401。账号和测试数据临时生成，所有操作均限于测试站点。

## 运行

在仓库根目录执行。须先用源码引擎构建并签名 ViaTest，见 [P3 构建说明](P3.md)。不需要启动个人版或提供自己的账号。

```sh
python3 -IBu scripts/via-login-tests.py
```

不带参数运行全部三组。可在命令末尾添加下表中的组名，只运行所选组。出现 FAIL 或非零退出码代表未通过。

| 组 | 验收内容 |
|---|---|
| `sessions` | 同一站点两个 Profile 分别登录，切换后维持各自会话。私密窗口初始未登录，表单为空，登录后不提示保存，关闭并重新打开私密窗口不沿用该会话。普通窗口重启仍能访问已登录内容，退出一个账号不影响另一个。再次重启后已退出，仍可用保存的密码重新登录。 |
| `change` | 服务端改密并撤销会话。提交自动填充的旧值，核对确为旧凭据并收到 401。输入新值并在 Chromium 原生更新提示中确认，重启后自动填入新值并登录成功。随后注销站点账号，核对原凭据被拒绝，打开当前站点的密码管理器。 |
| `multiple` | 在同一个 Profile 保存同站点的两个账号。重启后站点分别预选用户名，密码由 Chromium 自动填写。实际提交后，逐一核对服务端的账号与会话。另一个 Profile 表单保持为空。 |

## 范围

- [启动探针](../../scripts/via_login_probe.py)校验 ViaTest 路径、Bundle ID、引擎来源和系统签名。运行期间，合成输入、命令、应用日志和浏览器资料位于 macOS 临时私有目录。正常结束后清理。ViaTest 自己的钥匙串保护项跨运行保留，脚本不读取其内容。标准输出只提供断言名称、计数和必要的调试行号。
- 回环 HTTP 站点设置带有 Secure、HttpOnly 和 SameSite=Strict 的 Cookie。测试既验证带 Cookie 的受保护请求可成功，也检查页面脚本无法通过 document.cookie 读取该 Cookie。回环地址存在特殊处理，详情见 [MDN 的 Set-Cookie 说明](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Set-Cookie)。此测试没有验证公网 TLS、第三方 OAuth、企业 SSO、验证码或设备认证。
- 站点退出登录、注销账号和删除浏览器本地保存项是三个不同操作。站点注销后，Chromium 仍可能填入旧值，服务端应拒绝此次登录。脚本只验证密码管理器按站点打开，停在可能要求系统身份验证的详情入口之前。未自动删除本地密码、读取密码详情或确认系统提示。[Chrome 密码管理帮助](https://support.google.com/chrome/answer/95606?hl=en&co=GENIE.Platform%3DDesktop)说明了保存项的管理方式。
- 多账号用例使用站点预选用户名，未操作系统选择器。关掉私密窗口只验证下个私密窗口没有登录态，不能据此推断服务器主动撤销了自己的会话。
