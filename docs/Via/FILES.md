# Via 本地文件预览

在普通窗口按 ⌘O，可一次选择多个文件。每个文件占用独立标签。⌘R 重读文件，⌘F 查找文本或 PDF。右上角可以查看 HEX 或在访达定位。常规窗口会在本机资料目录保存文件名和恢复所需的本地路径。私密文件的应用内引用保存在内存，关闭最后一个私密窗口时释放。系统最近项目和系统级缓存另计。

## 三维预览

PCD、PLY、STL 和 OBJ 读取成功后显示三维视图。拖动旋转，滚轮或触控板捏合缩放，双击还原。悬停在顶部统计数字上查看 XYZ 原始跨度。右上角可切换到结构摘要，OBJ 切换到文本源码。

| 输入 | 预览内容与限制 |
|---|---|
| [PCD](https://pointclouds.org/documentation/tutorials/pcd_file_format.html) | ASCII、小端二进制、LZF 压缩二进制。按字段名提取 XYZ，跳过非有限坐标，大型二进制点云等间距抽样至最多 300,000 个点。着色按高度生成，未还原相机颜色 |
| [PLY](https://paulbourke.net/dataformats/ply/) | ASCII、大小端二进制。读取顶点和面，没有面的数据按点云显示。需提供 x、y、z 标量属性 |
| [STL](https://www.loc.gov/preservation/digital/formats/fdd/fdd000505.shtml) | ASCII 和二进制三角面，按顶点顺序重算法线，最多 100,000 个三角面 |
| OBJ | 顶点和面，支持负索引。未加载材质、贴图和链接的其他资源 |

三维文件和解压后的 PCD 均限制在 64 MiB。PLY 与 OBJ 最多 300,000 个顶点、200,000 个三角形。每个多边形最多 64 个顶点，采用扇形三角化，凹多边形可能失真。超出范围或读取失败时保留现有摘要、源码或 HEX。当前渲染器使用 SceneKit，输入为校验后的坐标与索引，居中并保持比例缩放，不直接导入外部场景。点云抽样后统计显示的是渲染点数。

## 机器人与开发文件

- ROS 2 的 DB3 仅读取主文件前 4,096 条消息的时间戳和话题编号，至多列出前 64 个话题。频率按各话题样本间隔估算，不含尚未合并的 WAL。没有采样跨度时不显示 Hz。
- MCAP 查看可用统计和通道表，缺少索引时有界读取顶层记录。ROS 1 BAG 查看连接索引。均未实现消息回放。
- 打开 ROS 的 .msg、.srv 和 .action 文件，按 Message、Request / Response 或 Goal / Result / Feedback 显示字段、类型、常量、默认值和注释。右上角可以切换源码。分段不符、无法识别的声明、超过 64 KiB 或 1,024 个字段时回到文本预览。预览不会加载 ROS 包或运行代码，也不验证类型是否存在。
- PGM 支持 P2、P5 灰度图，覆盖 8 位和 16 位。URDF、launch.py、YAML、CMake、脚本和配置按文本查看。ELF 展示文件头中的位宽、字节序、架构、类型、入口地址和程序头、节头计数，扩展计数只标注状态。ZIP、TAR 等通过系统 bsdtar 有界列目录。
- PDF 经 PDFKit 展示，Office 依赖系统 Quick Look。视频优先使用 AVKit，部分不受支持的编码经本机 FFmpeg 离线转为临时文件。文本预览最多读取前 2 MiB，HEX 最多读取前 8 KiB。

## 分隔文本表格

CSV 根据首行未加引号的分隔符自动识别逗号、分号、制表符或竖线，也支持首行 `sep=;` 等显式设置。TSV 固定按制表符分列，PSV 固定按竖线分列。首行是表头，双引号内可换行，用两个连续双引号表示一个双引号。公式与 HTML 仅显示原文。

在顶部输入文字可以筛选包含该文字的行。连续点击列标题依次切换升序、降序、原始顺序。数值列按数值排序，空值排在末尾。点“还原”可同时清除筛选和排序。以上操作只影响当前视图，不改动原文件。预览最多显示 3,000 行（含表头）、每行 512 列、总计 30,000 个单元格，受 2 MiB 文本读取上限约束。

## HTML

用 ⌘O 或访达打开 .html、.htm、.shtml 或 .shtm。页面占满标签页的内容区，支持内联样式、脚本、按钮、滑块、SVG、Canvas 和页内目录。可用 Via 的后退、前进按钮返回刚才阅读的章节。文件超过 2 MiB 时，静态视图只显示前 2 MiB 中可安全显示的内容，不执行截断的脚本。

预览使用独立、非持久的 WebKit 视图。页面没有本地目录权限、网页账号或原生消息接口。脚本、样式和图片等依赖应嵌入文件，不加载相邻文件或远程资源。外部跳转、表单提交、弹窗和文件选择均禁用。需要访问服务器的应用请在开发环境中运行。

后台标签沿用 Via 的标签休眠设置。默认均衡模式下，连续隐藏约一小时的 HTML 页面会释放 WebView。显示中的页面和编辑过文字的表单会保留。返回时从磁盘重新载入并尝试恢复纵向阅读位置，动画进度、脚本变量和页内导航历史会重置。

## Markdown

公式支持 `$…$`、`\(…\)`、`$$…$$`、`\[…\]`、常见独立公式环境和 `math`、`latex`、`tex` 围栏。行内代码、普通代码围栏和转义的美元符号保持原样。表格含竖线时请写成 `\vert`。公式在 [KaTeX](https://katex.org/docs/supported.html) 支持的范围内排版，单式最多 8,192 个字符，并限制全页输入、宏展开和输出。无法解析的公式保留原文。

使用 `mermaid` 围栏绘制图表，也兼容 `mermeid`。点击图下的“查看源码”可展开原文。[Mermaid](https://mermaid.js.org/config/usage.html) 在本地 Worker 中逐张绘制，页面只接收图像。预览不执行图表链接或回调，不接受文档设置渲染器配置。单图限 32 Ki 字符、4 秒，全页限 32 张和 128 Ki 字符。配置指令、超限或错误的图会保留源码，其余图仍可继续绘制。

首次构建 Via 时，[打包脚本](../../scripts/via-markdown-assets.py)下载固定版本的发布包并验证 SHA-512。以后可复用本地缓存。渲染器、字体和许可随应用打包。预览无需联网。

右上角“大纲”列出前 256 个标题，支持六级缩进。点击文内锚点可跳转，同名标题依序追加 -1、-2 等后缀。代码块默认展开，点顶部语言名称可收起。引用首行单独写 `[!NOTE]`、`[!TIP]`、`[!IMPORTANT]`、`[!WARNING]` 或 `[!CAUTION]` 可显示提示块。继续支持代码高亮、表格、任务列表、相对路径插图和源码切换。

点击相对文件链接时，Via 显示完整目标路径，确认后在当前 Space 打开新标签。确认时重新核对窗口、Space 和路径。仅支持当前文件目录及其子目录内的普通文件。隐藏文件、符号链接、别名、绝对路径、父目录穿越和网络地址不会作为相对链接打开。请用 ⌘O 单独选择其他文件。文档里的 HTML 和脚本不会执行。未实现跨文件锚点定位。

## 复测

以下命令在仓库根目录运行。只生成合成数据。测试中的 jsdom 是开发依赖，不会被打包到 Via。

```bash
work="$(mktemp -d)"
swift test --package-path Packages/CraCore --scratch-path "$work/core" --jobs 3 --filter ViaROSInterfaceTests
python3 Tests/ViaFileFixtures.py "$work/samples"
swiftc -swift-version 5 -parse-as-library \
    Sources/Cra/Services/{MiaDeveloperFile,MiaDocument,MiaLocalFormats,ViaGeometry,ViaDocumentLink}.swift \
    Tests/ViaFilePreviewTests.swift -o "$work/preview"
"$work/preview" "$work/samples"
npm install --prefix "$work" --ignore-scripts --no-fund --no-audit --no-save jsdom@31.3.0 katex@0.19.1
NODE_PATH="$work/node_modules" node Tests/ViaMarkdownTests.js
NODE_PATH="$work/node_modules" node Tests/ViaMathTests.js
# 使用已签名的独立 ViaTest 实测打包后的 WebKit 预览
python3 -IBu scripts/via-markdown-tests.py
swiftc -swift-version 5 -parse-as-library Sources/Cra/UI/Files/ViaHTMLPreview.swift \
    Tests/ViaHTMLPreviewTests.swift -o "$work/html"
"$work/html"
python3 -IBu scripts/via-html-tests.py
```

独立测试覆盖 9 组几何格式、截断和异常输入、路径边界、频率估计、ELF 大小端、ROS 接口分段及回退、表格引号与边界、排序筛选、中文锚点、重复标题、提示块、代码折叠和外链过滤。生成的室内扫描读取了 15,503 个点，巡检小车读取了 208 个顶点和 376 个三角形。

在 ViaTest 前台打开“巡检说明.md”，取消打开后没有新增标签，分别确认两处链接后显示对应三维视图。首次大幅滚动跳到了缩放上限。调整单次变化幅度并关闭惯性续滚后，复测同一输入可以保留完整点云。双击还原可用。网格加入环境光后，拖动旋转到背光面仍可分辨轮廓。
