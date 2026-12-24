import Foundation

/// One fresh process per phase. The driver independently compares every persisted item with its source.
@main enum ViaArcStress {
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        guard !BrowserImportPolicy.legacy, Bundle.main.bundleIdentifier == "com.leyontech.via.test",
              CommandLine.arguments.count == 2, AppPaths.supportDir == root.appendingPathComponent("data", isDirectory: true),
              ArcImporter.supportDir == root.appendingPathComponent("Arc", isDirectory: true) else { exit(2) }
        let phase = CommandLine.arguments[1]
        let start = ContinuousClock.now
        let store = AppComposition(clock: ManualScheduler(), deferSecondaryLoad: true).store
        store.waitForSecondaryLoad()
        let loaded = ContinuousClock.now
        switch phase {
        case "seed", "repeat", "extend":
            let plan = try ArcImporter.plan()
            let parsed = ContinuousClock.now
            let result = store.apply(plan, includeArchive: true, includeSettings: true,
                                     replacing: phase == "seed" ? store.orderedSpaces.map(\.id) : [])
            guard !result.failed else { exit(3) }
            print("\(phase) parse \(loaded.duration(to: parsed)), apply \(parsed.duration(to: .now)), added",
                  result.tabs, "tabs,", result.folders, "folders,", result.archived, "archived")
            if phase == "repeat" && (result.tabs != 0 || result.folders != 0 || result.archived != 0) { exit(4) }
        case "edit":
            for (index, original) in store.orderedSpaces.enumerated() {
                var space = original
                space.title = "Local \(index)"
                store.updateSpace(space)
                guard let tab = store.tabs(under: space.pinnedContainerID).first else { exit(5) }
                store.focusSpace(space.id)
                store.selectTab(tab.id)
                store.rename(tab.id, to: "Local")
            }
            // Exercise P5 adoption with a focused profile that already has shared favorites.
            if let first = store.orderedSpaces.first { store.focusSpace(first.id) }
            for profile in store.profiles { store.renameProfile(profile.id, to: "Private") }
            store.saveAll()
        case "cycle":
            do {
                _ = try ArcImporter.plan()
                print("FAIL accepted cyclic Arc sidebar")
                exit(8)
            } catch ImportError.unreadable { print("Rejected cyclic Arc sidebar") }
        case "inspect": break
        default: exit(2)
        }
        store.flushSaves()
        waitForPersistenceWrites()
        guard store.integrityProblems().isEmpty else { exit(6) }
        if phase != "seed" {
            for space in store.orderedSpaces {
                guard let first = store.tabs(under: space.pinnedContainerID).first, first.title == "Local",
                      store.window().selectedTabPerSpace[space.id] == first.id else { exit(7) }
            }
        }
        print("\(phase) load \(start.duration(to: loaded)),", store.orderedSpaces.count, "spaces,",
              store.document.items.count, "items,", store.archive.count, "archived")
    }
}
