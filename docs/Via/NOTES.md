# Via 本地笔记

在普通浏览器窗口选择 Via 菜单中的「空间与分屏笔记…」。单页默认打开当前 Space 的笔记。在分屏中，任一窗格都能打开同一篇分屏笔记。左侧可在空间笔记和已保存的分屏笔记之间切换，输入关键词可搜索本空间的标题及正文。解除分屏后，原笔记仍留在列表里。

## 编辑和预览

- 第一行用作列表标题。支持 Markdown 标题、强调、列表、引用和代码块，链接和图片只显示文字。预览使用系统原生文本，不启动网页或读取链接目标。
- 停止输入约 350 毫秒后自动保存。切换笔记、点「完成」或按 Esc 会立即尝试保存。清空全部文字会删除该篇记录。当前空间和当前分屏始终提供空白入口。
- 如另一窗口已修改同一篇，Via 会保留磁盘上的版本并提示冲突。先手动复制需要保留的草稿，再放弃该次修改重新打开。保存失败时请勿强制退出。异常退出可能丢失未写入的改动。
- 一篇正文最多 128 KiB，以 UTF-8 计。一个空间的 JSON 文件最多 4 MiB，包含格式开销。

## 资料边界

每个 Profile 下的每个 Space 单独保存，分屏使用分屏组的内部 ID。不会自动收集网页地址、标题或正文。切换到其他浏览器窗口时，原窗口尝试保存并关闭面板。私密窗口和空白专用窗口不能打开笔记。网页、聊天模型和本地 Agent 协议没有笔记读写接口。

笔记以明文 JSON 保存在 Via 私有资料目录，文件名以 `via-notes-` 开头。目录权限为 `0700`，文件权限为 `0600`。使用同一个 macOS 账号且有文件访问权限的程序仍可能读取笔记。请勿在笔记中保存密码、密钥或恢复码。整机迁移或灾难恢复请参考[加密备份与恢复](RECOVERY.md)。

文件异常、权限过宽、符号链接、硬链接、未知格式或范围不匹配都会阻止加载。变更 Space 所属 Profile 或删除 Space 后，旧范围的文件不会自动转移或删除。当前不支持跨空间检索、多人协作、自动写入其他窗格或云同步。

## 独立验证

以下命令在 macOS 仓库根目录执行，仅生成临时合成资料。第一组覆盖访问范围、存储、搜索、冲突和原生预览。第二组使用正式归档代码验证加密备份、演练、恢复和回滚。

```sh
work="$(mktemp -d)"
swift test --package-path Packages/CraCore --scratch-path "$work/core" --jobs 3 --filter ViaNotesTests

xcrun swiftc -parse-as-library -D VIA_RECOVERY_TESTS \
  scripts/via-recovery.swift scripts/via-notes-tests.swift \
  Packages/CraCore/Sources/CraCore/DataFolderPath.swift \
  Packages/CraCore/Sources/CraCore/ViaNotes.swift -o "$work/notes-recovery"
"$work/notes-recovery"
```
