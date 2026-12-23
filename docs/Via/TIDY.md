# Via 本机智能标签整理

## 使用

1. 在设置的 AI / Max 面板打开 **Tidy Tabs**。默认开启。单独的 Tidy Tabs 开关在 Apple 智能未开启时仍可用。
2. 在同一普通 Space 的 Today 留至少 6 个标签，已有分组里的标签也计数。鼠标移到 Today 上方的分隔线，点击扫帚图标 **Tidy**。只有尚未整理过的散页存在时才显示。
3. 散页会按主题获得组标题，或加入可唯一匹配的已有组。未匹配的散页保留在上方。在侧栏按 **⌘Z** 撤销，恢复之前的顺序。没有合适组时不会强行建立“其他”分组。新标签到来或撤销后可再次操作。

## 本地处理

- [服务](../../Sources/Cra/Services/TidyTabsService.swift)只处理当前普通 Space 的 Today 顶层散页。固定页、其他 Space、私密窗口、分屏子页和已分组的标签不会作为新候选项。处理结束前重新核对标签，导航或跨空间移动导致候选变化时放弃本次应用。
- 用 HTTP(S) 的主机名和标签标题做候选。排除非网页、本地文件、带登录凭据的地址，以及命中登录、支付、验证码、邮件地址等特征的页面。过滤只是一层防误操作，无法判断所有标题的敏感性。不要把机密写在标签标题里。
- 首选 Mac 可用的 [Foundation Models](../../Sources/Cra/Services/TidyTabsModel.swift) 设备端模型。提示中每页仅有一个序号和截短的标题，空标题可回退到主机名。不会读取正文、密码或 Cookie。此功能没有远端模型、云端搜索或上传路径。
- 模型不可用、生成失败或没有给出可用分组时，使用[离线规则](../../Packages/CraCore/Sources/CraCore/ViaTabTopics.swift)。按标题的中英文主题词和网站匹配，覆盖 ROS/机器人、Linux、机器学习、开发、基础设施、设计、论文、旅行、购物、影音、日程。对未命中的页面，优先使用相同的明确主机名，跳过本机地址及常见搜索站。离线模式的单个标签仅在可以加入已有组时移动。它无法推断所有项目上下文。
- 一轮最多取 60 个候选，模型字节或上下文预算可能进一步缩小批次。下一轮先处理未看过的标签。保持原有运行动画、取消、即时撤销和去重逻辑。已有模型的其他 Max 功能仍按自己的可用条件运行。
- 本机日志只为本次分类记录提供器和计数。分组名和分组结果仍会作为浏览器侧栏状态持久化。浏览器中的 Tidy 是用户手动操作，Agent 的整理授权独立处理。

## 本机验收

在本机直接查询 `SystemLanguageModel.default.availability` 得到 `appleIntelligenceNotEnabled`，没有更改系统设置。真实服务测试使用临时资料和合成标签，不传入测试模型或模拟结果。改动前因没有系统模型而不显示入口。改动后 8 个标签中有 6 个按以下跨语言配对，其余 2 个未移动。

| 合成标题 | 结果 |
|---|---|
| ROS2 navigation、机器人开发 | 同一组 |
| Linux kernel、Debian 软件包 | 同一组 |
| 界面设计、Figma components | 同一组 |
| Sign in to Linux、模拟本地预览 | 保留为散页 |

[实际服务和侧栏测试](../../Tests/TidyTabsServiceTests.swift)的 9 项检查覆盖匹配、私密拒绝、其他空间不受影响、入口状态、撤销与树一致性。原有 102 项受控生命周期检查通过。系统模型生成效果在本机尚未验证。该路径不使用远端模型代替。

## 复测

在应用源码目录运行。真实服务测试不用启动浏览器。

```bash
swift test --package-path Packages/CraCore --filter 'ViaTabTopicsTests|TidyTabsTests'
mkdir -p build/via-tidy/keep
CRA_TEST_KEEP="$PWD/build/via-tidy/keep" scripts/test-tidy-tabs.sh
build/via-tidy/keep/tidy-tabs-service-tests --via-live
```

[应用内场景](../../Tests/Scenarios/via-tidy-local.scenario)使用本机测试服务器和浏览器后台测试指令，打开 7 页、排除模拟登录页、检查分组标题、撤销和入口恢复。仅在启用隔离测试接口的 Via 开发构建运行。系统模型开启时的组名和数量可能不同。

```bash
env -u CRA_TIDY_FAKE_MODEL CRA_APP="$PWD/build/ViaTest.app" scripts/scenario.sh via-tidy-local
```
