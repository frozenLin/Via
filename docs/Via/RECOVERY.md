# Via 本机恢复

适用于同一 Mac、同一登录用户和原来的 Via 钥匙串项目仍然可用的情形。需要已安装 Xcode 工具链的 macOS。在仓库根目录运行 [恢复工具](../../scripts/via-recovery)。先用 `scripts/via-recovery selftest` 验证系统支持。自测只在临时目录生成合成资料。

## 备份与演练

1. 完全退出 Via。运行 `scripts/via-recovery backup`。在本机终端两次输入至少 16 个字符的独立随机口令，另行妥善保管。工具不接收命令行口令，也不会将口令保存到钥匙串。
2. 记下输出的快照 ID。运行 `scripts/via-recovery list` 可查看时间、ID 和大小。按需将 `~/Library/Application Support/Via Recovery/` 中已验证的 `.aea` 文件另存到个人控制的离线介质。只保存在原盘的快照不能防止磁盘损坏。
3. 以实际 ID 替换 `ID`，运行 `scripts/via-recovery verify ID`。该命令完整读取加密归档，不写出明文文件。
4. 运行 `scripts/via-recovery drill ID`。工具在独立的私有目录展开资料，检查归档、目录结构和绑定文件，随后移除临时目录。演练不打开真实资料，也不验证网站会话、钥匙串是否可用或 SQLite 的应用层一致性。

## 恢复与回滚

完全退出 Via，确认已有副本和足够空间存放展开的资料与恢复前的加密快照。若从离线介质取回归档，将可信的原始文件按原名放回上述目录，目录仅供当前用户访问，权限为 `0700`，归档为 `0600`。先完成校验和演练。

- `scripts/via-recovery restore ID` 会请求口令和明确输入 `restore`。工具先解密至私有临时目录。若 Via 目录存在，必须能取得 Via 同款排他锁且绑定相同。工具先用同一备份口令为原资料生成加密快照，重新读取确认，打印回滚 ID 后才原子交换目录。原有目录完全缺失时使用独占重命名，不会生成回滚 ID。若绑定文件损坏或不匹配，保留原件，停止操作，不要重置或移植绑定。
- 启动 Via，核对工作区、书签和所需的登录状态。若需撤回，退出 Via，运行 `scripts/via-recovery rollback ID`，使用上一步输出的**回滚 ID**，按提示确认。回滚采用相同的恢复与保护流程。
- 在验证新状态前请保留备份。意外中断、磁盘写入或清理失败后，先检查 `Via Recovery` 中的 `.staging` 目录。它可能含有展开的资料或交换前的原目录，禁止上传或共享。仅复制已验证的 `.aea` 归档，避免把整个目录同步到云端。

## 范围与限制

归档覆盖 Via 应用支持目录内的常规文件和子目录，包含 Chromium 现有数据库。跳过指定的浏览器诊断日志、临时套接字与进程锁。遇到其他符号链接、硬链接、特殊文件或所有权异常会中止。恢复后文件和目录分别使用 `0600` 与 `0700`，不还原可执行位、扩展属性、原始时间戳与 ACL。资料目录外的文档、系统偏好、外部扩展、系统 Passkeys 和钥匙串密钥不在归档内。

工具使用 Apple 的 [Apple Encrypted Archive](https://developer.apple.com/documentation/applearchive/encrypting-and-decrypting-a-string) 和 [scrypt 口令模式](https://developer.apple.com/documentation/applearchive/archiveencryptioncontext/setpassword%28_%3A%29)。完整性检查依赖系统加密归档。口令丢失无法由 Via 找回。解密归档所需的口令与 Chromium 数据库依赖的钥匙串密钥相互独立。密钥丢失后，仅凭快照无法恢复保存的密码或原始登录状态。不要让 Via 成为重要账号的唯一恢复途径。
