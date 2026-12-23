import Foundation

/// Source IDs are scoped to the local Arc installation. A renamed Cra space keeps its mapping.
struct ArcOrigins: Codable {
    var spaces: [String: UUID] = [:]
    var profiles: [String: UUID] = [:]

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
    static var needsRecovery: Bool { fm.fileExists(atPath: pending.path) }

    private static func install(_ file: URL, at target: URL) throws {
        guard rename(file.path, target.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    static func recover() throws {
        if needsRecovery {
            for name in names {
                let backup = pending.appendingPathComponent("old-" + name), target = AppPaths.file(name)
                if fm.fileExists(atPath: backup.path) {
                    try install(backup, at: target)
                } else if fm.fileExists(atPath: pending.appendingPathComponent("absent-" + name).path),
                          fm.fileExists(atPath: target.path) {
                    try fm.removeItem(at: target)
                }
            }
            try install(pending, at: staging)
        }
        if fm.fileExists(atPath: staging.path) { try fm.removeItem(at: staging) }
    }

    @MainActor static func commit(_ store: SidebarStore, origins: ArcOrigins, archiveChanged: Bool) throws {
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
        try stage("arc-origins.json", origins)

        let files = names.filter { archiveChanged || !$0.hasPrefix("archive") }
        for name in files {
            let current = AppPaths.file(name)
            if fm.fileExists(atPath: current.path) {
                guard try current.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw POSIXError(.EINVAL)
                }
                try fm.linkItem(at: current, to: staging.appendingPathComponent("old-" + name))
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
            try recover()
            throw error
        }
    }
}
