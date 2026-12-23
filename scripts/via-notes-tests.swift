#if VIA_RECOVERY_TESTS
import Darwin
import Foundation

/// Exercise the real note format and encrypted backup implementation in a disposable
/// Application Support directory. There is no installed browser or Keychain dependency.
@main enum ViaNotesRecoveryTests {
    static func main() throws {
        umask(0o077)
        let fm = FileManager.default
        let root = DataFolderPath.resolved(fm.temporaryDirectory).appendingPathComponent(UUID().uuidString)
        let live = root.appendingPathComponent("Via")
        try fm.createDirectory(at: live, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try Data(repeating: 23, count: 32).write(to: live.appendingPathComponent("via-storage-v1"))
        let scope = ViaNotebook.Scope(profile: UUID(), space: UUID(), active: true,
                                      standaloneWindow: false, standaloneSpace: false)!
        let notebook = ViaNotebook(root: live, scope: scope)
        _ = try notebook.flush()
        let original = UUID().uuidString
        let expected = try notebook.flush(.init(id: UUID(), markdown: original))
        let tool = try ViaRecovery(support: root)
        let secret = UUID().uuidString
        let id = try tool.backup(password: secret)
        let encrypted = try Data(contentsOf: root.appendingPathComponent("Via Recovery/\(id).aea"))
        precondition(encrypted.range(of: Data(original.utf8)) == nil)
        precondition(encrypted.range(of: Data("via-notes".utf8)) == nil)
        let updated = try notebook.flush(.init(id: nil, markdown: "space note"))
        _ = try tool.recover(id, password: secret, drill: true)
        var rollback: UUID?
        _ = try tool.recover(id, password: secret, drill: false) { rollback = $0 }
        let restored = try ViaNotebook(root: live, scope: scope).flush()
        precondition(restored == expected)
        _ = try tool.recover(rollback!, password: secret, drill: false)
        let final = try ViaNotebook(root: live, scope: scope).flush()
        precondition(final == updated)
        print("PASS Via Notes encrypted backup, drill, restore and rollback")
    }
}
#endif
