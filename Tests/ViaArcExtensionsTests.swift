import Foundation

// Uses the fake AppPaths and engine from ExtensionStoreSupport. No live browser is started.
extension ExtensionStoreMigrationTests {
    static func viaArcScope() throws {
        let fm = FileManager.default
        let previous = AppPaths.supportDir
        let data = previous.appendingPathComponent("arc-scope", isDirectory: true)
        AppPaths.supportDir = data
        AppPaths.usesViaStorage = true
        defer {
            AppPaths.supportDir = previous
            AppPaths.usesViaStorage = false
        }
        let root = ImportSource.arc.dataDir
        let id = ExtensionStore.chromiumID(key: key, folder: fixture)
        let path = "\(id)/1.0_0"
        for name in ["Default", "Profile 2"] {
            let dir = root.appendingPathComponent(name)
            let copy = dir.appendingPathComponent("Extensions/\(path)")
            try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: fixture, to: copy)
            let settings: [String: Any] = [id: ["location": 1, "from_webstore": true, "path": path],
                                           "../outside": ["location": 4, "path": fixture.path]]
            try JSONSerialization.data(withJSONObject: ["extensions": ["settings": settings]])
                .write(to: dir.appendingPathComponent("Preferences"))
        }
        let selected = root.appendingPathComponent("Profile 2")
        var reads = 0
        func scan(_ profiles: Set<String>) -> [ImportableExtension] {
            ExtensionImporter.arcExtensions(inUserData: root, profiles: profiles) { file in
                guard file.path.hasPrefix(selected.resolvingSymlinksInPath().path + "/") else {
                    check(false, "never read outside the selected Arc profile")
                    return nil
                }
                reads += 1
                return try? Data(contentsOf: file)
            }
        }
        check(scan([]).isEmpty && reads == 0, "no extensions are read without a profile selection")
        let items = scan(["Profile 2"])
        check(items.count == 1 && items.first?.sourceProfiles == ["Profile 2"], "skip unrelated profiles and unpacked paths")
        guard let item = items.first else { return }
        let dest = ExtensionStore.directory.appendingPathComponent(id)
        func install(_ targets: Set<String>) -> Bool {
            (try? ExtensionStore.importScopedExtension(item, profiles: targets, copyFile: fm.copyItem(at:to:))) != nil
        }
        check(!install([]), "an empty scope cannot install")
        check(!install(["Profile A|Default"]), "a profile cannot insert an extra scope")
        let link = item.folder.appendingPathComponent("unsafe")
        try fm.createSymbolicLink(at: link, withDestinationURL: fixture)
        check(!install(["Profile A"]) && !fm.fileExists(atPath: dest.path), "nested symlinks cannot be installed")
        try fm.removeItem(at: link)
        let scopes = AppPaths.file("extension-profiles.json")
        try Data("malformed".utf8).write(to: scopes)
        check(!install(["Profile A"]) && !fm.fileExists(atPath: dest.path), "invalid scope file prevents publication")
        try fm.removeItem(at: scopes)
        check(install(["Profile A"]), "install the explicit scope")
        check(!install(["Default"]), "do not overwrite an existing copy")
        check(ExtensionStore.loadProfiles().profiles(ofFolder: id) == ["Profile A"], "re-import must preserve scope")
        let good = try Data(contentsOf: scopes)
        func expectBlocked(_ reason: String) {
            check(ExtensionStore.loadList().paths.isEmpty, reason + " blocks Chromium startup")
            check(!ExtensionStore.loadProfiles().loads(folder: id, inProfile: "Default"), reason + " blocks store migration")
        }
        check(ExtensionStore.loadList().profiles == "Profile A", "load the selected profile only")
        try Data("invalid".utf8).write(to: scopes)
        expectBlocked("unreadable scope")
        for names in [["*"], ["Profile A|Default"], ["Profile A,*"], []] {
            try JSONEncoder().encode([id: names]).write(to: scopes)
            expectBlocked("invalid or empty scope")
        }
        try Data("{}".utf8).write(to: scopes)
        expectBlocked("missing entry")
        try fm.removeItem(at: scopes)
        expectBlocked("missing file")
        let other = AppPaths.file("other.json")
        try JSONEncoder().encode([id: ["Default"]]).write(to: other)
        try fm.createSymbolicLink(at: scopes, withDestinationURL: other)
        expectBlocked("linked file")
        try fm.removeItem(at: scopes)
        try good.write(to: scopes)
        check(ExtensionStore.loadList().profiles == "Profile A", "a repaired scope loads normally")
        let sibling = root.appendingPathComponent("Default/Extensions/\(path)")
        try fm.removeItem(at: item.folder)
        try fm.createSymbolicLink(at: item.folder, withDestinationURL: sibling)
        check(scan(["Profile 2"]).isEmpty, "a symlink to another profile is not a candidate")
    }
}
