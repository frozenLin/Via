# Via 登录与密码回归

[登录测试](../../scripts/via-login-tests.py)在本机随机端口运行临时站点，使用真正的 ViaTest 窗口、Chromium 表单填充、保存与更新提示、会话 Cookie 和两个独立 Profile。服务器检查实际提交的登录信息，并按会话返回账号或 HTTP 401。账号和测试数据临时生成，所有操作均限于测试站点。

## P10 导入与会话复用

[导入时选择 Via 登录环境](GOOGLE.md)把所选空间放入已有 Via Profile，或为每个来源 Profile 新建独立的登录环境。可沿用的登录来自目标 Profile 内仍有效的会话。只有来源浏览器已经登录时，用户仍需在 Via 中登录。头像、名称和邮箱都不能用来验证网站身份。

[映射检查](../../Sources/Cra/Services/Import/ViaImportSessions.swift)按来源资料目录区分同名 Profile，按 Via Profile 的内部标识关联目标。导入前检查目标是否存在、不同来源是否误选同一个已有目标，以及重复导入的 Arc 空间是否仍关联原来的目标。冲突时停止导入。仅对选择登录环境的导入执行此映射。

## 运行

在仓库根目录执行。须先用源码引擎构建并签名 ViaTest，见 [P3 构建说明](P3.md)。不需要启动个人版或提供自己的账号。

```sh
python3 -IBu scripts/via-login-tests.py
```

不带参数运行六组回归。可在命令末尾添加下表中的组名，只运行所选组。出现 FAIL 或非零退出码代表未通过。

| 组 | 验收内容 |
|---|---|
| `sessions` | 同一站点两个 Profile 分别登录，切换后维持各自会话。私密窗口初始未登录，表单为空，登录后不提示保存，关闭并重新打开私密窗口不沿用该会话。普通窗口重启仍能访问已登录内容，退出一个账号不影响另一个。再次重启后已退出，仍可用保存的密码重新登录。 |
| `change` | 服务端改密并撤销会话。提交自动填充的旧值，核对确为旧凭据并收到 401。输入新值并在 Chromium 原生更新提示中确认，重启后自动填入新值并登录成功。随后注销站点账号，核对原凭据被拒绝，打开当前站点的密码管理器。 |
| `multiple` | 在同一个 Profile 保存同站点的两个账号。重启后站点分别预选用户名，密码由 Chromium 自动填写。实际提交后，逐一核对服务端的账号与会话。另一个 Profile 表单保持为空。 |
| `choices` | 点击「No」后重启，页面不会自动填入密码，重新提交仍会询问。选择「Never on this site」后重启，同一 Profile 不再询问，另一个 Profile 仍可保存和填充。同一主机的不同回环端口不自动填入原密码。 |
| `split_save` | 分两页提交用户名和密码，保存并退出。重启后在同一站点的常规登录页核对自动填充、服务端身份以及另一 Profile 的隔离。 |
| `switch_profile` | 为当前空间切换默认 Profile，已打开页面保留原登录。新标签使用新 Profile，共享该 Profile 的另一个空间沿用其会话。切回原 Profile 后核对原账号与自动填充，并检查私密窗口不能切换。 |

## 导入与头像的独立回归

```sh
python3 -IBu scripts/via-import-session-tests.py
python3 -IBu scripts/via-profile-tests.py
```

[导入会话测试](../../scripts/via-import-session-tests.py)在两个 ViaTest Profile 中先分别登录回环站点的不同账号。通过合成的来源空间和映射，检查冲突拒绝、导入后目标账号、原账号独立性、重命名、重启与重复导入。服务器返回的身份是验收依据。测试不访问 Google，也不验证跨浏览器登录迁移或外部站点的会话有效期。

[头像测试](../../scripts/via-profile-tests.py)使用临时标识与模拟网页，检查头像隔离、重启恢复、解绑、布局和可见性判断。头像出现不能证明登录有效。网站身份应在网页中核对。

## 额外诊断

`python3 -IBu scripts/via-login-tests.py two_step` 单独检查分步登录。首个页面只收用户名，第二个页面带有隐藏的用户名字段且只显示密码输入框。服务器验证实际提交内容。这个诊断要求重启返回后 Chromium 立即自动填入密码。P6、P7 和 0.9.1 的隔离测试首次登录通过，返回时未观察到自动填充，严格诊断返回非零。0.9.1 的补充测试手动输入后通过了身份验证和注销检查。它不能证明主动选择保存凭据后一定会自动填充。Via 不会用脚本将已保存的密码写入页面。

## 保存目标

Via 的新密码保存提示按当前 Profile 和标签容器显示目标。名称去掉控制字符或截断后相同，提示会在名称前显示位置序号。Profile 序号按默认 Profile 和其他 Profile 的排列计算，容器序号只计该 Profile 的容器。确认时再次检查页面、空间、Profile、容器及可见的目标信息。存储路径为空字符串、目标已不存在或身份无法唯一确定时，提示不接受保存。Chromium 的既有密码更新提示仍使用原生界面。

## 范围

- [启动探针](../../scripts/via_login_probe.py)校验 ViaTest 路径、Bundle ID、引擎来源和系统签名。运行期间，合成输入、命令、应用日志和浏览器资料位于 macOS 临时私有目录。正常结束后清理。ViaTest 自己的钥匙串保护项跨运行保留，脚本不读取其内容。标准输出只提供断言名称、计数和必要的调试行号。
- 回环 HTTP 站点设置带有 Secure、HttpOnly 和 SameSite=Strict 的 Cookie。测试既验证带 Cookie 的受保护请求可成功，也检查页面脚本无法通过 document.cookie 读取该 Cookie。回环地址存在特殊处理，详情见 [MDN 的 Set-Cookie 说明](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Set-Cookie)。此测试没有验证公网 TLS、第三方 OAuth、企业 SSO、验证码或设备认证。
- 站点退出登录、注销账号和删除浏览器本地保存项是三个不同操作。站点注销后，Chromium 仍可能填入旧值，服务端应拒绝此次登录。脚本只验证密码管理器按站点打开，停在可能要求系统身份验证的详情入口之前。未自动删除本地密码、读取密码详情或确认系统提示。[Chrome 密码管理帮助](https://support.google.com/chrome/answer/95606?hl=en&co=GENIE.Platform%3DDesktop)说明了保存项的管理方式。
- 多账号用例使用站点预选用户名，未操作系统选择器。关掉私密窗口只验证下个私密窗口没有登录态，不能据此推断服务器主动撤销了自己的会话。
