# Via 本机智能标签整理

## 使用

1. 在设置的 AI / Max 面板打开 **Tidy Tabs**。默认开启。单独的 Tidy Tabs 开关在 Apple 智能未开启时仍可用。
2. 在同一普通 Space 的 Today 留至少 6 个标签，已有分组里的标签也计数。鼠标移到 Today 上方的分隔线，点击扫帚图标 **Tidy**。只有尚未整理过的散页存在时才显示。
3. 也可从「Via → 智能整理当前空间…」进入。预览中每组标明「新建」或「加入」，下方列出本轮匹配的标签。取消勾选不想移动的分组，确认按钮会显示移动总数。按 Esc 或「取消」不改变顺序。
4. 确认后在侧栏按 **⌘Z** 撤销。如果生成期间又切换了空间、Profile 或重命名了已有组，旧建议不会继续应用。

### 可选的本机 Qwen

安装了 Via 支持的本机 Qwen 模型后，Via 菜单还会显示「用本机 Qwen 整理…」。点击才启动，适合需要跨网站理解项目上下文的标签。生成时再点一次可取消。预览会注明实际采用的方法。模型不可用或答案未通过检查时，会尝试系统模型或离线规则。没有合适分组时标签保持原位。

[本地推理](../../Sources/Cra/Services/ViaLocalChat.swift)复用 Chat 的隔离运行方式，优先用 4B，再选 8B。每次使用独立会话。输入是序号与截短的标题，排除主机名回填、登录等敏感候选。每次最多 24 条，编码后的列表不超过 2048 字节。不会附加 Chat 历史、现有分组名或页面正文。[校验](../../Packages/CraCore/Sources/CraCore/ViaTidyModel.swift)拒绝越界、重复分配、含可疑字符的组名以及不足两页的模型组。仍请核对预览。

## 本地处理

- [服务](../../Sources/Cra/Services/TidyTabsService.swift)只处理当前普通 Space 的 Today 顶层散页。固定页、其他 Space、私密窗口、分屏子页和已分组的标签不会作为新候选项。处理结束前重新核对标签，导航或跨空间移动导致候选变化时放弃本次应用。
- 用 HTTP(S) 的主机名和标签标题做候选。排除非网页、本地文件、带登录凭据的地址，以及命中登录、支付、验证码、邮件地址等特征的页面。过滤只是一层防误操作，无法判断所有标题的敏感性。不要把机密写在标签标题里。
- 默认入口首选 Mac 可用的 [Foundation Models](../../Sources/Cra/Services/TidyTabsModel.swift) 设备端模型。提示中每页仅有一个序号和截短的标题，空标题可回退到主机名。不会读取正文、密码或 Cookie。此功能没有远端模型、云端搜索或上传路径。
- 模型不可用、生成失败或没有给出可用分组时，使用[离线规则](../../Packages/CraCore/Sources/CraCore/ViaTabTopics.swift)。按标题的中英文主题词和网站匹配，覆盖 ROS/机器人、Linux、机器学习、开发、基础设施、设计、论文、旅行、购物、影音、日程。支持 ROS2导航、colcon 编译、Ubuntu驱动等中英混排。若同一主题对应多个同名或别名分组，保留原位。对未命中的页面，优先使用相同的明确主机名，跳过本机地址及常见搜索站。离线模式的单个标签仅在可以加入已有组时移动。它无法推断所有项目上下文。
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


## 验证交互

在已签名、与当前源码一致的 ViaTest 上运行。默认整理预览的确定性场景适用于未启用 Apple 智能的 Mac。已安装支持的 Qwen 模型时可加参数检查实际推理是否返回可审阅的分组。

```sh
python3 -IB scripts/via-profile-tests.py
python3 -IB scripts/via-tidy-review-tests.py --qwen
```

## Review groups before moving tabs

Use **Via → 智能整理当前空间…** or the broom above Today. Review the proposed groups and uncheck any you want to skip. Cancel leaves the sidebar untouched. Use ⌘Z to undo. For semantic grouping across sites, **用本机 Qwen 整理…** uses a supported local Qwen installation on request. When unavailable, Via can fall back to Apple's on-device model or local rules. The preview identifies the provider that produced the suggestions.
