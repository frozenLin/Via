# Via 本地 Agent

Via 启动时不监听本接口。一次配对只给一个连接授权，最长 15 分钟，退出后不会自动恢复。开启此接口不会启用上游的通用浏览器控制服务。

P3 会在系统休眠、显示器休眠或 macOS 登录会话转为非活动状态时撤销连接。恢复使用时需重新配对。

## 配对

1. 打开要授权的普通窗口和 Space。在 Via 菜单中选择本地 Agent 配对或撤销。私密窗口与独立空白窗口不能配对。
2. 在 60 秒内从仓库根目录运行 `scripts/via-agent`。若为隔离测试目录，在命令后加 `--socket "$DATA/via-agent.sock"`。客户端把一次性配对码写到标准错误。
3. 核对终端与 Via 窗口的六位数字、Space 名称和 Profile。只在数字相同且连接由自己发起时允许。未使用下方复选框时，仅允许当前 Space 和其中的网页标签。历史和书签各自需要单独勾选，授权范围是整个 Profile，会包含该身份下其他 Space 的记录。
4. 输入下列 JSON，每次一行。响应也为单行 JSON。再次选择浏览器的配对菜单即可断开。关闭客户端、切换当前窗口或 Space、身份失效、授权到期也会终止连接。正在等待整理确认时可以直接选“断开授权”。

```json
{"op":"spaces"}
{"op":"tabs","query":"example.org"}
{"op":"history"}
{"op":"bookmarks","query":"example"}
```

| 方法 | 返回或作用 |
|---|---|
| spaces | 已授权的一个 Space 名称。其他 Space 的名称及总数不返回 |
| tabs | 当前 Space 的 Today 和固定页的站点、标签 ID、可否整理，以及本次查询的 revision。排除共享收藏、独立容器和本地文件 |
| history | 仅返回能确定归属到授权 Profile 的已访问站点，最近的在前。无身份或多身份的旧记录跳过 |
| bookmarks | 该身份的收藏、固定页及本地 Chromium Bookmarks 中的个人书签。共享收藏按容器去重，跳过侧栏镜像（`cra.sidebar`），保留人工添加的同址书签。只读最多 8 MiB 的普通书签文件，未写入磁盘的改动可能滞后 |
| propose | 对上次 tabs 中的 2 到 12 个 loose 标签请求新建一个 Today 分组。无直接提交、删除、跨 Space 移动或确认方法 |

只返回 HTTP 和 HTTPS 的协议、主机与端口。站点本身仍可能含有敏感的内部域名或标识。带用户名或密码的链接跳过。标签标题只用于浏览器内核对，不发给客户端。任何查询都不读取页面内容、表单、Cookie、密码、截图、文件原文或完整路径。可选 query 仅匹配站点，不区分大小写，每次最多返回 120 项。没有跨身份搜索索引或查询原文日志。只对可信客户端授权，Via 无法阻止已授权客户端转发收到的数据。

## 提议整理

从同一连接最近一次 tabs 的结果复制 revision 和两个或更多 loose 为 true 的 id，替换下列占位值。

```json
{"op":"propose","revision":"最新查询返回的 UUID","name":"项目资料","tabs":["标签 UUID 一","标签 UUID 二"]}
```

浏览器显示 Space、新组名、各标签站点和标题。确认按钮仅在浏览器中可用，默认操作是拒绝。60 秒内确认后仍会再次比对身份、标签内容、顺序和授权。失败、拒绝、再次查询 tabs 或过期均使旧 revision 失效。确认后保留原相对顺序，可按 ⌘Z 撤销。连续两次提案间隔至少 3 秒。

## 本地 MCP 客户端

将宿主的命令设为本仓库的 `scripts/via-agent` 绝对路径，参数为 `["--mcp"]`。使用 [MCP stdio](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports)，只适配上表五个 [tools](https://modelcontextprotocol.io/specification/2025-11-25/server/tools)。初始化和列举工具不打开浏览器连接。真正调用时再配对。若宿主看不到标准错误中的配对码，请拒绝该次请求，在能核对配对码的客户端使用。

本机连接使用资料目录内独立的 Unix 域套接字 via-agent.sock，限定同一系统用户和 0600 权限。不启动 HTTP 服务，不保存访问令牌。配对码供双方核对，不是抵御已控制本机账号的软件的安全边界。

## 验收

```bash
swift test --package-path Packages/CraCore --filter ViaAgentTests
/usr/bin/python3 scripts/via-agent-tests.py -v
scripts/via-agent --probe
```

前两项分别测试策略和模拟对端的真实命令行客户端。第三项需要 Via 主动开启配对，检查四类查询的授权和危险操作拒绝，只打印计数。隔离的合成 Space 若已有两个未分组的普通网页标签，可改用 `--probe --propose`，在浏览器中拒绝或同意一次分组并测试旧提案重放。选择同意会实际移动两个标签，按 ⌘Z 恢复。
