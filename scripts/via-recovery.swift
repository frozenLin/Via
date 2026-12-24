import AppleArchive
import Darwin
import Foundation
import System
import Security

enum RecoveryFailure: String, Error {
    case busy = "请完全退出 Via 和其他恢复工具后重试。"
    case unsafe = "目录、权限、文件或绑定检查未通过。保留原件，请检查链接和目录归属。"
    case invalid = "无法验证备份。请检查口令与归档完整性。"
    case foreign = "备份与当前资料的钥匙串绑定不同，已停止替换。"
    case io = "读写失败。请检查可用空间、权限和文件系统，保留已有快照。"
    case cancelled = "已取消。请在本机终端输入匹配的独立口令。"
    case keychain = "未能保存并读回独立的本机钥匙串口令，已停止备份。"
    case usage = "用法：via-recovery backup | backup-keychain | list | verify ID | drill ID | restore ID | rollback ID | selftest"
}

/// All opens use the directory descriptor. Never follow a link, including in an intermediate component.
private final class Handle {
    let fd: Int32
    let info: stat

    init(_ name: String, in parent: Int32 = AT_FDCWD, directory: Bool = false, create: Bool = false) throws {
        let flags = O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK | (directory ? O_DIRECTORY : 0)
        let file = openat(parent, name, flags | (create ? O_RDWR | O_CREAT | O_EXCL : O_RDONLY), 0o600)
        guard file >= 0 else { throw create ? RecoveryFailure.io : .unsafe }
        var status = stat()
        guard fstat(file, &status) == 0, status.st_uid == geteuid(),
              status.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG),
              directory || status.st_nlink == 1 else {
            close(file)
            throw RecoveryFailure.unsafe
        }
        fd = file
        info = status
    }

    deinit { close(fd) }

    func lock() throws {
        guard info.st_mode & 0o7777 == 0o700 else { throw RecoveryFailure.unsafe }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw RecoveryFailure.busy }
    }

    func check(_ name: String, in parent: Handle) throws {
        var current = stat()
        guard fstatat(parent.fd, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
              current.st_dev == info.st_dev, current.st_ino == info.st_ino else { throw RecoveryFailure.unsafe }
    }

    func names() throws -> [String] {
        let copy = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard copy >= 0 else { throw RecoveryFailure.io }
        guard let directory = fdopendir(copy) else { close(copy); throw RecoveryFailure.io }
        defer { closedir(directory) }
        var result = [String]()
        while true {
            errno = 0
            guard let next = readdir(directory) else {
                guard errno == 0 else { throw RecoveryFailure.io }
                return result
            }
            let length = Int(next.pointee.d_namlen)
            guard let name = withUnsafeBytes(of: next.pointee.d_name, { String(bytes: $0.prefix(length), encoding: .utf8) })
            else { throw RecoveryFailure.unsafe }
            if name != "." && name != ".." { result.append(name) }
        }
    }

    func binding() throws -> Data {
        let seal = try Handle("via-storage-v1", in: fd)
        var bytes = Data(count: 32)
        guard seal.info.st_mode & 0o7777 == 0o600, seal.info.st_size == 32,
              bytes.withUnsafeMutableBytes({ pread(seal.fd, $0.baseAddress, $0.count, 0) }) == 32 else {
            throw RecoveryFailure.unsafe
        }
        return bytes
    }
}

struct RecoveryStats: Equatable {
    var files = 0
    var bytes: UInt64 = 0
}

