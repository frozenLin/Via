import Foundation

/// Each invocation holds the same kind of directory lock the signed app acquires before opening the store.
/// Use a synthetic binding so this never needs the Keychain, Chromium or a user profile.
@main enum ViaImportRecoveryTests {
    private static let local = "https://baseline.test/local"
    private static let archived = "https://baseline.test/closed"

    @MainActor static func main() {
        let env = ProcessInfo.processInfo.environment
        guard CommandLine.arguments.count == 2, Bundle.main.bundleIdentifier == "com.leyontech.via.test",
              !BrowserImportPolicy.legacy, let path = env["CRA_DATA_DIR"], let arc = env["CRA_ARC_DIR"],
              [path, arc].allSatisfy({ $0.hasPrefix(FileManager.default.currentDirectoryPath + "/") }) else { exit(2) }
        let binding = Data(repeating: 7, count: 32)
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        guard let lease = ViaStorage.open(dir, testing: true, binding: { _ in binding }) else {
            print("FAIL storage lease before recovery")
            exit(3)
        }
        do {
            try withExtendedLifetime(lease) { try exercise(CommandLine.arguments[1]) }
        } catch {
            print("FAIL test setup or store inspection")
            exit(4)
        }
    }

    @MainActor private static func exercise(_ mode: String) throws {
        let store = AppComposition(clock: ManualScheduler(), deferSecondaryLoad: true).store
        store.waitForSecondaryLoad()
        guard !ArcImportBatch.needsRecovery else { exit(5) }
        let baseline = AppPaths.file("seed-ids")
        let imported = AppPaths.file("imported-ids")
        func ids() -> Set<UUID> {
            Set(store.items.all.keys).union(store.orderedSpaces.map(\.id)).union(store.profiles.map(\.id))
                .union(store.archive.map(\.id))
        }
        func previous(_ file: URL) throws -> Set<UUID> {
            try JSONDecoder().decode(Set<UUID>.self, from: Data(contentsOf: file))
        }
        switch mode {
        case "seed":
            _ = store.createTab(url: local, select: true)
            store.archiveLittleWindowPage(url: archived, title: "Closed", profile: nil)
            store.saveAll()
            try JSONEncoder().encode(ids()).write(to: baseline)
        case "save-interrupted":
            let file = AppPaths.file("sidebar.json")
            try JSONStore<SidebarDocument>.replace(file, with: Data(contentsOf: file)) { _exit(77) }
        case "inspect", "recovery-interrupted", "recovery-failure":
            break
        default:
            let plan = try ArcImporter.plan()
            let result = store.apply(plan, includeArchive: true, includeSettings: true)
            if mode == "enospc" || mode == "publish-failure" {
                guard result.failed else { exit(6) }
            } else {
                guard !result.failed, result.spaceIDs.count == 2,
                      store.orderedSpaces.count == 3, store.archive.count == 3,
                      store.archive.filter({ $0.sourceSpaceID == result.spaceIDs[1] }).count == 1,
                      store.settings.linkRoutes.first(where: { $0.text == "work.example.com" })?.destination
                        == .littleWindow(space: result.spaceIDs[1]) else { exit(7) }
                if mode == "repeat" {
                    guard result.tabs == 0, result.archived == 0, result.folders == 0,
                          try ids() == previous(imported) else { exit(8) }
                } else {
                    guard result.tabs > 0, result.archived == 2 else { exit(9) }
                    try JSONEncoder().encode(ids()).write(to: imported)
                }
            }
        }
        store.flushSaves()
        waitForPersistenceWrites()
        let original = try previous(baseline)
        guard original.isSubset(of: ids()), store.integrityProblems().isEmpty,
              store.allTabs().contains(where: { $0.tab?.url == local }),
              store.archive.contains(where: { $0.item.tab?.url == archived }) else { exit(10) }
        if mode != "apply" && mode != "repeat" {
            guard ids() == original, store.orderedSpaces.count == 1,
                  store.archive.count == 1, store.settings.linkRoutes.allSatisfy({ $0.text != "work.example.com" }),
                  !FileManager.default.fileExists(atPath: AppPaths.file("arc-origins.json").path) else { exit(11) }
        }
    }
}
