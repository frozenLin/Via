# Via 功能清单 · macOS

[0.5.0 当前实现与验收](P5.md)列出 A50、D10、D25、D36、D37、D39、D44 和图标、文件预览的变化。下表的缺失项记录起点，不能直接用作当前版本的缺陷列表。V05–V07 的现有范围见[本地 Agent](AGENT.md)。

[P2 实机验证与变化](P2.md)按下方编号记录。功能表保留开工时的状态，便于核对前后差异。

[P3 实测](P3.md)补充 V01、V02 的启动校验、密码保存与更新测试，A54 的凭据导入限制，以及 D09 的新标签布局与私密窗口变化。[P4 实测](P4.md)补充了 D10、V01–V03 的验证范围，真实第三方账号、系统通行密钥和公证仍有外部前置条件。

这份清单记录 **2026 年 12 月 23 日进入 P2 时的基线**。参照 Arc 最后可用的桌面版和 Dia 1.63.0。代码基于 Cra `a300831b` 加 P0、P1 修改，Via 初始快照为 `02a4f34`。为便于后续取舍，保留了重复入口、已停用服务、依赖外部账号的项目及两个产品之间的差异。P2 新代码及其验收以该阶段的实测记录为准。

共 135 组验收项，分为 Arc 基础 58 组、Max 和本地智能 9 组、Dia 新增或差异 54 组、Via 专项 14 组。开工时 41 组已有，61 组部分实现，14 组缺失，19 组待实测。每组工作量不同，这些数量不能直接折算完成度。

| 标记 | 可据此判断的范围 |
|---|---|
| 已有 | 找到实现或上游可重复场景。仅代表所列操作存在。 |
| 部分 | 已能完成部分工作，右栏说明差距。 |
| 缺失 | 在本阶段起点未找到相应实现，或原服务已停用。 |
| 待实测 | 有入口或相关代码，需要系统资格、设备、真实服务或动效对照才能下结论。 |

