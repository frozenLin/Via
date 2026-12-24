# Via 安全更新

本机验包与手动安装的目标固定为仓库的 `build/Via.app`，信任起点是已知可信的本机源码版 Via 和当前仓库里的更新工具。[每日检查和自动安装](SECURITY-UPDATE-CHECKS.md)需要单独注册。先在仓库根目录执行只读核验。

```sh
python3 -I scripts/via-update.py inspect
python3 -I scripts/via-update.py check "$NEW_APP"
```

`NEW_APP` 指向独立的 `Via.app`。可使用 [源码构建](P3.md)中 `--stage` 输出的完整路径。请保留候选原件，勿将个人目录、签名指纹或绝对路径写入仓库。两条命令可以在 Via 运行时执行。

## 安装前的判断

- 要求已安装和候选应用都具备有效的 Apple 签名、Hardened Runtime、个人版标识和源码引擎记录。核对 Chromium 版本、编译标记及钥匙串服务。引擎记录中的框架摘要生成于签名前。打包后的完整性由应用签名验证。
- 比较开发团队、签名证书、[指定要求](https://developer.apple.com/library/archive/technotes/tn2206/_index.html)、可执行文件清单和各架构权限。拒绝测试版、兼容引擎、同构建号重装、版本倒退以及同一 Chromium 版本更换源码修订。
- 开发签名只接受本机开发链。发行版另经 [发行验证器](../../scripts/via-release.py) 检查 Developer ID、公证票据及平台策略。macOS 的发行验证可能联网。普通更新不允许切换通道、轮换证书或新增 Passkeys 等权限，这些变化要先单独验证授权和资料迁移。
- 拒绝外部链接、特殊文件、共享硬链接、权限过宽和带根隔离标志的包。安装只交换 `Contents`，无法继承外来包根目录上的隔离标志。请保留系统隔离保护，通过正常的 macOS 分发流程处理此类包。

## 首次切换到 Developer ID

只适用于已安装的开发版与更高版本的同团队公证版。普通 `check`、`install` 和后台任务均会拒绝跨通道更新。先按[发行说明](RELEASE.md)完成隔离演练、签名、公证和票据验证。保留原开发版副本并完全退出 Via，执行[加密备份与恢复演练](RECOVERY.md)。保留发行预检时选定的 `VIA_SIGN_IDENTITY`，再执行一次以下命令。

```sh
python3 -IB scripts/via-update.py adopt "$NEW_APP"
python3 -IB scripts/via-update.py inspect
```

工具核对所选证书、同一团队、各架构权限和引擎，并在交换前启动暂存副本的 `--via-verify-storage`。它只验证已有钥匙串项目和本机资料绑定，不启动浏览器、不创建新密钥、不接管残留的 Chromium 锁。macOS 可能要求本人确认钥匙串访问。拒绝、超时或绑定不匹配会中止安装，请保留原资料、旧应用和钥匙串项目。校验通过只能证明资料绑定可用，无法代替重启后的实际填充验证或保证网站会话不过期。

## 同通道安装

先备份资料，完全退出 Via 及其辅助进程。在安装期间不要重新打开 Via 或同时运行打包工具。核对版本后执行。

```sh
python3 -I scripts/via-update.py install "$NEW_APP"
python3 -I scripts/via-update.py inspect
```

[更新工具](../../scripts/via-update.py)先验签，复制到同卷私有目录，再核对新旧应用的各架构代码签名摘要、运行状态与权限。使用[原子交换](../../scripts/via_install.py)安装后再次验签，失败时交换回旧应用。若进程被强制中断或回滚失败，应保留构建目录里的 `.via-stage.*`，先重新核验本机包。成功后临时旧副本会被清理。应用不会自动重启，资料不参与交换。此过程不保证新版第一次启动后的数据库降级，不能代替资料备份。

## 查看上游版本

```sh
python3 -I scripts/via-update.py stable
```

此命令向 [Google VersionHistory](https://developer.chrome.com/docs/web-platform/versionhistory/reference) 的固定地址发出一次 HTTPS 只读请求，查询 mac_arm64 Stable 近期发布记录。请求不包含本机版本、签名身份、资料或浏览记录。和仓库内的 [Chromium 安全检查](../../scripts/engine-security.py)一样，将至少 10% 份额视为广泛部署，另列仍在投放的最新灰度版本。低于广泛部署版本时退出码为 3，异常为 1。

同一版本号不能证明每个补丁均已覆盖。升级前结合 [Chrome 发布公告](https://chromereleases.googleblog.com/)检查补丁与发布时间。先审查修订、依赖及上游补丁，再构建独立候选。通过 `python3 -I scripts/via-update-tests.py` 可在临时目录验证拒绝路径和交换回滚，不会替换本机应用。
