#if VIA_RECOVERY_TESTS
import Foundation

/// Run the production backup and rollback code on two disposable Store outputs only.
/// No Keychain or installed profile. The drill's ephemeral seal is identical in both copies.
@main enum ViaArcRollback {
    static func main() {
        do { try run() } catch { exit(1) }
    }

    private static func run() throws {
        let fm = FileManager.default
        let work = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        let root = work.appendingPathComponent("drill")
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let live = root.appendingPathComponent("Via")
        let seal = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
        func install(_ name: String) throws {
            try fm.copyItem(at: work.appendingPathComponent(name), to: live)
            try seal.write(to: live.appendingPathComponent("via-storage-v1"), options: .withoutOverwriting)
        }
        func files() throws -> [String: Data] {
            var data = [String: Data]()
            for case let relative as String in fm.enumerator(atPath: live.path)! {
                let file = live.appendingPathComponent(relative)
                if try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                    data[relative] = try Data(contentsOf: file)
                }
            }
            return data
        }
        try install("before")
        let tool = try ViaRecovery(support: root)
        let secret = UUID().uuidString
        let before = try files()
        let id = try tool.backup(password: secret)
        _ = try tool.recover(id, password: secret, drill: true)
        try fm.moveItem(at: live, to: root.appendingPathComponent("first"))
        try install("incremental")
        let imported = try files()
        guard before != imported else { exit(2) }
        var rollback: UUID?
        _ = try tool.recover(id, password: secret, drill: false) { rollback = $0 }
        guard let rollback, try files() == before else { exit(3) }
        _ = try tool.recover(rollback, password: secret, drill: false)
        guard try files() == imported else { exit(4) }
    }
}
#endif
