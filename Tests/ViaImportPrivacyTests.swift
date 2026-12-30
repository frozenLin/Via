import Foundation
import SQLite3

// The test never links SafeStorage or requests a macOS signing identity.
enum SafeStorage {
    static var key: Data? { fatalError("A blocked import requested a storage key") }
}

@main
enum ViaImportPrivacyTests {
    @MainActor static func main() throws {
        let fm = FileManager.default
        precondition(Bundle.main.bundleIdentifier == "com.leyontech.via.test" && !BrowserImportPolicy.legacy)
        checkImportMessages()
        let folder = DataFolderPath.resolved(URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
        precondition(folder.path == AppPaths.supportDir.path && (try? fm.contentsOfDirectory(atPath: folder.path)) == [])
        let profile = folder.appendingPathComponent("Default")
        try fm.createDirectory(at: profile, withIntermediateDirectories: false)
        let source = ImportSource(id: "example", name: "Example", bundleID: "", kind: .chromium,
                                  dataDir: folder, keychainService: "unused", keychainAccount: "unused")
        let cookies = profile.appendingPathComponent("Cookies")
        let logins = profile.appendingPathComponent("Login Data")
        let dummy = Data("synthetic".utf8)
        for file in [cookies, logins] {
            try dummy.write(to: file)
            precondition(SQLiteSnapshot(copying: file) == nil)
        }
        precondition(ChromiumImporter.profiles(userData: folder).isEmpty)
        let csv = "url,username,password\nhttps://example.test/,sample,dummy\n"
        try csv.write(to: folder.appendingPathComponent("Passwords.csv"), atomically: true, encoding: .utf8)
        precondition(PasswordCSV.logins(in: csv).isEmpty)
        try expectDenied { _ = try SafariImporter.read(folder) }
        try expectDenied { _ = try DiaImporter.plan(secret: "unused", supportDir: folder, userData: folder) }
        print("PASS credentials and mixed exports rejected")

        let bookmarks = profile.appendingPathComponent("Bookmarks")
        try Data(#"{"roots":{"bookmark_bar":{"children":[{"type":"url","name":"Example","url":"https://example.test/"}]}}}"#.utf8).write(to: bookmarks)
        let profiles = ChromiumImporter.profiles(userData: folder)
        precondition(profiles.count == 1 && source.credentialProfiles.isEmpty)
        try expectDenied {
            _ = try ChromiumImporter.credentials(browser: "Example", profiles: profiles, secret: "unused", cookies: true, passwords: true)
        }
        precondition(ChromiumImporter.bookmarks(profile: profile).bar.count == 1)
        let html = folder.appendingPathComponent("Bookmarks.html")
        try Data(#"<DL><DT><A HREF="https://example.test/">Example</A></DL>"#.utf8).write(to: html)
        let export = try BookmarksFileImporter.read(html)
        precondition(export.plan.tabCount == 1 && export.logins.isEmpty)
        let alias = folder.appendingPathComponent("link.html")
        try fm.createSymbolicLink(at: alias, withDestinationURL: html)
        precondition((try? BookmarksFileImporter.read(alias)) == nil)
        let duplicate = folder.appendingPathComponent("duplicate.html")
        try fm.linkItem(at: html, to: duplicate)
        precondition((try? BookmarksFileImporter.read(duplicate)) == nil)
        let history = profile.appendingPathComponent("History")
        try fm.createSymbolicLink(at: history, withDestinationURL: cookies)
        precondition(SQLiteSnapshot(copying: history) == nil)
        try fm.removeItem(at: history)
        database(history, """
            CREATE TABLE urls (url TEXT, title TEXT, typed_count INTEGER, visit_count INTEGER, last_visit_time INTEGER, hidden INTEGER);
            INSERT INTO urls VALUES ('https://example.test/', 'Example', 3, 5, 13300000000000000, 0);
            """)
        let rows = source.kind.history(dataDir: folder, folder: "Default")
        precondition(rows.typed.first?.url == "https://example.test/")
        try fm.createSymbolicLink(at: profile.appendingPathComponent("History-wal"), withDestinationURL: cookies)
        precondition(SQLiteSnapshot(copying: history) == nil)
        print("PASS explicit bookmark and history imports, linked files refused")

        let pending = CredentialImport.pendingFile
        try dummy.write(to: pending)
        let login = ImportedLogin(url: "https://example.test/", username: "sample", password: "dummy")!
        precondition(!CredentialImport.hasPending && !CredentialImport.stage(ImportedCredentials(logins: [login])))
        precondition(!CredentialImport.reencryptPending(from: Data(), to: Data()))
        CredentialImport.applyPending(root: folder)
        CredentialImport.repairImportedCookies(profileDir: profile)
        let marker = profile.appendingPathComponent(CredentialImport.cookiesRepairedMarker)
        precondition(!fm.fileExists(atPath: marker.path))
        try dummy.write(to: marker)
        CredentialImport.cookiesImported(profileDir: profile)
        for file in [pending, cookies, logins, marker] { precondition((try? Data(contentsOf: file)) == dummy) }
        NativeMessagingHosts.recordImport(from: source, into: folder)
        NativeMessagingHosts.link(into: folder)
        precondition(!fm.fileExists(atPath: folder.appendingPathComponent("NativeMessagingHosts").path))
        precondition(!fm.fileExists(atPath: folder.appendingPathComponent("imported-browsers.json").path))
        print("PASS no credential staging, replay, cookie repair or native host registration")
        try checkDia(in: folder)
        try checkSourceNames(in: folder)
        checkProfileOwnership()
    }

    @MainActor private static func checkProfileOwnership() {
        let store = SidebarStore()
        let old = store.createProfile(name: "Work").id
        let other = store.createProfile(name: "Home").id
        let first = store.createSpace(title: "First")
        let second = store.createSpace(title: "Second", focus: false)
        store.setProfile(old, forSpace: first.id)
        store.setProfile(other, forSpace: second.id)
        let original = store.createTab(url: "https://example.test/", in: first.id)
        let file = store.createTab(url: TabData.localPreviewPrefix + UUID().uuidString, in: first.id, select: false)
        let container = store.addContainer(name: "Isolated", color: .blue, profileID: old)
        store.archiveLittleWindowPage(url: "https://example.test/little", title: "Window", profile: old, containerID: container.id)
        let entry = store.archive[0]
        precondition(entry.item.tab?.containerID == container.id && !store.canOpenArchiveURL(entry, in: first.id))
        let restored = store.restoreArchived(entry.id, select: false)
        precondition(restored?.tab?.containerID == container.id)
        let isolated = store.createTab(url: "https://example.test/container", in: first.id, select: false, container: container.id)
        store.hasPage = { $0 == original.id }
        store.setProfile(other, forSpace: first.id)
        precondition(store.profileID(item: file.id) == old && store.profileID(item: original.id) == old)
        precondition(store.profilePath(item: isolated.id) == store.containerPath(container))
        precondition(store.profileID(item: isolated.id) == old && store.hasRetainedTabs(old))
        let fresh = store.createTab(url: "https://example.test/fresh", in: first.id)
        precondition(store.profileID(item: fresh.id) == other)
        store.moveItem(original.id, to: first.todayContainerID, index: 0)
        precondition(store.profileID(item: original.id) == old)
        let split = store.createSplit(with: [original.id, file.id])!
        store.moveItem(split.id, to: second.todayContainerID, index: 0)
        store.moveItem(split.id, to: first.todayContainerID, index: 0)
        precondition(split.children.allSatisfy { store.profileID(item: $0) == other && store.item($0)?.tab?.retainedProfile == nil })
        store.deleteProfile(old)
        precondition(store.profile(old) != nil && store.hasRetainedTabs(old))
        store.keepContainerTabs(inSpace: first.id)
        precondition(store.profileID(item: isolated.id) == other && !store.hasRetainedTabs(old))

        let home = store.createSpace(title: "Default")
        let starter = store.addContainer(name: "Default container", color: .red)
        let tab = store.createTab(url: "https://example.test/default", in: home.id, container: starter.id)
        store.setProfile(other, forSpace: home.id)
        precondition(store.profileID(item: tab.id) == nil && store.container(ofItem: tab.id)?.id == starter.id)

        store.setFavoritesShared(true)
        let third = store.createSpace(title: "Favorites")
        store.setProfile(old, forSpace: third.id)
        let favorite = store.createTab(url: "https://example.test/star", in: third.id)
        store.addToFavorites(favorite.id)
        store.setProfile(other, forSpace: third.id)
        precondition(store.hasRetainedTabs(old) && store.profileID(item: favorite.id) == old)
        store.selectTab(nil)
        precondition(!store.hasRetainedTabs(old))

        let privateWindow = store.addIncognitoWindow(frame: nil, profileID: other)
        let secret = store.createTab(url: "https://example.test/private", in: privateWindow.focusedSpaceID,
                                     parent: first.todayContainerID, window: privateWindow.id)
        precondition(store.createSplit(with: [fresh.id, secret.id]) == nil)
        store.addToSplit(split.id, tabID: secret.id, at: nil)
        precondition(store.isIncognito(item: secret.id) && !store.document.items.contains { $0.id == secret.id })
        print("PASS profile ownership across file grants, containers, moves, splits and private windows")
    }

    private static func database(_ file: URL, _ sql: String) {
        var db: OpaquePointer?
        precondition(sqlite3_open(file.path, &db) == SQLITE_OK)
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
    }

    @MainActor private static func checkSourceNames(in root: URL) throws {
        let fm = FileManager.default
        let state = Data(#"{"profile":{"info_cache":{"Default":{"name":"Dia · Work"},"Profile 1":{"name":"Dia · Work"}}}}"#.utf8)
        try state.write(to: root.appendingPathComponent("Local State"))
        let single = try ChromiumImporter.plan(browser: "Chrome", userData: root)
        precondition(single.spaces.map(\.title) == ["Dia · Work"] && single.loginSources.first?.name == "Dia · Work")
        let second = root.appendingPathComponent("Profile 1")
        try fm.createDirectory(at: second, withIntermediateDirectories: false)
        try fm.copyItem(at: root.appendingPathComponent("Default/Bookmarks"), to: second.appendingPathComponent("Bookmarks"))
        let chrome = try ChromiumImporter.plan(browser: "Chrome", userData: root)
        precondition(chrome.spaces.map(\.title) == ["Dia · Work", "Dia · Work"] && chrome.spaces.allSatisfy { $0.profile == nil })

        let arc = root.deletingLastPathComponent().appendingPathComponent("Arc/User Data", isDirectory: true)
        try fm.createDirectory(at: arc, withIntermediateDirectories: true)
        precondition(DataFolderPath.resolved(ArcImporter.userData).path == arc.path)
        try state.write(to: arc.appendingPathComponent("Local State"))
        let sidebar = """
        {"sidebar":{"containers":[{"spaces":[
          "one",{"title":"Notes","profile":{"default":true}},
          "two",{"title":"Notes","profile":{"custom":{"_0":{"directoryBasename":"Profile 1"}}}}
        ]}]}}
        """
        let notes = try ArcImporter.plan(sidebar: Data(sidebar.utf8))
        let store = SidebarStore()
        var ids = Set<UUID>()
        for source in [chrome, notes] {
            precondition(source.loginSources.map(\.name) == ["Dia · Work", "Dia · Work"])
            let plan = source.forLogins(["Default": .fresh, "Profile 1": .fresh])
            let imported = store.apply(plan, includeArchive: false, includeSettings: false)
            precondition(!imported.failed && imported.spaceIDs.count == 2 && imported.freshProfiles.count == 2)
            let title = source.spaces[0].title
            precondition(imported.spaceIDs.compactMap { store.space($0)?.title } == [title, title + " 2"])
            for id in imported.freshProfiles.values {
                precondition(store.profileName(id) == "Dia · Work" && ids.insert(id).inserted)
            }
            if source.source == "Arc" {
                let profile = imported.freshProfiles["Default"]!
                store.renameProfile(profile, to: "Renamed")
                let retry = source.forLogins(imported.freshProfiles.mapValues { .existing($0) })
                let again = store.apply(retry, includeArchive: false, includeSettings: false)
                precondition(again.spaceIDs == imported.spaceIDs && store.profileName(profile) == "Renamed")
            }
        }
        print("PASS Chromium and Arc source names, literal brand text, distinct identities and renamed retry")

        let ini = """
        [Install123]
        Default=\(second.path)
        [Profile0]
        Default=1
        Name=Other
        Path=Default
        [Profile1]
        Name=Personal
        Path=Profile 1
        """
        try Data(ini.utf8).write(to: root.appendingPathComponent("profiles.ini"))
        database(second.appendingPathComponent("places.sqlite"), """
            CREATE TABLE moz_places (id INTEGER, url TEXT, title TEXT);
            CREATE TABLE moz_bookmarks (id INTEGER, type INTEGER, parent INTEGER, title TEXT, guid TEXT, dateAdded INTEGER, fk INTEGER, position INTEGER);
            INSERT INTO moz_places VALUES (1, 'https://example.test/', 'Example');
            INSERT INTO moz_bookmarks VALUES (1, 2, 0, '', 'toolbar_____', 0, 0, 0), (2, 1, 1, '', '', 0, 1, 0);
            """)
        let firefox = try FirefoxImporter.plan(browser: "Firefox", root: root)
        precondition(firefox.spaces.map(\.title) == ["Personal"] && firefox.loginSources.first?.name == "Personal")
        print("PASS Firefox selected profile name")
    }

    private static func checkImportMessages() {
        let errors: [LocalizedError] = [
            ViaDiaExport.Failure.unreadable, ViaDiaExport.Failure.format, ViaDiaExport.Failure.limit, ViaDiaExport.Failure.address,
            CredentialImportError.disabled, CredentialImportError.keychainDenied("Test"), CredentialImportError.primaryPassword("Test"),
            ImportError.notFound("Test"), ImportError.unreadable("Test"), BookmarksFileError.unsupported,
            SafariExportError.unsupported, SafariExportError.missingFiles, SafariExportError.invalid
        ]
        let english = errors.map(\.localizedDescription)
        precondition(english.allSatisfy { !$0.isEmpty && $0.range(of: #"\p{Han}"#, options: .regularExpression) == nil })
        L10n.using(L10nCatalog(language: "zh-Hans", strings: [:])) {
            precondition(errors.allSatisfy { $0.localizedDescription.range(of: #"\p{Han}"#, options: .regularExpression) != nil })
        }
        precondition(errors.map(\.localizedDescription) == english)
        print("PASS English and Chinese import messages")
    }

    @MainActor private static func checkDia(in root: URL) throws {
        let file = root.appendingPathComponent("Workspace.md")
        let url = "https://example.test/same"
        let text = """
        # Research
        ## Favorites
        - \(url)
        - \(url)
        ## Tabs
        - \(url)
        ### Group
        #### Nested
        - \(url)
        - \(url)
        ### Group
        # Research
        ## Tabs
        - about:blank
        """
        func read(_ input: String) throws -> ImportPlan {
            try input.write(to: file, atomically: true, encoding: .utf8)
            return try ViaDiaExport.read(file)
        }
        let plan = try read("\u{feff}" + text.replacingOccurrences(of: "\n", with: "\r\n"))
        let bilingual = try read("# 示例 Workspace\n## 收藏\n- \(url)\n## 标签页\n### 资料\n- \(url)")
        precondition(bilingual.spaces.first?.title == "示例 Workspace" && bilingual.folderCount == 1 && bilingual.tabCount == 2)
        precondition(plan.diaExport && plan.spaces.count == 2 && plan.tabCount == 5 && plan.folderCount == 3)
        precondition(plan.spaces[1].skipped.count == 1 && plan.report(includeArchive: false)[.favorites].copied == 2)
        precondition(plan.selecting(spaces: [0], favorites: false).spaces.count == 2)
        let alias = root.appendingPathComponent("Alias.md")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        precondition((try? ViaDiaExport.read(alias)) == nil)
        for bad in ["# Partial", "## Tabs", "unrelated", "# Test\n## Tabs\n#### Missing parent",
                    text + "\n- javascript:void(0)", text + "\n- https://user@example.test/"] {
            precondition((try? read(bad)) == nil)
        }
        print("PASS Dia export validation and blocked unsafe inputs")

        let store = SidebarStore()
        let prior = store.spaceOrder
        func append(_ p: ImportPlan) -> SidebarStore.ImportResult {
            store.apply(p, includeArchive: false, includeSettings: false, replacing: prior)
        }
        let first = append(plan), second = append(plan)
        precondition(!first.failed && !second.failed && first.tabs == 5 && second.folders == 3)
        precondition(store.spaceOrder == prior + first.spaceIDs + second.spaceIDs)
        let ids = first.spaceIDs + second.spaceIDs
        precondition(Set(ids.compactMap { store.space($0)?.profileID }).count == 4)
        precondition(ids.compactMap { store.space($0)?.title } == ["Research", "Research 2", "Research 3", "Research 4"])
        precondition(ids.allSatisfy { store.profileName(store.space($0)?.profileID) == "Research" })
        let original = store.space(first.spaceIDs[0])!
        let groups = store.children(of: original.pinnedContainerID)
        precondition(groups.map(\.title) == ["Group", "Group"] && groups[1].children.isEmpty)
        precondition(store.tabs(under: groups[0].id).map { $0.tab?.url } == [url, url])
        for id in second.spaceIDs { store.deleteSpace(id) }
        precondition(store.spaceOrder == prior + first.spaceIDs)
        let keys = plan.spaces.map(\.historySource)
        store.renameProfile(original.profileID, to: "Existing")
        let shared = append(plan.forLogins([keys[0]: .existing(original.profileID), keys[1]: .fresh]))
        precondition(!shared.failed && store.tabs(under: original.favoritesContainerID).count == 2)
        let copy = store.space(shared.spaceIDs[0])!
        precondition(copy.profileID == original.profileID && store.profileName(copy.profileID) == "Existing")
        let favorites = store.children(of: copy.pinnedContainerID).first
        precondition(favorites?.title == "Favorites" && favorites?.children.count == 2)
        let order = store.spaceOrder
        precondition(append(plan.forLogins([:])).failed && store.spaceOrder == order)
        precondition(!FileManager.default.fileExists(atPath: AppPaths.file("arc-origins.json").path))
        print("PASS Dia nested groups, repeat, delete, shared favorites and isolation")
    }

    private static func expectDenied(_ operation: () throws -> Void) throws {
        do { try operation(); fatalError("Import unexpectedly allowed") }
        catch CredentialImportError.disabled {}
    }
}