private enum Snapshot {
    static let profile = ArchiveEncryptionContext.Profile.hkdf_sha256_aesctr_hmac__scrypt__none
    static let label = Data("com.leyontech.via.recovery/1".utf8)
    static let typeKey = ArchiveHeader.FieldKey("TYP")
    static let pathKey = ArchiveHeader.FieldKey("PAT")
    static let dataKey = ArchiveHeader.FieldKey("DAT")
    static let folder = UInt64(ArchiveHeader.EntryType.directory.rawValue)
    static let file = UInt64(ArchiveHeader.EntryType.regularFile.rawValue)
    static let transient: Set<String> = [
        "cra.log", "cra.previous.log", "chromium.log", "chromium.previous.log",
        "via-agent.sock", "via-agent.sock.lock", "mcp.sock", "mcp.sock.lock",
        "Chromium/SingletonCookie", "Chromium/SingletonSocket", "Chromium/SingletonLock",
        "Chromium/RunningChromeVersion"
    ]

    // AEA owns key derivation, compression, encryption and authentication. No unencrypted archive on disk.
    static func encode(_ source: Handle, to destination: Handle, password: String) throws {
        let context = ArchiveEncryptionContext(profile: profile, compressionAlgorithm: .lzfse)
        context.authData = label
        try context.setPassword(password)
        try ArchiveByteStream.withFileStream(fd: FileDescriptor(rawValue: destination.fd), automaticClose: false) { disk in
            guard let stream = ArchiveByteStream.encryptionStream(writingTo: disk, encryptionContext: context, threadCount: 2)
            else { throw RecoveryFailure.io }
            var buffer = [UInt8](repeating: 0, count: 1 << 20)
            try ArchiveStream.withEncodeStream(writingTo: stream) { archive in
                func visit(_ dir: Handle, prefix: String) throws {
                    for name in try dir.names() {
                        let path = prefix + name
                        if transient.contains(path) { continue }
                        var info = stat()
                        guard fstatat(dir.fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                              [S_IFREG, S_IFDIR].contains(info.st_mode & S_IFMT),
                              info.st_dev == source.info.st_dev else { throw RecoveryFailure.unsafe }
                        let isDir = info.st_mode & S_IFMT == S_IFDIR
                        let entry = try Handle(name, in: dir.fd, directory: isDir)
                        guard info.st_ino == entry.info.st_ino && info.st_dev == entry.info.st_dev else { throw RecoveryFailure.unsafe }
                        let header = ArchiveHeader()
                        header.append(.uint(key: typeKey, value: isDir ? folder : file))
                        header.append(.string(key: pathKey, value: path))
                        if !isDir { header.append(.blob(key: dataKey, size: UInt64(info.st_size))) }
                        try archive.writeHeader(header)
                        if isDir {
                            try visit(entry, prefix: path + "/")
                        } else {
                            try buffer.withUnsafeMutableBytes { bytes in
                                var left = Int(info.st_size)
                                while left > 0 {
                                    let n = Darwin.read(entry.fd, bytes.baseAddress, min(left, bytes.count))
                                    guard n > 0 else { throw RecoveryFailure.io }
                                    try archive.writeBlob(key: dataKey, from: UnsafeRawBufferPointer(rebasing: bytes.prefix(n)))
                                    left -= n
                                }
                            }
                            var after = stat()
                            guard fstat(entry.fd, &after) == 0, after.st_size == info.st_size,
                                  after.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
                                  after.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec else { throw RecoveryFailure.busy }
                        }
                    }
                }
                try visit(source, prefix: "")
            }
            try stream.close()
        }
        guard fsync(destination.fd) == 0 else { throw RecoveryFailure.io }
    }

    /// Consume every entry, even in verify-only mode. An extractor never interprets paths from the archive.
    static func decode(_ input: Handle, password: String, into stage: Handle?) throws -> RecoveryStats {
        guard input.info.st_mode & 0o7777 == 0o600 else { throw RecoveryFailure.unsafe }
        return try ArchiveByteStream.withFileStream(fd: FileDescriptor(rawValue: input.fd), automaticClose: false) { disk in
            guard let context = ArchiveEncryptionContext(from: disk), context.profile == profile, context.authData == label
            else { throw RecoveryFailure.invalid }
            try context.setPassword(password)
            guard let stream = ArchiveByteStream.decryptionStream(readingFrom: disk, encryptionContext: context, threadCount: 2)
            else { throw RecoveryFailure.invalid }
            var stats = RecoveryStats()
            var paths = Set<String>(), directories: Set<String> = [""]
            var buffer = [UInt8](repeating: 0, count: 1 << 20)
            var bound = false
            try ArchiveStream.withDecodeStream(readingFrom: stream) { archive in
                while let header = try archive.readHeader() {
                    guard case let .string(_, path)? = header.field(forKey: pathKey),
                          case let .uint(_, kind)? = header.field(forKey: typeKey),
                          !transient.contains(path), !path.utf8.contains(0), path.utf8.count < PATH_MAX,
                          paths.insert(path).inserted else { throw RecoveryFailure.invalid }
                    let parts = path.components(separatedBy: "/")
                    let parent = parts.dropLast().joined(separator: "/")
                    guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                          directories.contains(parent) else { throw RecoveryFailure.invalid }
                    if kind == folder {
                        guard header.count == 2 else { throw RecoveryFailure.invalid }
                        directories.insert(path)
                        if let stage {
                            let parentDir = try parent.isEmpty ? stage : Handle(parent, in: stage.fd, directory: true)
                            guard let name = parts.last, mkdirat(parentDir.fd, name, 0o700) == 0 else { throw RecoveryFailure.io }
                        }
                        continue
                    }
                    guard kind == file, header.count == 3, case let .blob(_, length, _)? = header.field(forKey: dataKey),
                          length <= UInt64(Int.max) - stats.bytes else { throw RecoveryFailure.invalid }
                    if path == "via-storage-v1" { bound = length == 32 }
                    let output = try stage.map { try Handle(path, in: $0.fd, create: true) }
                    try buffer.withUnsafeMutableBytes { bytes in
                        var left = Int(length)
                        while left > 0 {
                            let chunk = UnsafeMutableRawBufferPointer(rebasing: bytes.prefix(min(bytes.count, left)))
                            try archive.readBlob(key: dataKey, into: chunk)
                            if let output, Darwin.write(output.fd, chunk.baseAddress, chunk.count) != chunk.count {
                                throw RecoveryFailure.io
                            }
                            left -= chunk.count
                        }
                    }
                    if let output, fsync(output.fd) != 0 { throw RecoveryFailure.io }
                    stats.files += 1
                    stats.bytes += length
                }
            }
            try stream.close()
            guard bound, context.containerSize == input.info.st_size else { throw RecoveryFailure.invalid }
            return stats
        }
    }
}

/// The CLI supplies only the login account's Application Support. Tests use an isolated synthetic root.
final class ViaRecovery {
    private let root: Handle
    private let vault: Handle
    private let vaultURL: URL
    private let vaultName = "Via Recovery"

