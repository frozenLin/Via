import Foundation

/// Source IDs are scoped to the local Arc installation. A renamed Cra space keeps its mapping.
struct ArcOrigins: Codable {
    var spaces: [String: UUID] = [:]
    var profiles: [String: UUID] = [:]
    // Parent-scoped IDs keep same-address tabs and same-name folders distinct.
    // Optional so existing space-only maps can be adopted incrementally.
    var items: [String: UUID]?
    var archives: [String: UUID]?

    static func load() throws -> Self {
        let file = AppPaths.file("arc-origins.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return Self() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
    }
}

/// Write every new file before replacing any live one. While the journal has its published
/// name, a relaunch rolls the whole set back, including files absent before a first import.
/// The launch and the main-thread import are the only two callers, before any async readers.
enum ArcImportBatch {
    private static var pending: URL { AppPaths.file(".arc-import-rollback") }
    private static var staging: URL { AppPaths.file(".arc-import-staging") }
    private static let names = ["sidebar.json", "archive.json", "archive-recent.json",
                                "windows.json", "settings.json", "commandbar.json", "arc-origins.json"]
    private static let fm = FileManager.default
    static var needsRecovery: Bool { (try? exists(pending, directory: true)) ?? true }

    /// The storage lease validates top-level JSON, not files waiting in a journal.
    /// Never install a link or treat an unreadable backup as a missing one.
    private static func exists(_ url: URL, directory: Bool = false) throws -> Bool {
        guard AppPaths.usesViaStorage else { return fm.fileExists(atPath: url.path) }
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return false }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard info.st_uid == geteuid(),
              info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG),
              info.st_mode & 0o7777 == (directory ? 0o700 : 0o600),
              directory || info.st_nlink == 1 else { throw POSIXError(.EPERM) }
        return true
    }

    /// Loading or continuing to save after an incomplete rollback risks overwriting both versions.
    static func stopViaOnRecoveryFailure() {
        guard AppPaths.usesViaStorage else { return }
        FileHandle.standardError.write(Data("Via: Arc import recovery failed. Workspace left for recovery.\n".utf8))
        exit(78)
    }

    private static func install(_ file: URL, at target: URL) throws {
        guard rename(file.path, target.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    static func recover() throws {
        if try exists(pending, directory: true) {
            for name in names {
                let backup = pending.appendingPathComponent("old-" + name), target = AppPaths.file(name)
                if try exists(backup) {
                    try install(backup, at: target)
                } else if try exists(pending.appendingPathComponent("absent-" + name)), try exists(target) {
                    try fm.removeItem(at: target)
                }
            }
            try install(pending, at: staging)
        }
        if try exists(staging, directory: true) { try fm.removeItem(at: staging) }
    }

    @MainActor static func commit(_ store: SidebarStore, origins: ArcOrigins?, archiveChanged: Bool) throws {
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        func stage<T: Codable>(_ name: String, _ value: T) throws {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try JSONStore<T>.replace(staging.appendingPathComponent(name), with: encoder.encode(value))
        }
        try stage("sidebar.json", store.document)
        if archiveChanged { try stage("archive.json", store.archive) }
        try stage("settings.json", store.settings)
        try stage("windows.json", store.prefs.withoutIncognito)
        try stage("commandbar.json", store.ranking)
        if let origins { try stage("arc-origins.json", origins) }

        let files = names.filter {
            (archiveChanged || !$0.hasPrefix("archive")) && (origins != nil || $0 != "arc-origins.json")
        }
        for name in files {
            let current = AppPaths.file(name)
            if try exists(current) {
                guard try current.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw POSIXError(.EINVAL)
                }
                try AppPaths.backup(current, to: staging.appendingPathComponent("old-" + name))
            } else {
                try Data().write(to: staging.appendingPathComponent("absent-" + name))
            }
        }
        try install(staging, at: pending)
        do {
            for name in files {
                let target = AppPaths.file(name), staged = pending.appendingPathComponent(name)
                if name == "archive-recent.json" {
                    // The new whole archive already contains the previous incremental entries.
                    if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                } else {
                    try install(staged, at: target)
                }
            }
            try install(pending, at: staging)
        } catch {
            do { try recover() }
            catch {
                stopViaOnRecoveryFailure()
                throw error
            }
            throw error
        }
    }
}