**优先核对身份边界。** [Arc 官方迁移说明](https://resources.arc.net/hc/en-us/articles/44413129117591-Move-from-Arc-to-Dia)把一个 Arc Space 映成一个 Dia Profile。原来归属同一 Arc Profile 的空间可以共用账号数据。Via 内部的 Space 是工作区，Profile 是数据身份。用户应能让两个不同颜色、不同图标的工作区共享同一登录，也能让同名工作区分别登录不同账号。切换外观不应改变账号或 Agent 的可见范围。

[Arc 官方说明](https://resources.arc.net/hc/en-us/articles/44412972248471-Arc-Sunset-Key-Dates-and-What-to-Expect)列出桌面版于 2026 年 12 月 22 日停止服务。[Arc 和 Dia 的对应表](https://resources.arc.net/hc/en-us/articles/44413577819159-Arc-Sunset-Frequently-Asked-Questions)明确 Dia 未提供 Boosts、Easels、Little Arc、TypeTravel 和 Instant Links。这五项都留在 Via 需求内。Arc 的停服前细节还参考仓库中的[逐菜单实测](../arc-parity.md)、[交互记录](../arc-reverse-engineering.md)和[快捷键注册表](../../Sources/Cra/App/KeyBindings.swift)。这些资料来自不同版本，不能证明逐像素一致。

## Arc 的桌面工作流

### 窗口、空间和标签

| 编号 | 功能 | 基线 | 实现与待验收项 |
|---|---|---|---|
| A01 | 普通、新空白、私密、多窗口 | 已有 | [窗口管理](../../Sources/Cra/App/AppDelegate.swift)涵盖窗口切换、关闭和恢复。私密资料另见 V04。 |
| A02 | 侧栏停靠、隐藏、靠边唤起、调宽 | 已有 | [浮动侧栏](../../Sources/Cra/UI/Windows/FloatingSidebar.swift)及[悬浮区域](../../Packages/CraCore/Sources/CraCore/FloatingSidebarGeometry.swift)。 |
| A03 | 侧栏地址、独立工具栏、自动隐藏 | 已有 | [导航栏](../../Sources/Cra/UI/PaneToolbarView.swift)、[自动隐藏](../../Packages/CraCore/Sources/CraCore/ToolbarAutoHide.swift)。 |
| A04 | 创建、重命名、删除、管理、重排 Space | 已有 | [空间菜单](../../Sources/Cra/App/SpacesMenu.swift)和[工作区存储](../../Sources/Cra/Services/SidebarStore.swift)。 |
| A05 | 底部图标、数字键、滚轮或触控板切换 Space | 已有 | [分页视图](../../Sources/Cra/UI/Sidebar/List/SpacePagerView.swift)、[滚轮手势](../../Sources/Cra/UI/Windows/SidebarWheel.swift)。 |
| A06 | 拖标签到边缘换空间，跨空间移动及撤销 | 已有 | [拖放](../../Sources/Cra/UI/Sidebar/List/SpaceListView.swift)。跨身份时另看 A08。 |
| A07 | 多 Profile、给 Space 换身份、按身份设搜索引擎、下载目录和归档时间 | 已有 | [身份设置](../../Sources/Cra/UI/Settings/ProfilesPane.swift)、[空间归属](../../Packages/CraCore/Sources/CraCore/SpaceProfiles.swift)。 |
| A08 | 在另一个 Profile 打开或移动页面 | 部分 | [身份迁移](../../Packages/CraCore/Sources/CraCore/ProfileMove.swift)和[对话框](../../Sources/Cra/UI/ProfileMoveDialog.swift)。需再验收登录、历史、权限、扩展及移动文件标签时的隔离。 |
| A09 | Favorites 图标格、排序、拖入、移除、同身份共享 | 已有 | [共享规则](../../Packages/CraCore/Sources/CraCore/FavoritesSharing.swift)。可选择每个空间独立收藏。 |
| A10 | 固定页记住原始地址，导航后重置、修改原地址或替换为当前网址 | 已有 | [固定页编辑](../../Sources/Cra/UI/Windows/EditPinnedURLDialog.swift)。P1 已覆盖重启和强退恢复。 |
| A11 | 关闭固定页内容、移除固定、全部重置、折叠及定位当前项 | 已有 | [标签菜单](../../Packages/CraCore/Sources/CraCore/TabsMenu.swift)、[定位](../../Sources/Cra/UI/Windows/MainWindowController+KeyRing.swift)。 |
| A12 | Today、新建、复制、命名、固定、静音、卸载、清空 | 已有 | [标签操作](../../Sources/Cra/UI/Windows/MainWindowController+Tabs.swift)。 |
| A13 | 一次选多项、复制多个链接、跨区拖放、批量归档、撤销 | 已有 | [多选菜单](../../Packages/CraCore/Sources/CraCore/PickedTabsMenu.swift)、[恢复多选](../../Packages/CraCore/Sources/CraCore/ReopenClosedPicks.swift)。 |
| A14 | 文件夹嵌套、改名、展开折叠、整组移动、分组卡片 | 已有 | [分组](../../Packages/CraCore/Sources/CraCore/TabGroupEdits.swift)、[层级](../../Packages/CraCore/Sources/CraCore/GroupNesting.swift)。 |
| A15 | 自动归档、按身份关闭计时、保留活动页、归档提醒 | 已有 | [计时规则](../../Packages/CraCore/Sources/CraCore/ProfileAutoArchive.swift)。P1 已有 12、24 小时及 7、30、90、180 天。 |
| A16 | 归档列表、筛选、恢复、清除、重开刚关标签或窗口 | 已有 | [筛选](../../Packages/CraCore/Sources/CraCore/LibraryFilter.swift)、[重开标签](../../Packages/CraCore/Sources/CraCore/ReopenClosedTab.swift)、[重开窗口](../../Packages/CraCore/Sources/CraCore/ReopenWindow.swift)。 |
| A17 | 最近使用的标签切换器、逆序、跨空间、分屏切换 | 已有 | [切换器](../../Sources/Cra/UI/TabSwitcher/)、[按键](../../Packages/CraCore/Sources/CraCore/TabSwitcherKeys.swift)。需核对默认显示数及顺序。 |
| A18 | 分屏、上下左右添加、交换、键盘聚焦、放大、拆分 | 已有 | [分屏](../../Sources/Cra/UI/SplitView/)。[默认 4 窗格，可选 8 个](../../Packages/CraCore/Sources/CraCore/SplitPaneLimit.swift)。 |
| A19 | 拖标签入页面分屏、拖工具栏重排、改变分隔比例 | 已有 | [移动窗格](../../Packages/CraCore/Sources/CraCore/SplitPaneMove.swift)、[布局](../../Packages/CraCore/Sources/CraCore/SplitStackLayout.swift)。 |
| A20 | Peek、Shift 点链接、收藏跨站预览、关闭回原页、展开成标签或分屏 | 已有 | [触发](../../Packages/CraCore/Sources/CraCore/PeekTrigger.swift)、[展开](../../Packages/CraCore/Sources/CraCore/PeekExpand.swift)。P1 场景覆盖 Peek → 分屏 → 再次 Peek。 |
| A21 | Little Arc、小窗置顶、转到指定 Space、自动归档 | 已有 | [小窗](../../Sources/Cra/UI/Windows/LittleWindowController.swift)、[归档](../../Packages/CraCore/Sources/CraCore/LittleWindowArchive.swift)。Via 普通窗口 ⌘O 打开文件，小窗 ⌘O 保留移入主窗口的动作。 |
| A22 | Air Traffic Control、外部链接按来源和网址路由 | 部分 | [路由编辑器](../../Sources/Cra/UI/Settings/AirTrafficControlView.swift)。导入同名空间路由已修复。P1 未注册默认浏览器，需实测从外部打开。 |
| A23 | 多显示器、全屏、切回前一窗口、启动恢复 | 待实测 | [窗口布局](../../Sources/Cra/UI/Windows/WindowSpaces.swift)、[全屏](../../Sources/Cra/UI/Windows/ChromiumChildFullscreen.swift)。普通恢复通过，多屏切换待测。 |

### 搜索、页面、工具和媒体

| 编号 | 功能 | 基线 | 实现与待验收项 |
|---|---|---|---|
| A24 | 命令栏搜地址、历史、收藏、打开页、归档、Space 和操作 | 已有 | [候选](../../Sources/Cra/Services/SuggestionEngine.swift)、[身份过滤](../../Packages/CraCore/Sources/CraCore/CommandBarProfileScope.swift)。P1 收紧旧数据推荐范围。 |
| A25 | TypeTravel 动作搜索、空命令栏按 Tab 切换范围 | 已有 | [动作搜索](../../Packages/CraCore/Sources/CraCore/ActionSearchScope.swift)。 |
| A26 | 站内搜索、自定义引擎、标签搜索、粘贴即访问或搜索 | 已有 | [站内搜索](../../Packages/CraCore/Sources/CraCore/SiteSearch.swift)、[引擎](../../Sources/Cra/Services/SearchEngines.swift)、[搜索标签](../../Packages/CraCore/Sources/CraCore/TabSearchScope.swift)。 |
| A27 | 复制网址、去追踪参数、复制 Markdown 链接和带引文链接 | 已有 | [复制规则](../../Packages/CraCore/Sources/CraCore/CopyURL.swift)。 |
| A28 | 前进后退、长按历史菜单、刷新或强制刷新、停止、缩放 | 已有 | [导航菜单](../../Sources/Cra/UI/BackForwardMenuView.swift)、[缩放](../../Packages/CraCore/Sources/CraCore/PageZoomSteps.swift)。 |
| A29 | 查找上一个或下一个、以选区查找、跳至选区 | 已有 | [页面命令](../../Sources/Cra/UI/Windows/PageCommands.swift)。P1 还测过 PDF 和 Markdown 的 ⌘F。 |
| A30 | 阅读模式、翻译网页和选区、拼写检查 | 部分 | [阅读器](../../Sources/Cra/UI/Reader/)、[翻译](../../Sources/Cra/Services/SelectionTranslator.swift)、[拼写检查](../../Sources/Cra/Services/SpellCheckSetting.swift)。语言包、联网依赖和网页兼容性需核查。 |
| A31 | 截图、框选、整页、纵向、标注、复制和保存 | 已有 | [截图工具](../../Sources/Cra/UI/Windows/CaptureOverlay.swift)、[编辑](../../Sources/Cra/UI/Windows/CaptureEditor.swift)。 |
| A32 | 保存网页、打印、分享菜单、安装网站为应用 | 部分 | [导出格式](../../Packages/CraCore/Sources/CraCore/PageExportFormat.swift)、[应用安装](../../Sources/Cra/UI/Windows/InstallPageAsApp.swift)。独立身份与网站应用启动器需实测。 |
| A33 | Library 中的媒体、下载、画板、空间、Boost、归档 | 已有 | [资料库](../../Sources/Cra/UI/Windows/MainWindowController+Library.swift)、[分类](../../Packages/CraCore/Sources/CraCore/LibraryPage.swift)。 |
| A34 | 下载队列、进度、最近文件与截图、拖入网页、访达定位 | 已有 | [下载记录](../../Sources/Cra/Services/DownloadHistory.swift)、[文件夹监视](../../Sources/Cra/Services/DownloadsFolderWatcher.swift)、[截图监视](../../Sources/Cra/Services/ScreenshotWatcher.swift)。使用真实桌面和下载目录时还要尊重系统权限。 |
| A35 | 视频画中画、回到标签页、置顶、播放控制 | 待实测 | [播放器](../../Sources/Cra/UI/PictureInPicture/)、[自动触发](../../Packages/CraCore/Sources/CraCore/AutoPictureInPictureMoment.swift)。会议和多屏需实测。 |
| A36 | 音频状态、播放栏、暂停全部、页面静音、投屏 | 待实测 | [暂停](../../Sources/Cra/Services/PauseAllMedia.swift)、[投屏及网页能力](../web-features.md)。蓝牙和真实投屏设备未验。 |
| A37 | 摄像头、麦克风、屏幕分享、定位、通知、弹窗和权限撤销 | 待实测 | [权限弹窗](../../Sources/Cra/UI/Windows/PermissionPromptView.swift)、[网页接口覆盖表](../../Tests/web-features.tsv)。各权限需独立授权测试。 |
| A38 | 网站控制中心、证书、清空本站数据、广告和 Cookie 弹窗过滤 | 已有 | [站点面板](../../Sources/Cra/UI/SiteControlCenter.swift)、[清理策略](../../Packages/CraCore/Sources/CraCore/SiteDataClearing.swift)、[过滤列表](../filter-lists.md)。 |
| A39 | 开发者模式、源码、检查元素、控制台、开发工具停靠、任务管理器 | 已有 | [开发者窗口](../../Sources/Cra/UI/Windows/DevToolsWindowChrome.swift)、[任务管理器](../../Sources/Cra/Services/TaskManagerAccess.swift)。网络检查在 DevTools 内。 |
| A40 | Chrome 扩展安装、启停、更新、弹窗、固定、快捷键、侧面板、按身份或私密窗口授权 | 部分 | [扩展设置](../../Sources/Cra/UI/Settings/ExtensionsPane.swift)、[侧面板](../../Sources/Cra/UI/Windows/ExtensionSidePanel.swift)。P1 本地扩展生命周期通过，商店、企业策略和本机助手待验。 |
| A41 | AppleScript、系统服务、外部协议、URL 打开 | 部分 | [脚本字典](../../resources/Cra.sdef)、[系统集成](../../Sources/Cra/Services/SystemIntegration.swift)。脚本访问和 Agent 访问分别检查，不能通过脚本绕开用户授权。 |

### 个性化、创作、服务和设置

| 编号 | 功能 | 基线 | 实现与待验收项 |
|---|---|---|---|
| A42 | 空间颜色、色盘取点、单色或双色及三色、明暗跟随、强度 | 已有 | [空间调色器](../../Sources/Cra/UI/Windows/SpaceStyleEditor.swift)。原作用范围是 Space。 |
| A43 | 无纹理、颗粒度、沙粒、牛仔布、粗花呢、透明度和材质 | 已有 | [绘制](../../Sources/Cra/UI/ThemeNoise.swift)、[主题](../../Sources/Cra/UI/Theme.swift)。零噪点和纯色是两个维度。 |
| A44 | Space 图标、Emoji、图片、自定义文件夹及标签图标 | 已有 | [空间](../../Sources/Cra/UI/Sidebar/SpaceIconPicker.swift)、[文件夹](../../Sources/Cra/UI/Sidebar/FolderIconPicker.swift)、[标签](../../Sources/Cra/UI/Sidebar/TabIconPicker.swift)。 |
| A45 | 应用及 Dock 图标、图形与底色组合、个人图片 | 部分 | [图标设置](../../Sources/Cra/UI/Settings/AppIconPicker.swift)、[图标管理器](../../Sources/Cra/Services/AppIconManager.swift)。需核对 Via 打包后的名字、图标缓存和退出后的 Dock 图标。 |
| A46 | 明暗外观、网站暗色、页面边距及圆角、侧栏密度、音效 | 已有 | [外观设置](../../Sources/Cra/UI/Settings/DesignPages.swift)、[系统设置](../../Sources/Cra/UI/Settings/SystemPages.swift)。 |
| A47 | 快捷键检索、双绑定、冲突提示、网站优先、固定页快捷键 | 已有 | [快捷键](../../Sources/Cra/UI/Settings/ShortcutsPane.swift)、[录制](../../Sources/Cra/UI/Settings/ShortcutRecorder.swift)、[速查窗](../../Sources/Cra/UI/Windows/EssentialShortcutsWindow.swift)。 |
| A48 | Boosts 调色、反色、字号、字形、大小写、Zap、选取器、CSS 和 JS | 已有 | [编辑器](../../Sources/Cra/UI/Boosts/)、[Zap](../../Packages/CraCore/Sources/CraCore/BoostZap.swift)。共享与本地脚本能力分开处理。 |
| A49 | Easels 画板、文字、图片、图形、手绘、截图粘贴和页面片段 | 部分 | [画板](../../Sources/Cra/UI/Easel/)、[分享服务](../../Sources/Cra/Services/EaselShare.swift)。Arc 原在线协作、实时片段及云端旧内容迁移未验。 |
| A50 | Arc Notes 历史功能 | 缺失 | [历史说明](../arc-parity.md)记载后期 Arc 已移除新建 Notes。Dia 本地分屏笔记单列为 D25。 |
| A51 | GitHub Live Folders、审核请求卡片、过滤、刷新、关闭状态 | 待实测 | [工作方式](../live-folders.md)、[插件](../../resources/live-folder-plugins/github/)。需要使用授权测试仓库验证。 |
| A52 | 收藏悬停预览邮件、日历、会议倒计时和加入下一场会议 | 待实测 | [预览卡](../../Sources/Cra/UI/Sidebar/FavoritePreviewCard.swift)、[日历](../../Sources/Cra/Services/LiveCalendarClient.swift)、[Outlook](../../Sources/Cra/Services/OutlookClient.swift)。 |
| A53 | 文件夹、分屏、画板、Boost、空间分享及导入 | 部分 | [分享范围](../sharing.md)。上游有自定义格式。Arc 服务器链接及协作不能据此认定可用。 |
| A54 | 从 Arc、其他浏览器、HTML 导入，导出收藏 | 部分 | [导入](../../Sources/Cra/Services/Import/)、[导出](../../Sources/Cra/Services/SidebarExport.swift)。[P6](P6.md) 支持按空间增量导入、Profile 范围、归档来源和隔离对账。凭据不导入。 |
| A55 | 账号、登录退出、会员卡、邀请、发送至 Dia、反馈和支持 | 部分 | [会员卡界面](../../Sources/Cra/UI/Settings/MemberCardView.swift)及本地帮助入口存在。原厂账号、邀请和服务均未接入。 |
| A56 | 同步、跨设备标签、手机接续 | 部分 | [CloudKit 说明](../sync-cloudkit.md)和 [iOS 清单](../ios-parity.md)。Via 以本地为默认，签名、云权限和服务可用性另验。 |
| A57 | 性能、内存节约、后台标签休眠、例外站点 | 已有 | [休眠策略](../../Packages/CraCore/Sources/CraCore/TabSleepPolicy.swift)、[保活名单](../../Sources/Cra/UI/Settings/KeepActiveSitesView.swift)。 |
| A58 | 更新检查、版本记录、故障排查、报告、备份与恢复 | 部分 | [更新器](../../Sources/Cra/Services/SoftwareUpdater.swift)、[完整性检查](../../Sources/Cra/Services/SidebarIntegrity.swift)。Via 发布、更新和回滚签名需单独建立。 |

### Arc Max 与本地智能

[Max 设置](../../Sources/Cra/UI/Settings/MaxPane.swift)集中管理开关。[机型及模型状态](../../Packages/CraCore/Sources/CraCore/AppleIntelligenceStatus.swift)与菜单可见性分别检查。开启某项功能不能证明模型已成功推理。

| 编号 | 功能 | 基线 | 实现与待验收项 |
|---|---|---|---|
| M01 | Tidy Tabs 按主题分组、并入已有组、撤销 | 部分 | [分组规则](../../Packages/CraCore/Sources/CraCore/TidyTabs.swift)、[设备模型](../../Sources/Cra/Services/TidyTabsModel.swift)。P1 用模拟输出验证流程。无模型回退、中英混排及准确度需要单测。 |
| M02 | Tidy Tab Titles 清理长标题、固定时命名、按可用宽度精简 | 待实测 | [标题服务](../../Sources/Cra/Services/TidyTitlesService.swift)、[动态标题](../../Sources/Cra/Services/ResponsiveTitles.swift)。需保留用户自定义标题。 |
| M03 | Tidy Downloads 下载自动命名 | 待实测 | [下载整理](../../Sources/Cra/Services/TidyDownloadsService.swift)。同名文件、扩展名、手动命名优先级需核对。 |
| M04 | 组名、Emoji、颜色、文件夹图标建议 | 待实测 | [组名](../../Sources/Cra/Services/TidyGroupNamesService.swift)、[Emoji](../../Sources/Cra/Services/GroupEmojiModel.swift)、[图标](../../Sources/Cra/Services/FolderIconSuggestionService.swift)。 |
| M05 | Ask on Page 针对当前页提问、引用及定位 | 待实测 | [读取页面](../../Sources/Cra/Services/AskOnPagePageSource.swift)、[推理](../../Sources/Cra/Services/AskOnPageService.swift)。与 Dia 长对话分别验收。 |
| M06 | 5-Second Previews 链接摘要和预览 | 待实测 | [摘要](../../Sources/Cra/Services/LinkSummaryService.swift)和[抓取](../../Sources/Cra/Services/LinkSummaryFetch.swift)。访问远端链接有联网行为。 |
| M07 | Instant Links 生成搜索、自动打开结果及分屏 | 待实测 | [搜索流程](../../Sources/Cra/Services/InstantLinksService.swift)包含搜索引擎请求。离线模式应可识别并拒绝外发。 |
| M08 | 命令栏使用 ChatGPT、独立新对话入口 | 部分 | [命令规则](../../Packages/CraCore/Sources/CraCore/ChatGPTCommandBar.swift)。外部网页入口与本机模型分开标识。 |
| M09 | Notify Me 页面监视、条件判断、通知与管理 | 待实测 | [监视条件](../../Sources/Cra/Services/PageWatchModel.swift)、[列表](../../Sources/Cra/UI/Settings/NotifyMeWatchList.swift)。需验证后台联网、隐私和停止监视。 |

## Dia 的桌面工作流和动效

参照 [Dia Mac 官方版本记录](https://www.diabrowser.com/changelog/mac)，覆盖至 [1.63.0](https://www.diabrowser.com/changelog/mac/1-63-0)。Arc 同款基础功能见上表。这里核对 Dia 的新增行为及与 Arc 不同的细节，尤其关注不同身份、不同窗口和多窗格下的表现。

### 窗口、身份、视觉

| 编号 | 功能 | 基线 | 实现与待验收项 |
|---|---|---|---|
| D01 | 垂直侧栏和顶部横向标签条互换、记住布局 | 部分 | Arc 式侧栏已有。导航工具栏与可切换的顶部标签条是两个控件。需补[双布局](https://resources.arc.net/hc/en-us/articles/44413577819159-Arc-Sunset-Frequently-Asked-Questions)。 |
| D02 | 顶栏模式的空间圆点、焦点模式窗口按钮、侧栏切换按钮固定 | 部分 | [1.59](https://www.diabrowser.com/changelog/mac/1-59-0) 和 [1.61](https://www.diabrowser.com/changelog/mac/1-61-0)。目前有窗口控制和侧栏入口。 |
| D03 | 在当前窗口横滑 Profile、编号直达、循环、横向滚轮、彩色身份菜单 | 部分 | [1.22](https://www.diabrowser.com/changelog/mac/1-22-0)、[1.43.1](https://www.diabrowser.com/changelog/mac/1-43-1)、[1.56](https://www.diabrowser.com/changelog/mac/1-56-0)。已有 Space 滑动，需映射到 Dia 的可见工作区。 |
| D04 | 默认 Profile、右键空白编辑、按身份开 Dock 新窗口 | 部分 | [1.57](https://www.diabrowser.com/changelog/mac/1-57-0) 与[工作区菜单](../../Sources/Cra/UI/Windows/MainWindowController+SpaceMenu.swift)。身份管理及空间管理分离。 |
| D05 | 选择共享登录、历史、密码、扩展和书签或独立使用 | 部分 | [官方迁移模型](https://resources.arc.net/hc/en-us/articles/44413129117591-Move-from-Arc-to-Dia)可用同一身份下的多个 Space 表达。切换共享设置时，不能静默合并两个身份的原数据。 |
| D06 | 每个 Profile 独立预设色盘、强度、灰色主题、细调、重置 | 部分 | [1.56 配色](https://www.diabrowser.com/changelog/mac/1-56-0)有预设及强度。P1 以统一暗色和空间编辑为主。需新增身份默认、Space 覆盖和继承。 |
| D07 | 侧栏和主页渐变、无痕配色、浅色透明度、选中对比、行高、边距和阴影 | 部分 | [1.57 视觉变更](https://www.diabrowser.com/changelog/mac/1-57-0)。P1 已比对局部深色和无痕。浅色、多屏、非默认配色和不同窗口宽度待测。 |
| D08 | 页面色带、地址栏取色、左右窗格独立着色 | 部分 | [分窗格导航](https://www.diabrowser.com/changelog/mac/1-21-0)及[工具栏](../../Sources/Cra/UI/PaneToolbarView.swift)。需核对焦点、网站明暗变化和书签条。 |
| D09 | 新标签搜索、主题和背景、快捷方式添加/移动/删除、Esc 关闭空页 | 部分 | [主页](../../Sources/Cra/UI/Home/)已有本地组件。[1.60](https://www.diabrowser.com/changelog/mac/1-60-0)、[1.63](https://www.diabrowser.com/changelog/mac/1-63-0)的编辑浮层即时反馈和键盘行为待验。 |
| D10 | 搜索与 Chat 的命令栏路由、输入恢复、建议及快捷动作 | 部分 | ⌘T 中央浮层提供显式搜索与[本地 Chat](CHAT.md)。支持键盘和鼠标，尚无 [1.50](https://www.diabrowser.com/changelog/mac/1-50-0) 的自动意图判断和对话恢复。 |
| D11 | 统一设置、搜索设置、精简右键菜单、提示条堆叠及触感 | 部分 | [设置窗口](../../Sources/Cra/UI/Settings/SettingsWindowController.swift)、[提示条](../../Sources/Cra/UI/Windows/ShinyToast.swift)。控件位置和交互未逐项匹配。 |
| D12 | 书签条、分组菜单、依次显现动画、在新页打开书签 | 部分 | [书签镜像](../../Sources/Cra/Services/SidebarBookmarksMirror.swift)已在 P1 场景覆盖，需补 [1.58 书签条交互](https://www.diabrowser.com/changelog/mac/1-58-0)。 |
| D13 | 侧栏收放、拖放回弹、跨身份滑动、自动命名和分屏过渡动画 | 待实测 | [1.53](https://www.diabrowser.com/changelog/mac/1-53-0)及[1.21](https://www.diabrowser.com/changelog/mac/1-21-0)。分别记录开始/结束位置、时间、减速、可中断性和减少动态效果开关。 |

### 分组、分屏、媒体与协作

| 编号 | 功能 | 基线 | 实现与待验收项 |
|---|---|---|---|
| D14 | 图标式固定项与带标题固定项，悬停删除，⌘W 保留固定位置 | 已有 | [1.52](https://www.diabrowser.com/changelog/mac/1-52-0)、[1.63](https://www.diabrowser.com/changelog/mac/1-63-0)。分别对应 A09、A10。删除和卸载的图标提示仍需核对。 |
| D15 | 分组配色、Emoji、自动命名、收起卡片、固定分组、在组内新建 | 已有 | [分组卡片](../../Packages/CraCore/Sources/CraCore/TabGroupCards.swift)、[组内点击](../../Packages/CraCore/Sources/CraCore/GroupLinkClick.swift)、[颜色](../../Packages/CraCore/Sources/CraCore/GroupColor.swift)。部分功能依赖打开卡片布局。 |
| D16 | 嵌套分组、拖动、关闭后保留固定组、恢复已关组 | 部分 | [嵌套规则](../../Packages/CraCore/Sources/CraCore/GroupNesting.swift)、[恢复](../../Packages/CraCore/Sources/CraCore/ReopenClosedGroup.swift)。[P6 压测](P6.md) 已覆盖合成 Arc 十层目录与同名文件夹。 |
| D17 | 搜索本身份所有标签、最近关闭、历史聊天、文件和其他设备 | 部分 | 本地浏览器部分见 A16、A24。聊天、文件索引和跨设备结果不在本地标签搜索中。 |
| D18 | 闲置标签清理提示、临时收纳后再归档 | 部分 | [Dia 1.30](https://www.diabrowser.com/changelog/mac/1-30-0)和 [OldTabsCard](../../Packages/CraCore/Sources/CraCore/OldTabsCard.swift)都以至少 10 个旧标签为触发条件。原仓库还按身份设置提示频率。临时组行为待验。 |
| D19 | 更频繁的归档检查、可选 8 小时阈值 | 部分 | [1.61 版本记录](https://www.diabrowser.com/changelog/mac/1-61-0)给出每两小时检查。与迁移 FAQ 的每日描述有出入，需实机分清计时器、阈值和是否默认启用。P1 未含 8 小时。 |
| D20 | Link Rules 按域名、前缀和包含文字路由，撤销自动规则 | 部分 | Arc 路由功能覆盖较多，Dia 的[官方映射](https://resources.arc.net/hc/en-us/articles/44413577819159-Arc-Sunset-Frequently-Asked-Questions)不识别来源应用。应保留原有规则并验收撤销。 |
| D21 | 从 Chat、收藏和 Shift 点击进入 Peek，展开成完整页面或分屏 | 部分 | 已有 A20。[1.61 动效](https://www.diabrowser.com/changelog/mac/1-61-0)及 Chat 内入口尚待对照。 |
| D22 | 右上 Add 就地加入网页、聊天、笔记、任务 | 部分 | P1 的 [Add 按钮](../../Sources/Cra/UI/PaneToolbarView.swift)连接普通创建菜单。[1.62 的多种内容](https://www.diabrowser.com/changelog/mac/1-62-0)还有差距。 |
| D23 | 拖标签、窗格或任务组合，移动、最小化、恢复窗格 | 部分 | 普通网页已有 A18、A19。任务窗格和逐窗格最小化待补。 |
| D24 | 建立分屏时自动或手动收集相关文档、讨论、转录 | 缺失 | [新版 Splits](https://www.diabrowser.com/release-notes/smarter-splits)。Via 只能在用户允许的范围内读取上下文。 |
| D25 | 分屏 Note，按组保存、重新打开、其他窗格读写 | 缺失 | [Notes](https://www.diabrowser.com/release-notes/smarter-splits)与 A49 画板、A50 旧 Notes 分开验收。跨窗格写入还需单独授权。 |
| D26 | GitHub Live Groups、PR 堆栈、隐藏草稿、预览、重命名 | 部分 | [GitHub 插件](../../resources/live-folder-plugins/github/)及 A51。草稿过滤、堆栈顺序和状态同步需逐项核对。 |
| D27 | 最近文档动态组、日历选择、进入会议、会议相关标签自动收组 | 部分 | [文档插件](../../resources/live-folder-plugins/documents/)、[日历卡](../../Packages/CraCore/Sources/CraCore/CalendarPreview.swift)、A52。会议自动成组未确认。 |
| D28 | 被其他窗口遮挡时自动画中画、恢复、靠边收起、会议共享切换 | 待实测 | [Dia 1.60](https://www.diabrowser.com/changelog/mac/1-60-0)及[窗口覆盖](../../Packages/CraCore/Sources/CraCore/WindowCoverage.swift)。需另测 Meet、权限和焦点。 |
| D29 | 标签预览控制 YouTube、Spotify 迷你播放器、按域名静音 | 部分 | [悬停卡](../../Packages/CraCore/Sources/CraCore/TabHoverCard.swift)、[媒体卡](../../Packages/CraCore/Sources/CraCore/SidebarPlayerCards.swift)。仅有媒体控制不证明站点专属能力。 |
| D30 | 导入 Arc 未固定页、颜色、自定义名称、Live Groups，导出身份和标签树至 Markdown | 部分 | [1.57 导入](https://www.diabrowser.com/changelog/mac/1-57-0)、[1.58 导出](https://www.diabrowser.com/changelog/mac/1-58-0)。P1 导出侧栏 HTML 排除 Today。单条链接 Markdown 另见 A27。 |
| D31 | 同步设置、未固定页、扩展和书签，跨设备 Handoff | 待实测 | [1.26](https://www.diabrowser.com/changelog/mac/1-26-0)、[同步范围](../sync-cloudkit.md)、[接续限制](../../Packages/CraCore/Sources/CraCore/HandoffPage.swift)。不默认启用云端。 |
| D32 | 扩展侧面板、扩展搜索引擎、停用 Manifest V2 | 部分 | Dia 已停用旧清单。Cra 仍有 [Manifest V2 支持](../../Packages/CraCore/Sources/CraCore/UBlockOrigin.swift)。需明确 Via 策略及升级风险。 |
| D33 | 空闲 Profile 卸载、后台页面释放、关页速度、崩溃恢复 | 待实测 | [Profile 加载](../../Sources/Cra/Services/ProfileLoads.swift)、[标签卸载](../../Packages/CraCore/Sources/CraCore/TabUnload.swift)。用固定工作集比较卡顿、唤醒、内存和恢复率。 |

### Dia AI 与服务

[Dia 信任中心](https://trust.diabrowser.com/faq)与[安全页](https://www.diabrowser.com/security)披露云端服务使用 GPT、Claude 与 Gemini 系列，另有本机路由。官方资料没有给出能在本机复建整套推理服务的权重、提示词和路由配置。Via 要分别验收界面、数据边界、真实推理和响应质量。保存在本机与推理不外发是两项不同要求。

| 编号 | 功能 | 基线 | 实现与待验收项 |
|---|---|---|---|
| D34 | Chat 侧栏、独立对话页、点击空白聚焦、历史、删除和恢复输入 | 部分 | 有页面问答卡和外部对话入口。没有完整的[对话生命周期](https://www.diabrowser.com/changelog/mac/1-63-0)。 |
| D35 | 引用当前页、选中文字、多个标签、分组、身份提示和来源链接 | 部分 | M05 有单页来源。跨页上下文要显示每个输入及其授权范围。 |
| D36 | 发送、追问、暂停、继续、编辑回复、重试、排队、生成中调整要求 | 缺失 | [1.50](https://www.diabrowser.com/changelog/mac/1-50-0)、[1.52](https://www.diabrowser.com/changelog/mac/1-52-0)。需支持本机模型取消和恢复。 |
| D37 | 模型路由、推理深度、思考状态、工具调用及结果引用 | 缺失 | [1.53](https://www.diabrowser.com/changelog/mac/1-53-0)、[官方模型说明](https://trust.diabrowser.com/faq)。现有 Apple Intelligence 任务适配器只覆盖 M01 至 M09 中的部分。 |
| D38 | 历史聊天、浏览历史、生成产物按需检索，个性化偏好 | 部分 | 本地历史查询已有。[1.50 明确收回旧 Memory](https://www.diabrowser.com/changelog/mac/1-50-0)，不沿用早期发布页中的常驻记忆假设。 |
| D39 | Skills 创建、分步编排、快捷调用、输出格式、复用 | 缺失 | [1.0.1](https://www.diabrowser.com/changelog/mac/1-0-1)。[Quick Actions](../quick-actions.md)可触发本地操作，不能直接等同 Skills。 |
| D40 | 图片、HEIC、PDF、Office、网页和视频作为对话附件 | 部分 | Via 可以本地预览部分格式。[Office 对话附件](https://www.diabrowser.com/changelog/mac/1-57-0)需要另行解析、脱敏和授权。 |
| D41 | 搜索网页与图片、研究、YouTube 总结、保存网页 PDF | 部分 | 普通搜索、打印和链接摘要有入口。[Chat 工具](https://www.diabrowser.com/changelog/mac/1-60-0)未连接。 |
| D42 | 边输入边听写、跨页保持、可选系统音频静音并恢复 | 部分 | [主页麦克风](../../Sources/Cra/UI/Home/RiseHomeView.swift)调用系统听写。[1.63](https://www.diabrowser.com/changelog/mac/1-63-0)的自动静音和多页状态需另验。 |
| D43 | 在 Chat 中建组、改名、配色、展开、合并、解散标签组 | 部分 | 有手工和 Max 分组。缺[自然语言指令](https://www.diabrowser.com/changelog/mac/1-56-0)和用户确认后的批量写入流程。 |
| D44 | Morning Brief、工作日回顾、上下文建议、提醒、数据来源说明 | 缺失 | [1.58 资料来源](https://www.diabrowser.com/changelog/mac/1-58-0)。先验证本地可授权范围，再考虑连接器。 |
| D45 | 对话中连接、重连、切换账号、授权第三方应用，显示使用的工具 | 缺失 | [1.58](https://www.diabrowser.com/changelog/mac/1-58-0)、[1.63](https://www.diabrowser.com/changelog/mac/1-63-0)。普通网页登录不表示已授权内置工具。 |
| D46 | 连接外部 MCP 服务、浏览器作为 Agent 工具、执行历史及交接 | 部分 | [上游 MCP](../mcp.md)实现浏览器作为工具的方向。P1 禁用了宽权限入口。客户端、服务端和 Via 限权接口分开评估。 |
| D47 | Autopilot 代办网页、点选、填表、导航 | 缺失 | [1.62](https://www.diabrowser.com/changelog/mac/1-62-0)。超出第一阶段 Agent 只读和整理授权，保持隔离。 |
| D48 | 按日、按周、一次性执行任务，查看、暂停、删除 | 缺失 | [1.62](https://www.diabrowser.com/changelog/mac/1-62-0)。M09 仅覆盖页面监视。 |
| D49 | 应用内登录、订阅、企业管理、诊断及隐私开关 | 部分 | [隐私设置](../../Sources/Cra/UI/Settings/PrivacyPane.swift)可复用。Via 未连接 Dia 的账号、计费或企业服务。 |

#### 第三方工具分别验收

以下功能源自 [Dia Apps 目录](https://www.diabrowser.com/apps)和 [macOS 更新记录](https://www.diabrowser.com/changelog/mac)。每个连接器需按账号分别验证授权、撤销、只读结果和写入确认。此清单不授权访问任何真实账号。

| 编号 | 连接器与能力 | 基线 | 当前可复用项 |
|---|---|---|---|
| D50 | Gmail、Google Chat、Slack、Teams、Outlook 的消息、附件、搜索、草稿 | 部分 | A52 的预览和会议相关能力。对话工具待接入。 |
| D51 | Google Calendar、Outlook Calendar、Meet、Zoom、Granola 的事件、会议、转录 | 部分 | A52、D27。对话建会与转录检索待接入。 |
| D52 | Google Drive、Docs、Sheets、Slides、SharePoint、Dropbox、Notion、Confluence | 部分 | D27 有 Google 文档动态组。需独立验收正文、评论、共享、检索与编辑。 |
| D53 | GitHub、GitLab、Jira、Linear、Asana、ClickUp、Trello 的工单、PR、任务与进度 | 部分 | [本机插件](../../resources/live-folder-plugins/)覆盖部分列表。Dia 对话联查、写入及跨项目处理未接入。 |
| D54 | Figma、Loom、LinkedIn、Ashby、Amplitude 的设计稿、录屏、人员和分析资料 | 缺失 | 未找到内建对话连接器。 |

## Via 独立验收

本表只记录 P2 开始前的证据与下一步判定标准。[实施顺序](PLAN.md)明确独立应用、合成数据和最低授权范围。

| 编号 | 能力 | 基线 | 应能复现的检查 |
|---|---|---|---|
| V01 | 独立应用、资料目录、签名身份、钥匙串、升级和回滚 | 部分 | [P1 存储路径](../../Sources/Cra/Services/Persistence.swift)及[钥匙串入口](../../Sources/Cra/Services/SafeStorage.swift)。拒绝访问时不得回落到测试密钥，不读写其他浏览器密钥。 |
| V02 | 密码保存、拒绝、永不、自动填充、更新、多账号、删除 | 部分 | [保存提示](../../Sources/Cra/Services/PasswordSavePrompts.swift)。[本机验收](LOGIN.md)覆盖重启、拒绝、改密、多账号和跨 Profile 隔离。需本人验证的单项删除另验。 |
| V03 | Passkeys、Touch ID、iCloud Passwords、第三方密码管理器与系统登录跳转 | 部分 | [签名授权提示与虚拟认证器](PASSKEYS.md)已验，真实系统凭据和第三方登录待授权实测。 |
| V04 | 私密窗口、文件引用、历史、归档、缓存、模型上下文、Agent 和日志隔离 | 部分 | P1 只验证私密文件无新增持久引用和顶层 JSON 未留测试标记。需检查索引、崩溃恢复、缓存、导出及撤权。 |
| V05 | 本地 Agent 配对、限定身份和空间、撤销、记录访问 | 缺失 | 默认拒绝，未配对或撤销后连总数都不可见。同名空间与跨身份同网址不得混淆。 |
| V06 | Agent 只读 Space、标签、历史、书签 | 缺失 | 已授权空间不得借历史或共享收藏看到同身份其他空间的隐私。不可归属的数据默认排除。无密码、Cookie、私密页、页面正文和原始文件路径。 |
| V07 | Agent 整理建议、差异预览、本机确认、取消、过期、撤销 | 缺失 | 请求端不能确认自己的操作。原范围、标签或目标变更后旧计划失效，重复提交不能重复应用。 |
| V08 | ⌘O 多选、本地文件标签、关闭重开、固定和恢复 | 已有 | [文件标签](../../Sources/Cra/UI/Files/)已验 P1 中文 Markdown、PDF、PPTX、XLSX 同开和重启。按身份核查原路径可见性。 |
| V09 | PDF、Office、图片、音视频、CSV / TSV 和压缩包 | 部分 | 已有 PDFKit、Quick Look、AVKit、本机转码、表格和只读目录。需测多页、多工作表、字幕、加密与超限回退。 |
| V10 | Markdown 预览/源码、表格、图片、高亮、任务列表、页内查找、HEX | 部分 | [本地资源](../../resources/mia/)已覆盖基本阅读。保留远端图片、活动脚本和目录越界限制，公式和图表需独立验收。 |
| V11 | Linux 与 ROS 2 的代码、ELF、录包、地图、点云和三维网格 | 部分 | P1 可读文本、二进制结构、DB3 / MCAP / BAG 元数据、PGM 像素、PCD / PLY / STL 样本。录包播放、点云和网格交互另测。 |
| V12 | 本地模型、模型不可用时离线分类、人工纠正、撤销 | 部分 | 用同一组中英文、多项目及未知站点标签，分别记录模型可用、禁网和无模型的提案、误分、重复整理及撤销。 |
| V13 | 默认外联、遥测、同步、更新检查、搜索建议、扩展、脚本和调试通道 | 部分 | 分别观察首次启动、空闲、输入未提交、打开本地文件、整理及 Agent 查询。普通网页联网不应成为传送本地文件或凭据的授权。 |
| V14 | OAuth、媒体许可及受保护内容 | 待实测 | [上游受保护媒体方案](../protected-media.md)包括另一网页引擎。需验证 Via 的身份、站点状态和切换边界。 |

### 如何更新这份清单

按编号记录实际构建、测试资料类型、结果、剩余差异及证据。对于外观，固定分辨率、色彩空间、窗口大小、明暗、焦点和减少动态效果设置。对于账号和模型，区分模拟输出、合成账号、真实本机模型、授权测试站点和生产服务。禁止把个人标签、真实网址、凭据、钥匙串内容、含私人资料的截图或开发 Profile 作为仓库验收材料。