    init(support: URL) throws {
        root = try Handle(support.path, directory: true)
        vaultURL = support.appendingPathComponent(vaultName)
        guard mkdirat(root.fd, vaultName, 0o700) == 0 || errno == EEXIST else { throw RecoveryFailure.io }
        vault = try Handle(vaultName, in: root.fd, directory: true)
        try vault.lock()
        if try vault.names().contains(where: { $0.hasSuffix(".staging") }) {
            fputs("检测到先前中断的恢复目录，其中可能含未加密的资料。请保留现场并核查。\n", stderr)
        }
    }

    func list() throws -> [String] {
        try vault.names().compactMap { name -> String? in
            guard name.hasSuffix(".aea"), let id = UUID(uuidString: String(name.dropLast(4))) else { return nil }
            let item = try Handle(name, in: vault.fd)
            let date = Date(timeIntervalSince1970: TimeInterval(item.info.st_mtimespec.tv_sec))
            return "\(date.ISO8601Format())  \(id.uuidString)  \(item.info.st_size) B"
        }.sorted()
    }

    private func live() throws -> Handle? {
        var info = stat()
        guard fstatat(root.fd, "Via", &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return nil }
            throw RecoveryFailure.unsafe
        }
        let dir = try Handle("Via", in: root.fd, directory: true)
        try dir.lock()
        return dir
    }

