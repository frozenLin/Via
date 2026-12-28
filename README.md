<p align="center">
  <img src="brand/via-icons/via-blue.png" width="100" height="100" alt="Via">
</p>

<h1 align="center">Via</h1>
<p align="center"><strong>按项目整理网页，按账号隔离登录。</strong></p>
<p align="center">简体中文 · <a href="README.en.md">English</a></p>
<p align="center">
  <a href="https://github.com/frozenLin/Via/releases/latest/download/Via-arm64.dmg"><strong>下载 Mac 版</strong></a> ·
  <a href="docs/Via/INSTALL.txt">安装指南</a> ·
  <a href="docs/Via/P6.md">从 Arc 迁移</a> ·
  <a href="https://github.com/frozenLin/Via/releases">发行说明</a>
</p>
<p align="center">Apple 芯片 · macOS 14 或更高版本 · Developer ID 签名 · Apple 公证</p>

Via 是一款基于 Chromium 的 macOS 浏览器。你可以为每个项目保留独立的侧栏，让几个项目共用同一个工作账号，同时把个人账号分开。打开网页、查看本机文档、整理标签，都可以留在当前工作区。

<p align="center">
  <a href="https://github.com/frozenLin/Via/releases/download/v0.10.0/Via-demo-zh.mp4"><img src="brand/via-demo.gif" width="640" alt="在 Via 切换项目、查找标签、旋转纽约点云并阅读带公式的笔记"></a><br>
  <a href="https://github.com/frozenLin/Via/releases/download/v0.10.0/Via-demo-zh.mp4">下载 21.5 秒中文演示 · MP4</a> · <a href="https://portal.opentopography.org/usgsDataset?jobId=usgs1661875042988">LiDAR · USGS 3DEP</a>
</p>

**切换界面语言**　Via 默认使用英文。打开 **Via → Settings → General → Language**，选择 **Chinese (Simplified)**（简体中文）或 **Chinese (Traditional)**（繁体中文）。点击 **Restart Via** 或稍后重启 Via 即可生效。

第一次打开时，一页快速入门会带你认识常用快捷键。可以直接跳过，稍后从 Via 菜单重新打开。

## 一个项目一个 Space，登录由 Profile 决定

假设你在做一个机器人项目。把传感器文档、代码评审和实验记录放进「机器人」空间，再建一个「团队」空间放日历和协作文档。两个空间可以共用工作 Profile，个人空间用独立的 Profile。

| 想做的事 | 在 Via 里怎么做 |
|---|---|
| 切换项目 | 点侧栏底部的 Space。每个空间有自己的固定标签、文件夹、颜色和图标 |
| 编辑后进入 Space | 在空间管理页双击标题或卡片空白处，保存改名并直接进入。也可点卡片底部的箭头 |
| 导入 Dia 分组 | 在 Dia 的 Settings → Advanced → Export Data 导出 Markdown，选 Via → 导入 Dia 工作区…。每次新增全部空间，保留嵌套分组和收藏，同名空间自动编号。[登录与收藏的处理方式](docs/Via/GOOGLE.md) |
| 按账号找项目 | 点左上角头像，[选择主 Google 账号](docs/Via/GOOGLE.md)或在原 Profile 打开网站。共用该 Profile 的空间显示同一主头像 |
| 临时换账号 | 右键头像，更改当前空间的默认 Profile。切换后，新标签使用新账号，已加载的普通标签保留原会话 |
| 收拾一排临时标签 | Today 有至少 6 个标签时，[预览本机整理建议](docs/Via/TIDY.md)，勾选要移动的组 |

[空间与账号](docs/Via/P8.md) · [外观和图标](docs/Via/APP-ICONS.md) · [空间与分屏笔记](docs/Via/NOTES.md)

## 两个快捷键，留在当前页面

**⌘T　在当前页面上搜索**<br>
按 ⌘T 打开居中输入框，按 Esc 返回原页面。输入 `%` 再按 Tab，可以跨 Space 查找同一 Profile 的标签。匹配的页面在另一个窗口时，Via 会切到那个窗口。多选标签后可以成组拖到另一扇窗口。

**AI 默认关闭，搜索框不显示 Chat。** [可选的 AI 设置](docs/Via/CHAT.md)支持已有本机模型、兼容的 API 或 ChatGPT 和 Gemini 网页入口。按规则整理标签无需模型。自定义 API 需要 Base URL 和 Token，向它发送标签短标题需要另行同意。

**⌘O　打开本机文件**<br>
一边查文档，一边预览带行内公式、块公式和 Mermaid 图表的 Markdown。还可以打开 PDF、表格、演示文稿和视频，检查 ROS 接口、MCAP 通道与 ELF 结构，或旋转查看 PCD、PLY、STL、OBJ。Office 预览依赖 Quick Look，视频支持取决于解码器。[格式与限制](docs/Via/FILES.md)

## 选择默认浏览器和文件类型

在正式版的「设置 → 通用」把网页链接交给 Via。再从「默认文件预览」单独选择 HTML、PDF、Markdown、CSV、Office、图片或视频。macOS 可能逐项要求确认。用 ⌘O 或访达打开单文件 HTML，直接在整个标签页里操作图表、动画和页内目录。内联脚本在隔离视图中运行。[支持范围与休眠行为](docs/Via/FILES.md#html)。代码和开发文件继续由原编辑器打开。

## 让本地 Agent 帮忙，权限由你决定

例如，让 Agent 找出当前 Space 里分散的文档标签，提议把它们放进一个组。你在 Via 里核对并确认后，侧栏才会改变。

- 默认不监听。配对授权只对一个连接有效，最长 15 分钟。切换空间或休眠会撤销连接。
- 默认只开放当前空间和符合条件的网页标签。历史与书签按 Profile 单独授权。
- 站点信息限协议、主机和端口。接口不提供网页正文、完整路径、密码、Cookie 或私密窗口数据。

[配对与接口示例](docs/Via/AGENT.md) · [安全反馈指南](SECURITY.md) · [私密报告漏洞](https://github.com/frozenLin/Via/security/advisories/new)

## 安装与迁移

1. 从 [Via 最新发行页](https://github.com/frozenLin/Via/releases/latest)下载 **Via-arm64.dmg**。把 Via 拖入“应用程序”，推出映像后打开。
2. 可以从空白空间开始。要从 Arc 迁移，请先保留原资料，在设置的「你的数据」里选择 Arc。核对空间、固定标签、收藏和归档，再按需选择历史和扩展。
3. [只导入工作区](docs/Via/GOOGLE.md)时，可选择已有 Via Profile 复用仍有效的登录，或选择独立 Profile。没有登录时只显示提示，等你主动访问 Google。
4. **保留原密码管理器。** Via 支持本机密码保存与填充，Arc 的密码、Cookie 和扩展登录状态不会迁入。部分分步登录页面可能需要手动输入密码。系统 Passkeys 暂未启用。

浏览资料保存在本机。网页、搜索和扩展仍可能联网。使用 DMG 安装的用户请从同一发行页手动下载更新。已配置源码更新服务的用户可在退出 Via 后自动升级。

[备份与恢复](docs/Via/RECOVERY.md) · [更新机制](docs/Via/SECURITY-UPDATE-CHECKS.md) · [源码构建](docs/Via/P3.md) · [发行验证](docs/Via/RELEASE.md)

---

Via 基于 [Cra](https://crabrowser.app/) 和 [Chromium](https://www.chromium.org/) 开发。感谢上游项目与贡献者。参阅 [MIT 许可](LICENSE) 和应用「关于」页面中的第三方许可。
