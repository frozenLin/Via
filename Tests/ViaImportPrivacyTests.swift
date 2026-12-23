import Foundation
import SQLite3

// The test never links SafeStorage or requests a macOS signing identity.
enum SafeStorage {
    static var key: Data? { fatalError("A blocked import requested a storage key") }
}

@main
enum ViaImportPrivacyTests {
    static func main() throws {
        let fm = FileManager.default
        precondition(Bundle.main.bundleIdentifier == "com.leyontech.via.test" && !BrowserImportPolicy.legacy)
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
    }

    private static func expectDenied(_ operation: () throws -> Void) throws {
        do { try operation(); fatalError("Import unexpectedly allowed") }
        catch CredentialImportError.disabled {}
    }
}