    private func read(_ id: UUID, password: String, into stage: Handle? = nil) throws -> RecoveryStats {
        let file = try Handle(id.uuidString + ".aea", in: vault.fd)
        return try Snapshot.decode(file, password: password, into: stage)
    }

    func verify(_ id: UUID, password: String) throws -> RecoveryStats {
        try read(id, password: password)
    }

    private func backup(_ dir: Handle, password: String, id: UUID = UUID()) throws -> UUID {
        let seal = try dir.binding()
        let name = id.uuidString + ".partial"
        let file = try Handle(name, in: vault.fd, create: true)
        defer { unlinkat(vault.fd, name, 0) }
        try Snapshot.encode(dir, to: file, password: password)
        try file.check(name, in: vault)
        let reopened = try Handle(name, in: vault.fd)
        _ = try Snapshot.decode(reopened, password: password, into: nil)
        guard try dir.binding() == seal else { throw RecoveryFailure.unsafe }
        try dir.check("Via", in: root)
        try vault.check(vaultName, in: root)
        guard renameatx_np(vault.fd, name, vault.fd, id.uuidString + ".aea", UInt32(RENAME_EXCL)) == 0, fsync(vault.fd) == 0
        else { throw RecoveryFailure.io }
        return id
    }

    func backup(password: String) throws -> UUID {
        guard let dir = try live() else { throw RecoveryFailure.unsafe }
        return try backup(dir, password: password)
    }

    /// Use an independent random password per snapshot. Confirm custody before
    /// writing any archive and keep the profile locked until the drill completes.
    func protect(store: (UUID, String) throws -> String) throws -> (id: UUID, stats: RecoveryStats) {
        guard let dir = try live() else { throw RecoveryFailure.unsafe }
        var bytes = [UInt8](repeating: 0, count: 32)
        defer { _ = bytes.withUnsafeMutableBytes { memset_s($0.baseAddress, $0.count, 0, $0.count) } }
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw RecoveryFailure.keychain }
        let id = UUID(), secret = Data(bytes).base64EncodedString()
        let saved = try store(id, secret)
        guard secret == saved else { throw RecoveryFailure.keychain }
        _ = try backup(dir, password: secret, id: id)
        let checked = try verify(id, password: saved)
        guard try recover(id, password: saved, drill: true) == checked else { throw RecoveryFailure.invalid }
        return (id, checked)
    }

    /// An encrypted, read-verified rollback snapshot is required before exchanging an existing live directory.
    func recover(_ id: UUID, password: String, drill: Bool, onRollback: (UUID) -> Void = { _ in }) throws -> RecoveryStats {
        let work = UUID().uuidString + ".staging"
        guard mkdirat(vault.fd, work, 0o700) == 0 else { throw RecoveryFailure.io }
        let stage = try Handle(work, in: vault.fd, directory: true)
        try stage.lock()
        var disposable: Handle? = stage
        defer {
            if let disposable, (try? disposable.check(work, in: vault)) != nil,
               (try? vault.check(vaultName, in: root)) != nil {
                do { try FileManager.default.removeItem(at: vaultURL.appendingPathComponent(work)) }
                catch { fputs("未清除恢复临时目录，请检查本机资料。\n", stderr) }
            }
        }
        let stats = try read(id, password: password, into: stage)
        let seal = try stage.binding()
        if drill { return stats }
        let current = try live()
        if let current {
            guard try current.binding() == seal else { throw RecoveryFailure.foreign }
            onRollback(try backup(current, password: password))
            try current.check("Via", in: root)
        }
        try vault.check(vaultName, in: root)
        try stage.check(work, in: vault)
        guard fsync(stage.fd) == 0 else { throw RecoveryFailure.io }
        let mode = current == nil ? RENAME_EXCL : RENAME_SWAP
        guard renameatx_np(vault.fd, work, root.fd, "Via", UInt32(mode)) == 0 else { throw RecoveryFailure.io }
        disposable = current
        if fsync(root.fd) != 0 || fsync(vault.fd) != 0 {
            disposable = nil
            fputs("目录已交换，无法确认落盘。请保留所有目录并核查，不要重复执行。\n", stderr)
            throw RecoveryFailure.io
        }
        return stats
    }
}

