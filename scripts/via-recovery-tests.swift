#if VIA_RECOVERY_TESTS
import Darwin
import Foundation

/// No application, user profile, keychain, network or non-temporary input is involved.
@main enum RecoveryTests {
    static func rejects<T>(_ reason: RecoveryFailure? = nil, _ work: () throws -> T) {
        do { _ = try work(); fatalError("unexpected success") }
        catch {
            if let reason { precondition(error as? RecoveryFailure == reason) }
        }
    }

    static func main() {
        do { try run() } catch {
            print("FAIL", (error as? RecoveryFailure)?.rawValue ?? "archive operation")
            exit(1)
        }
    }

    static func run() throws {
        umask(0o077)
        let fm = FileManager.default
        guard let temp = realpath(fm.temporaryDirectory.path, nil) else { throw RecoveryFailure.io }
        defer { free(temp) }
        let root = URL(fileURLWithPath: String(cString: temp)).appendingPathComponent(UUID().uuidString)
        let live = root.appendingPathComponent("Via")
        let vault = root.appendingPathComponent("Via Recovery")
        let profile = live.appendingPathComponent("Chromium/Default")
        try fm.createDirectory(at: profile, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let seal = live.appendingPathComponent("via-storage-v1")
        let binding = Data(repeating: 23, count: 32)
        let note = live.appendingPathComponent("sidebar.json")
        let original = Data(UUID().uuidString.utf8)
        let large = Data(repeating: 29, count: (1 << 21) + 63)
        let db = profile.appendingPathComponent("Login Data")
        let first = UUID().uuidString
        try binding.write(to: seal)
        try original.write(to: note)
        try large.write(to: db)
        try Data().write(to: live.appendingPathComponent("空文件"))
        try original.write(to: live.appendingPathComponent("cra.log"))
        try fm.createSymbolicLink(at: live.appendingPathComponent("Chromium/SingletonSocket"),
                                  withDestinationURL: root.appendingPathComponent("unused"))

        let tool = try ViaRecovery(support: root)
        rejects(.busy) { try ViaRecovery(support: root) }
        func archive(_ id: UUID) -> URL { vault.appendingPathComponent(id.uuidString + ".aea") }
        let id = try tool.backup(password: first)
        let encrypted = try Data(contentsOf: archive(id))
        precondition(encrypted.range(of: original) == nil && encrypted.range(of: binding) == nil)
        precondition(encrypted.range(of: Data("sidebar.json".utf8)) == nil)
        let list = try tool.list()
        precondition(list.count == 1 && list[0].contains(id.uuidString))
        let expected = RecoveryStats(files: 4, bytes: UInt64(binding.count + original.count + large.count))
        let verified = try tool.verify(id, password: first)
        precondition(verified == expected)
        rejects { try tool.verify(id, password: UUID().uuidString) }

        let next = Data(UUID().uuidString.utf8)
        try next.write(to: note)
        func intact() throws {
            let bytes = try Data(contentsOf: note)
            precondition(bytes == next)
            let pending = try fm.contentsOfDirectory(atPath: vault.path).filter { !$0.hasSuffix(".aea") }
            precondition(pending.isEmpty)
        }

        let other = UUID()
        var damaged = encrypted
        damaged[damaged.count / 2] ^= 1
        for data in [damaged, encrypted.dropLast(42), encrypted + Data([0])] {
            try data.write(to: archive(other))
            rejects { try tool.verify(other, password: first) }
            rejects { try tool.recover(other, password: first, drill: false) }
            try intact()
        }
        try fm.removeItem(at: archive(other))
        print("PASS authenticated archive, wrong passphrase, mutation, truncation and trailing bytes")

        let stats = try tool.recover(id, password: first, drill: true)
        precondition(stats == expected)
        try intact()
        let fd = open(live.path, O_DIRECTORY | O_RDONLY)
        precondition(fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0)
        rejects(.busy) { try tool.backup(password: first) }
        rejects(.busy) { try tool.recover(id, password: first, drill: false) }
        close(fd)
        try Data(repeating: 42, count: 32).write(to: seal)
        rejects(.foreign) { try tool.recover(id, password: first, drill: false) }
        try binding.write(to: seal)
        try intact()
        print("PASS isolated drill, active profile lock, exclusive recovery lock and mismatched binding")

        let bad = live.appendingPathComponent("bad")
        try fm.createSymbolicLink(at: bad, withDestinationURL: note)
        rejects(.unsafe) { try tool.backup(password: first) }
        rejects(.unsafe) { try tool.recover(id, password: first, drill: false) }
        try intact()
        try fm.removeItem(at: bad)
        try fm.linkItem(at: note, to: bad)
        rejects(.unsafe) { try tool.backup(password: first) }
        try fm.removeItem(at: bad)
        try fm.createSymbolicLink(at: archive(other), withDestinationURL: archive(id))
        rejects(.unsafe) { try tool.verify(other, password: first) }
        try fm.removeItem(at: archive(other))
        try intact()
        print("PASS linked inputs, failed pre-swap backup and untouched active state")

        var rollback: UUID?
        _ = try tool.recover(id, password: first, drill: false) { rollback = $0 }
        guard let rollback else { fatalError("rollback snapshot missing") }
        let returned = try Data(contentsOf: note)
        let restored = try Data(contentsOf: db)
        let empty = try Data(contentsOf: live.appendingPathComponent("空文件"))
        precondition(returned == original && restored == large && empty.isEmpty)
        precondition(!fm.fileExists(atPath: live.appendingPathComponent("cra.log").path))
        let entries = try fm.contentsOfDirectory(atPath: live.appendingPathComponent("Chromium").path)
        precondition(entries == ["Default"])
        _ = try tool.recover(rollback, password: first, drill: false)
        try intact()

        try fm.moveItem(at: live, to: root.appendingPathComponent("removed"))
        _ = try tool.recover(id, password: first, drill: false) { _ in fatalError("unexpected rollback") }
        let recovered = try Data(contentsOf: note)
        precondition(recovered == original)
        print("PASS atomic replacement, encrypted rollback, rebuilt missing profile and large nested files")
        let count = try tool.list().count
        rejects(.keychain) { try tool.protect { _, _ in throw RecoveryFailure.keychain } }
        rejects(.keychain) { try tool.protect { _, _ in "incorrect" } }
        let unchanged = try tool.list().count
        precondition(unchanged == count)
        var entry: (UUID, String)?
        let snapshot = try tool.protect { id, secret in
            entry = (id, secret)
            return secret
        }
        guard let entry else { fatalError("password was not stored") }
        precondition(entry.0 == snapshot.id && entry.1.count >= 40)
        let checked = try tool.verify(snapshot.id, password: entry.1)
        precondition(checked == snapshot.stats && checked == expected)
        print("PASS independent password, matching snapshot ID, failed custody and recovery drill")
    }
}
#endif
