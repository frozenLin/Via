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
        var db: OpaquePointer?
        precondition(sqlite3_open(history.path, &db) == SQLITE_OK)
        let query = """
            CREATE TABLE urls (url TEXT, title TEXT, typed_count INTEGER, visit_count INTEGER, last_visit_time INTEGER, hidden INTEGER);
            INSERT INTO urls VALUES ('https://example.test/', 'Example', 3, 5, 13300000000000000, 0);
            """
        precondition(sqlite3_exec(db, query, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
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
        let original = store.space(first.spaceIDs[0])!
        let groups = store.children(of: original.pinnedContainerID)
        precondition(groups.map(\.title) == ["Group", "Group"] && groups[1].children.isEmpty)
        precondition(store.tabs(under: groups[0].id).map { $0.tab?.url } == [url, url])
        for id in second.spaceIDs { store.deleteSpace(id) }
        precondition(store.spaceOrder == prior + first.spaceIDs)
        let keys = plan.spaces.map(\.historySource)
        let shared = append(plan.forLogins([keys[0]: .existing(original.profileID), keys[1]: .fresh]))
        precondition(!shared.failed && store.tabs(under: original.favoritesContainerID).count == 2)
        let copy = store.space(shared.spaceIDs[0])!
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
