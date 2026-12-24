# Via 标签整理

**AI 关闭时也能整理。** 默认使用本机规则。可以在「Via → AI 与聊天设置…」单独开关「允许整理标签」。Via 不会在后台自动移动标签。

## 预览和撤销

1. 在同一普通空间的 Today 中保留至少 6 个标签。已有分组中的标签也计入总数。需要至少一个尚未处理的散页。
2. 打开「Via → 按规则整理当前空间…」，或将鼠标移到 Today 上方的分隔线，点击扫帚图标 **Tidy**。选用本机 AI 后，菜单显示「智能整理当前空间…」。
3. 核对预览中的处理方式和分组。每组标明「新建」或「加入」，下方列出本轮匹配的标签。取消勾选不想移动的分组。确认按钮会显示移动数量。按 Esc 或「取消」会保留原顺序。
4. 确认后在侧栏按 **⌘Z** 撤销。建议过期时请重新整理。处理过程中切换空间或 Profile，或标签和分组发生变化，都可能使原建议失效。

## 挑选整理方式

[AI 与聊天设置](CHAT.md)决定额外可选的入口。普通扫帚操作不会向自定义 API 发送标题。

| 模式 | 整理方式 |
|---|---|
| 关闭、ChatGPT 或 Gemini | 使用本机主题规则。网页聊天入口不会接收标签列表 |
| 本机 | 普通整理优先尝试可用的 Apple 设备端模型。已安装兼容模型时，也可以单独点「Via → 用本机 Qwen 整理…」 |
| API | 普通整理仍使用本机规则。只有另行开启「允许选择 API 整理，每次发送标题前都询问」，才显示「Via → 用自定义 API 整理…」 |

**使用 API 时有两次选择。** 第一次查看接收方域名和实际要发送的短标题。点「发送本次标题」后，服务商才会收到这一批标题与序号。第二次查看整理建议，选择要移动的组。取消第二次预览不会收回已经发给服务商的内容。请在第一次确认前检查标题中是否含有项目名、个人信息或其他机密。

[本机 Qwen](../../Sources/Cra/Services/ViaLocalChat.swift)使用独立临时会话，优先选择已安装的 4B，其次为 8B。Qwen 与自定义 API 共用[输入和结果校验](../../Packages/CraCore/Sources/CraCore/ViaTidyModel.swift)。每批最多 24 个短标题，编码后的列表不超过 2048 字节。不会附加网址字段、网页正文、已有组名或对话历史。模型结果含越界序号、重复分配、不合规组名或单页组时会被拒绝。

模型不可用或未给出可用答案时，本机模式可退回系统设备端模型或本机规则，API 模式可退回本机规则。取消发送会结束该次操作。没有合适分组时标签保持原位。

## 范围与隐私

- [整理服务](../../Sources/Cra/Services/TidyTabsService.swift)只处理当前普通空间 Today 的顶层散页。固定页、其他空间、私密窗口、分屏子页和已分组标签不会作为新候选项。
- 本机先按 HTTP(S) 网页的主机名和标题筛选，排除本地文件、带登录凭据的地址，以及命中登录、支付、验证码、邮箱等特征的页面。过滤无法识别所有敏感标题。每轮最多检查 60 个候选，模型上下文容量可能进一步缩小批次。
- [Apple 设备端模型](../../Sources/Cra/Services/TidyTabsModel.swift)使用序号和截短的标题，空标题可回退到主机名。Qwen 和自定义 API 会跳过这种主机名回填。
- [离线规则](../../Packages/CraCore/Sources/CraCore/ViaTabTopics.swift)按中英文主题词和网站匹配，支持 ROS2导航、colcon 编译、Ubuntu驱动等中英混排。若同一主题对应多个同名或别名分组，保留原位。未命中主题时尝试相同的明确主机名，跳过本机地址及常见搜索站。单页仅在能加入已有组时移动。
- 分组名称与结果会保存在本机侧栏资料中。本地 Agent 的整理授权[单独管理](AGENT.md)。

## 历史规则验收

早期版本的隔离测试使用合成标签，设备端模型不可用时有 6 个页面按以下方式配对，其余 2 个保持原位。

| 合成标题 | 结果 |
|---|---|
| ROS2 navigation、机器人开发 | 同一组 |
| Linux kernel、Debian 软件包 | 同一组 |
| 界面设计、Figma components | 同一组 |
| Sign in to Linux、模拟本地预览 | 保留为散页 |

[实际服务和侧栏测试](../../Tests/TidyTabsServiceTests.swift)的 9 项检查覆盖匹配、私密拒绝、其他空间不受影响、入口状态、撤销与树一致性。原有 102 项受控生命周期检查通过。该测试只用于核对本机规则和侧栏状态。

## 复测

在应用源码目录运行。真实服务测试不用启动浏览器。

```bash
swift test --package-path Packages/CraCore --filter 'ViaTabTopicsTests|TidyTabsTests'
mkdir -p build/via-tidy/keep
CRA_TEST_KEEP="$PWD/build/via-tidy/keep" scripts/test-tidy-tabs.sh
build/via-tidy/keep/tidy-tabs-service-tests --via-live
```

[应用内场景](../../Tests/Scenarios/via-tidy-local.scenario)使用本机测试服务器和浏览器后台测试指令，打开 7 页、排除模拟登录页、检查分组标题、撤销和入口恢复。仅在启用隔离测试接口的 Via 开发构建运行。

```bash
env -u CRA_TIDY_FAKE_MODEL CRA_APP="$PWD/build/ViaTest.app" scripts/scenario.sh via-tidy-local
```

## 验证交互

已签名且与当前源码一致的 ViaTest 可在隔离资料中检查分组预览、取消和撤销。仅在已安装兼容模型时加上 `--qwen`，检查实际本机推理。模拟 API 测试无需个人凭据。

```sh
python3 -IB scripts/via-tidy-review-tests.py
python3 -IB scripts/via-tidy-review-tests.py --qwen
scripts/test-via-ai-provider.sh
```

## Review groups before moving tabs

AI starts off. Use the broom above Today to group tabs with local rules. Review the proposed groups and uncheck any you want to skip. Cancel leaves the sidebar untouched. Use ⌘Z to undo.

On-device mode offers Apple’s on-device model and an optional local Qwen action. API grouping requires separate opt-in and approval of the receiver and the short titles for each request. Cancelling the subsequent grouping preview cannot recall titles already sent.