#if !VIA_RECOVERY_TESTS
@main enum ViaRecoveryCLI {
    /// Only add new entries. Never replace an existing recovery password.
    static func savePassword(id: UUID, password: String) throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Via Recovery",
            kSecAttrAccount as String: id.uuidString,
            kSecAttrSynchronizable as String: false
        ]
        var item = query
        item[kSecAttrLabel as String] = "Via Recovery " + id.uuidString
        item[kSecValueData as String] = Data(password.utf8)
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw RecoveryFailure.keychain }
        var request = query
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data, let text = String(data: data, encoding: .utf8) else {
            throw RecoveryFailure.keychain
        }
        return text
    }

    static func ask(_ message: String, echo: Bool = false) throws -> String {
        var bytes = [CChar](repeating: 0, count: 1024)
        defer { _ = bytes.withUnsafeMutableBytes { memset_s($0.baseAddress, $0.count, 0, $0.count) } }
        guard readpassphrase(message, &bytes, bytes.count, RPP_REQUIRE_TTY | (echo ? RPP_ECHO_ON : RPP_ECHO_OFF)) != nil,
              let text = String(validatingUTF8: bytes), text.utf8.count < bytes.count - 1 else { throw RecoveryFailure.cancelled }
        return text.precomposedStringWithCanonicalMapping
    }

    static func main() {
        umask(0o077)
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            let id = args.count == 2 ? UUID(uuidString: args[1]) : nil
            guard let action = args.first,
                  (args.count == 1 && ["backup", "backup-keychain", "list"].contains(action)) ||
                  (id != nil && ["verify", "drill", "restore", "rollback"].contains(action)) else {
                throw RecoveryFailure.usage
            }
            guard getuid() == geteuid(), geteuid() != 0, let user = getpwuid(getuid()) else { throw RecoveryFailure.unsafe }
            let home = URL(fileURLWithPath: String(cString: user.pointee.pw_dir), isDirectory: true)
            let recovery = try ViaRecovery(support: home.appendingPathComponent("Library/Application Support"))
            if action == "backup-keychain" {
                let result = try recovery.protect(store: savePassword)
                print("已加密、校验并演练恢复", result.id, result.stats.files, result.stats.bytes)
                return
            }
            if action == "list" {
                for row in try recovery.list() { print(row) }
                return
            }
            let password = try ask("独立备份口令（至少 16 个字符） ")
            guard password.count >= 16 else { throw RecoveryFailure.cancelled }
            guard let id else {
                guard try ask("再次输入备份口令 ") == password else { throw RecoveryFailure.cancelled }
                print("已加密并校验", try recovery.backup(password: password))
                return
            }
            let stats: RecoveryStats
            if action == "verify" {
                stats = try recovery.verify(id, password: password)
            } else {
                let drill = action == "drill"
                if !drill {
                    guard try ask("将用备份替换本机 Via 资料。如有旧资料，将先生成加密回滚快照。输入 \(action) 确认 ", echo: true) == action
                    else { throw RecoveryFailure.cancelled }
                }
                stats = try recovery.recover(id, password: password, drill: drill) { print("回滚快照", $0); fflush(stdout) }
            }
            print("完成，共 \(stats.files) 个文件，\(stats.bytes) 字节。")
        } catch {
            fputs(((error as? RecoveryFailure) ?? .invalid).rawValue + "\n", stderr)
            exit(1)
        }
    }
}
#endif
