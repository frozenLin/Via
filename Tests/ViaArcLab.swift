import Foundation

/// Headless rehearsal. Use the same policy and store as Via, without starting the browser engine.
@main
enum ViaArcLab {
    @MainActor static func main() {
        do { try rehearse() } catch { exit(1) }
    }

    @MainActor private static func rehearse() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        guard Bundle.main.bundleIdentifier == "com.leyontech.via.test", !BrowserImportPolicy.legacy,
              AppPaths.supportDir.path.hasPrefix(root.path + "/"),
              ArcImporter.supportDir.path == root.appendingPathComponent("Arc").path else { exit(2) }
        let store = AppComposition(clock: ManualScheduler()).store
        let args = CommandLine.arguments
        guard args.count >= 2 else { exit(6) }
        var metrics = [String: Int]()
        let before = ProcessInfo.processInfo.systemUptime
        switch args[1] {
        case "seed":
            _ = store.createTab(url: "https://local.example/", select: true)
            store.saveAll()
        case "check":
            // Compare the parsed presentation choices with the reopened, persisted values.
            let plan = try ArcImporter.plan()
            let origins = try ArcOrigins.load()
            var settings = store.settings
            let changed = ArcHabitsImport.apply(plan.settings.habits, to: &settings)
            guard changed == 0 else { exit(8) }
            var icons = 0
            func verifyIcons(_ items: [ImportedItem], under root: UUID) {
                for item in items where item.isFolder {
                    guard let source = item.arcID, let id = origins.items?[root.uuidString + ":" + source],
                          let stored = store.items[id], stored.folderIconPick == item.folderIconPick else { exit(9) }
                    if item.folderIconPick != nil { icons += 1 }
                    verifyIcons(item.children, under: id)
                }
            }
            for sp in plan.spaces {
                guard let key = sp.arcID, let id = origins.spaces[key], let space = store.space(id),
                      space.emoji == sp.emoji, space.symbol == sp.symbol, space.theme == sp.theme else { exit(10) }
                verifyIcons(sp.pinned, under: space.pinnedContainerID)
                verifyIcons(sp.today, under: space.todayContainerID)
            }
            metrics = ["spaceThemes": plan.spaces.count, "spaceIcons": plan.spaces.count,
                       "folderIcons": icons, "habits": plan.settings.habits.count]
        case "history":
            for (index, folder) in args.dropFirst(2).enumerated() {
                guard folder == "Default" || (folder.hasPrefix("Profile ") && !folder.contains("/")),
                      ImportSource.Kind.arc.copyWholeHistory(dataDir: ArcImporter.userData, folder: folder,
                         to: root.appendingPathComponent("pages-\(index).sqlite")) else { exit(3) }
            }
        case "apply":
            let source = try ArcImporter.plan()
            guard !source.spaces.isEmpty else { exit(4) }
            let indices = args.count == 2 ? Set(source.spaces.indices) : Set(args.dropFirst(2).compactMap(Int.init))
            let plan = source.selecting(spaces: indices, favorites: true)
            let empty = store.orderedSpaces.filter {
                store.tabs(under: $0.pinnedContainerID).isEmpty && store.tabs(under: $0.todayContainerID).isEmpty
            }
            let result = store.apply(plan, includeArchive: true, includeSettings: true, replacing: empty.map(\.id))
            guard !result.failed else { exit(5) }
            metrics = ["spaces": result.spaces, "tabs": result.tabs, "folders": result.folders,
                       "archive": result.archived, "planned": plan.tabCount, "plannedArchive": plan.archive.count,
                       "archiveSkipped": result.report[.archive].skipped.count]
        default: exit(6)
        }
        store.flushSaves()
        waitForPersistenceWrites()
        guard store.integrityProblems().isEmpty else { exit(7) }
        metrics["milliseconds"] = Int((ProcessInfo.processInfo.systemUptime - before) * 1000)
        FileHandle.standardOutput.write(try JSONEncoder().encode(metrics))
    }
}
