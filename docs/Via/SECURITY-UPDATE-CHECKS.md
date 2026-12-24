# Via 每日安全检查

此工具管理可信 Via 源码目录下的 `build/Via.app`。从 DMG 拖到「应用程序」的副本不会自动注册任务，也不在此工具的更新范围内。需要 Xcode 命令行工具和已在本机登录、能读取发行仓库的 GitHub CLI。无参数和 `status` 只查看本机状态，不会注册任务或联网。

```sh
python3 -IB scripts/via-security-check.py status
python3 -IB scripts/via-security-check.py check
```

`check` 先检查本机签名和引擎，再查询两个版本来源，不下载或安装。程序使用 [GitHub CLI](https://cli.github.com/manual/gh_api) 访问固定的发行仓库，忽略终端传入的令牌、调试和主机环境变量。不会上传本机版本、浏览器资料或签名身份。按 [发行验证](RELEASE.md) 检查 Developer ID 构建时，macOS 可能连接 Apple。

- **Chromium** 沿用[本机更新工具](UPDATES.md)对 [Google VersionHistory](https://developer.chrome.com/docs/web-platform/versionhistory/reference) 的 mac_arm64 Stable 查询。`behind` 表示落后于至少 10% 份额的投放版本，`rolling` 表示仅落后于小范围投放，`current` 表示版本号未落后。版本号不能证明修复了所有漏洞。请结合 [Chrome 发布公告](https://chromereleases.googleblog.com/)判断是否需要重编译 Via。不会单独替换 Chromium。
- **Via** 只接受完整名称为 `frozenLin/Via`、数字 ID 为 `1508327917` 的仓库。仓库可以公开或私有，GitHub 返回的 `private` 布尔值必须与 `visibility` 一致。即使同名，新建仓库也无法通过 ID 检查。检查器从 [GitHub Releases](https://docs.github.com/en/rest/releases/releases#list-releases) 读取最近 100 条记录，跳过草稿和预发布。正式版要求 `v主.次.补丁` 数字标签，选择最高版本。要求恰好一个已上传的 `Via-notarized.zip`，带 SHA-256 摘要，体积不超过 1 GiB。元数据只能发现候选，不能替代验签。

## 选择模式

以下两种注册方式任选其一。同时启用自动安装时，仅接受已通过[发行验证](RELEASE.md)的 Developer ID 通道。开发签名不能通过这个任务切换到发行签名。

```sh
# 只检查并通知
python3 -IB scripts/via-security-check.py install

# 或者，允许安装已验证的同通道 Via 更新
python3 -IB scripts/via-security-check.py install --auto-install
```

`install` 注册当前用户的 [LaunchAgent](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html)，本机时间每天 10:30 检查。注册本身不会安装应用。任务需要用户登录，通知能否出现取决于 macOS 设置。要手动触发一次允许安装的检查，运行 `python3 -IB scripts/via-security-check.py check --auto-install`。

## 已注册的任务如何升级

注册会把检查器复制到 `~/Library/Application Support/Via Security Checks/`，绑定项目绝对路径和相关脚本、权限文件的摘要。修改这些文件会暂停定时检查。旧检查器只接受私有仓库，切换到支持公开发行的版本时需重新注册一次。

1. 在原项目目录执行以下命令。先查看 `status`，记录 `automatic` 的值。仅在 `registered` 为 `true` 时执行第二条命令。

```sh
/usr/bin/python3 -IB scripts/via-security-check.py status
/usr/bin/python3 -IB scripts/via-security-check.py uninstall
```

2. 确认新版源码可信后，按上方「选择模式」重新注册。原来 `automatic` 为 `true` 时保留 `--auto-install`，否则使用仅通知模式。
3. 再次运行 `status`，确认 `registered`、`loaded` 和 `pinned` 均为 `true`，且 `automatic` 与原设置一致。运行 `check` 核对发行源。

`registered`、`loaded`、`pinned` 分别表示任务已配置、服务已加载、检查脚本与注册时一致。`last` 是最近一次检查的结果，含 UTC 时间及检查开始时的版本。发生错误应核对时间，不要把旧结果当作最新状态。卸载仅移除对应的任务和检查器副本，保留本地 `state.json`。

| 结果 | 含义 |
|---|---|
| `none` / `no_newer` | 没有正式发行包，或没有更新版本 |
| `available` | 发现新候选，尚未核验应用签名 |
| `busy` / `deferred` | 此次未安装，待下次检查 |
| `installed` / `unchanged` | 安装器报告安装完成或无需改动 |
| `blocked` / `error` | 通道不匹配、验签、安装或数据源检查失败 |

`check` 退出码 1 表示检查未完成或安装受阻，3 表示存在待处理更新，0 表示无待处理项。安装完成后可再执行一次只读检查确认新版本。隔离测试运行 `python3 -IB scripts/via-security-check-tests.py`，使用临时目录与模拟服务，不会注册系统任务。

## 安装边界

自动模式在 Via 和辅助进程全部退出后才会下载。下载至同卷的私有暂存目录，核验文件大小与摘要，限制展开数量和总大小。只接受单一 Via 应用包，框架内的相对符号链接推迟到文件写入结束后创建。跳过 ditto 附带的 AppleDouble 元数据，解包后仍须独立通过签名、票据、平台策略与版本验证。

新版本必须匹配发行标签，沿用当前团队、签名证书、指定要求与权限。核验候选后，安装器在持锁状态下重新核对候选、当前包与运行状态。若浏览器在用则保留当前版本，等待后续检查。服务不会强制退出或重启 Via，也不会在后台切换签名通道。每次安装只交换应用内容，不备份或还原个人数据库。重要升级前仍需单独[备份](RECOVERY.md)。运行 `python3 -IB scripts/via-auto-update-tests.py` 检查下载、解包和拒绝策略。
