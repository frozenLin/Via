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
- PGM 支持 P2、P5 灰度图，覆盖 8 位和 16 位。URDF、launch.py、YAML、srv、msg、CMake、脚本和配置按文本查看。ELF 仅展示文件头，ZIP、TAR 等通过系统 bsdtar 有界列目录。
- PDF 经 PDFKit 展示，Office 依赖系统 Quick Look。视频优先使用 AVKit，部分不受支持的编码经本机 FFmpeg 离线转为临时文件。文本预览最多读取前 2 MiB，HEX 最多读取前 8 KiB。

## Markdown

右上角“大纲”列出前 256 个标题，支持六级缩进。点击文内锚点可跳转，同名标题依序追加 -1、-2 等后缀。继续支持代码高亮、表格、任务列表、相对路径插图和源码切换。

点击相对文件链接时，Via 显示完整目标路径，确认后在当前 Space 打开新标签。确认时重新核对窗口、Space 和路径。仅支持当前文件目录及其子目录内的普通文件。隐藏文件、符号链接、别名、绝对路径、父目录穿越和网络地址不会作为相对链接打开。请用 ⌘O 单独选择其他文件。文档里的 HTML 和脚本不会执行。未实现跨文件锚点定位。

## 复测

以下命令在仓库根目录运行。只生成合成数据。测试中的 jsdom 是开发依赖，不会被打包到 Via。

```bash
work="$(mktemp -d)"
python3 Tests/ViaFileFixtures.py "$work/samples"
swiftc -swift-version 5 -parse-as-library \
    Sources/Cra/Services/{MiaDeveloperFile,MiaDocument,MiaLocalFormats,ViaGeometry,ViaDocumentLink}.swift \
    Tests/ViaFilePreviewTests.swift -o "$work/preview"
"$work/preview" "$work/samples"
npm install --prefix "$work" --ignore-scripts --no-fund --no-audit --no-save jsdom@26.1.0
NODE_PATH="$work/node_modules" node Tests/ViaMarkdownTests.js
```

本机独立测试覆盖 9 组几何格式、截断和异常输入、路径边界、频率估计、中文锚点、重复标题和外链过滤。生成的室内扫描读取了 15,503 个点，巡检小车读取了 208 个顶点和 376 个三角形。

在 ViaTest 前台打开“巡检说明.md”，取消打开后没有新增标签，分别确认两处链接后显示对应三维视图。首次大幅滚动跳到了缩放上限。调整单次变化幅度并关闭惯性续滚后，复测同一输入可以保留完整点云。双击还原可用。网格加入环境光后，拖动旋转到背光面仍可分辨轮廓。
