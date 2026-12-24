#if os(macOS)
import Darwin
import Foundation

/// The app and the filter helper validate paths before AppPaths creates or resolves them.
public enum ViaLaunch {
    public static let verifyStorage = "--via-verify-storage"

    public static func permits(_ arguments: [String], testing: Bool, distribution: Bool = false) -> Bool {
        if arguments == [verifyStorage] { return testing || distribution }
        if !testing {
            return arguments.isEmpty || (arguments.count == 1 && arguments[0].wholeMatch(of: #/-psn_[0-9]+_[0-9]+/#) != nil)
        }
        // The synthetic harness needs the loopback proxy and macOS persistence switches.
        // It must never override the profile, Keychain or browser security settings.
        var args = arguments[...]
        if args.starts(with: ["-ApplePersistenceIgnoreState", "YES"]) { args = args.dropFirst(2) }
        let allowed = ["--proxy-server=", "--proxy-bypass-list=", "--host-resolver-rules="]
        return args.allSatisfy { arg in allowed.contains { arg.hasPrefix($0) } }
    }

    /// Accept a child of one of the bundle's test roots, never the root itself. Darwin
    /// returns its own temporary path via /var. Only that system prefix is canonicalized.
    public static func testDirectory(_ path: String, build: URL, temporary: URL) -> URL? {
        guard path.hasPrefix("/"), !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        let workspace = build.deletingLastPathComponent().deletingLastPathComponent()
        let roots = [workspace.appendingPathComponent("p2/work"), workspace.appendingPathComponent("p3/work"),
                     build.appendingPathComponent("scenarios")]
        let candidate = URL(fileURLWithPath: path, isDirectory: true)
        if roots.contains(where: { candidate.path.hasPrefix($0.path + "/") }) { return candidate }
        let canonical = DataFolderPath.resolved(temporary)
        for prefix in [temporary.path, canonical.path] where candidate.path.hasPrefix(prefix + "/") {
            return canonical.appendingPathComponent(String(candidate.path.dropFirst(prefix.count + 1)), isDirectory: true)
        }
        return nil
    }

    public static func overlaps(_ candidate: URL, personal: URL) -> Bool {
        let path = candidate.standardizedFileURL.resolvingSymlinksInPath().path.lowercased() + "/"
        let reserved = personal.path.lowercased() + "/"
        return path.hasPrefix(reserved) || reserved.hasPrefix(path)
    }
}

/// Keep an exclusive lock on this private directory while the browser owns the profile.
/// Chromium maintains its own SingletonLock inside Chromium, independently of this lock.
public final class ViaStorage {
    private static let seal = "via-storage-v1"
    private let root: Int32

    private init(_ descriptor: Int32) { root = descriptor }
    deinit { close(root) }

    /// Use the directory descriptor for all operations on the binding. The callback
    /// may provision a Keychain item only if this is a new, unbound workspace.
    public static func open(_ folder: URL, testing: Bool, verifyOnly: Bool = false,
                            binding: (Bool) -> Data?) -> ViaStorage? {
        let parent = Darwin.open(folder.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard parent >= 0 else { return nil }
        defer { close(parent) }
        let name = folder.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", name != "/",
              verifyOnly || mkdirat(parent, name, 0o700) == 0 || errno == EEXIST else { return nil }
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let storage = ViaStorage(fd)
        var info = stat()
        guard fstat(fd, &info) == 0, isPrivate(info, directory: true),
              flock(fd, LOCK_EX | LOCK_NB) == 0 else { return nil }
        do {
            let existing = try item(fd, seal)
            let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            if let existing {
                guard isPrivate(existing), existing.st_size == 32 else { return nil }
            } else {
                // The harness can seed JSON fixtures, never an existing Chromium database.
                guard !verifyOnly, testing || files.isEmpty, try item(fd, "Chromium") == nil else { return nil }
            }
            guard try checkContents(fd, folder: folder, files: files, verifyOnly: verifyOnly),
                  let data = binding(existing == nil), data.count == 32,
                  storage.verify(data, create: existing == nil) else { return nil }
            // Browser APIs accept paths. Verify we still own that exact directory.
            var current = stat()
            guard lstat(folder.path, &current) == 0, current.st_dev == info.st_dev,
                  current.st_ino == info.st_ino, isPrivate(current, directory: true) else { return nil }
            return storage
        } catch { return nil }
    }

    private static func isPrivate(_ info: stat, directory: Bool = false) -> Bool {
        let kind = directory ? S_IFDIR : S_IFREG
        let access: mode_t = directory ? 0o700 : 0o600
        return info.st_mode & S_IFMT == kind && info.st_uid == geteuid() &&
            info.st_mode & 0o7777 == access && (directory || info.st_nlink == 1)
    }

    /// ENOENT is the only "missing" result. A dangling symlink is an existing item.
    private static func item(_ directory: Int32, _ name: String) throws -> stat? {
        var info = stat()
        if fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { return info }
        if errno == ENOENT { return nil }
        throw CocoaError(.fileReadNoPermission)
    }

    private static func checkContents(_ root: Int32, folder: URL, files: [String], verifyOnly: Bool) throws -> Bool {
        for name in files where name.hasSuffix(".json") || name.hasSuffix(".json.bak") {
            guard let info = try item(root, name), isPrivate(info) else { return false }
        }
        guard let chromium = try item(root, "Chromium") else { return !verifyOnly }
        guard isPrivate(chromium, directory: true) else { return false }
        let directory = openat(root, "Chromium", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { return false }
        defer { close(directory) }
        // An upgrade probe cannot reclaim even a stale Chromium lock.
        if verifyOnly, try item(directory, "SingletonLock") != nil { return false }
        if let state = try item(directory, "Local State"), !isPrivate(state) { return false }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Chromium").path)
        for name in names where ChromiumProfileFolder.holdsSiteData(name.capitalized) {
            guard let profile = try item(directory, name), isPrivate(profile, directory: true) else { return false }
            let fd = openat(directory, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            let files = ["Login Data", "Login Data For Account", "Cookies", "Web Data", "Account Web Data",
                         "Extension Cookies", "Safe Browsing Cookies", "Preferences", "Secure Preferences"]
            guard try checkFiles(fd, files) else { return false }
            if let network = try item(fd, "Network") {
                guard isPrivate(network, directory: true) else { return false }
                let networkFD = openat(fd, "Network", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard networkFD >= 0 else { return false }
                defer { close(networkFD) }
                guard try checkFiles(networkFD, ["Cookies"]) else { return false }
            }
        }
        return true
    }

    private static func checkFiles(_ fd: Int32, _ files: [String]) throws -> Bool {
        for file in files {
            for suffix in ["", "-wal", "-shm", "-journal"] {
                if let info = try item(fd, file + suffix), !isPrivate(info) { return false }
            }
        }
        return true
    }

    private func verify(_ binding: Data, create: Bool) -> Bool {
        let mode = create ? O_RDWR | O_CREAT | O_EXCL : O_RDONLY
        let fd = openat(root, Self.seal, mode | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600 as mode_t)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        if create {
            let count = binding.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            guard count == binding.count, fsync(fd) == 0 else { return false }
        }
        var info = stat()
        var bytes = Data(count: binding.count)
        guard fstat(fd, &info) == 0, Self.isPrivate(info), info.st_size == binding.count,
              bytes.withUnsafeMutableBytes({ pread(fd, $0.baseAddress, $0.count, 0) }) == binding.count,
              let current = try? Self.item(root, Self.seal), current.st_dev == info.st_dev,
              current.st_ino == info.st_ino else { return false }
        return bytes == binding
    }
}
#endif
