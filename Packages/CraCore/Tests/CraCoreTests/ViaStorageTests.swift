#if os(macOS)
import CraCore
import Darwin
import Foundation
import Testing

/// Synthetic directories and stand-in binding bytes. No real profiles or Keychain APIs.
struct ViaStorageTests {
    private let fm = FileManager.default
    private let binding = Data(repeating: 5, count: 32)

    private func fixture(_ work: (URL) throws -> Void) throws {
        let tmp = DataFolderPath.resolved(fm.temporaryDirectory).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try directory(tmp)
        defer { try? fm.removeItem(at: tmp) }
        try work(tmp.appendingPathComponent("data", isDirectory: true))
    }

    private func directory(_ url: URL) throws {
        try fm.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    private func create(_ url: URL, data: Data = Data()) throws {
        try data.write(to: url)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func refusedBeforeKeychain(_ root: URL, testing: Bool = false) {
        var called = false
        let lease = ViaStorage.open(root, testing: testing) { _ in called = true; return self.binding }
        #expect(lease == nil)
        #expect(!called)
        #expect(ViaStorage.open(root, testing: testing, verifyOnly: true) { _ in called = true; return self.binding } == nil)
        #expect(!called)
    }

    @Test func verificationNeverProvisionsOrRepairs() throws {
        try fixture { root in
            var requests = [Bool]()
            func verify(_ reply: Data?) -> Bool {
                ViaStorage.open(root, testing: true, verifyOnly: true) { requests.append($0); return reply } != nil
            }
            #expect(!verify(binding))
            #expect(!fm.fileExists(atPath: root.path))
            try directory(root)
            #expect(!verify(binding))
            #expect(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
            let seal = root.appendingPathComponent("via-storage-v1")
            try create(seal, data: binding)
            #expect(!verify(binding))
            let chromium = root.appendingPathComponent("Chromium")
            try directory(chromium)
            let lock = chromium.appendingPathComponent("SingletonLock")
            try fm.createSymbolicLink(atPath: lock.path, withDestinationPath: "other-123")
            #expect(!verify(binding))
            try fm.removeItem(at: lock)
            #expect(requests.isEmpty)
            #expect(!verify(nil))
            #expect(!verify(Data(repeating: 3, count: 32)))
            #expect(verify(binding))
            #expect(requests == [false, false, false])
            #expect(try Data(contentsOf: seal) == binding)
            #expect(try fm.contentsOfDirectory(atPath: chromium.path).isEmpty)
        }
    }

    @Test func verificationIsAStandaloneCommand() {
        let check = "--via-verify-storage"
        #expect(ViaLaunch.permits([check], testing: true))
        #expect(ViaLaunch.permits([check], testing: false, distribution: true))
        #expect(!ViaLaunch.permits([check], testing: false))
        for args in [[check, "/tmp"], [check, check], ["--proxy-server=test", check], [check + "=path"]] {
            #expect(!ViaLaunch.permits(args, testing: true))
            #expect(!ViaLaunch.permits(args, testing: false, distribution: true))
        }
    }

    @Test func createsOnceLocksAndReopensP2Binding() throws {
        try fixture { root in
            let marker = root.appendingPathComponent("via-storage-v1")
            var fresh = [Bool]()
            var lease = ViaStorage.open(root, testing: false) { fresh.append($0); return self.binding }
            #expect(lease != nil)
            #expect((try? Data(contentsOf: marker)) == binding)
            refusedBeforeKeychain(root)
            lease = nil
            for value in [nil, Data(repeating: 0, count: 32), binding] {
                lease = ViaStorage.open(root, testing: false) { fresh.append($0); return value }
                #expect((lease != nil) == (value == binding))
                #expect((try? Data(contentsOf: marker)) == binding)
            }
            #expect(fresh == [true, false, false, false])
        }
    }

    @Test func missingSealCannotProvisionFromExistingData() throws {
        try fixture { root in
            try directory(root)
            try create(root.appendingPathComponent("settings.json"))
            refusedBeforeKeychain(root)
            try directory(root.appendingPathComponent("Chromium"))
            refusedBeforeKeychain(root, testing: true)
            #expect(!fm.fileExists(atPath: root.appendingPathComponent("via-storage-v1").path))
        }
    }

    @Test func acceptsSeededTestAndStaleChromiumLock() throws {
        try fixture { root in
            try directory(root)
            try create(root.appendingPathComponent("sidebar.json"))
            var lease = ViaStorage.open(root, testing: true) { $0 ? self.binding : nil }
            #expect(lease != nil)
            lease = nil
            let chromium = root.appendingPathComponent("Chromium")
            try directory(chromium)
            try directory(chromium.appendingPathComponent("Default"))
            try fm.createSymbolicLink(atPath: chromium.appendingPathComponent("SingletonLock").path, withDestinationPath: "test-7654321")
            lease = ViaStorage.open(root, testing: true) { $0 ? nil : self.binding }
            #expect(lease != nil)
        }
    }

    @Test func firstRunNeverOverwritesNewlyAppearingMarker() throws {
        try fixture { root in
            let marker = root.appendingPathComponent("via-storage-v1")
            let other = Data(repeating: 42, count: 32)
            let lease = ViaStorage.open(root, testing: false) { _ in
                try? self.create(marker, data: other)
                return self.binding
            }
            #expect(lease == nil)
            #expect((try? Data(contentsOf: marker)) == other)
        }
    }

    @Test(arguments: ["missing-target", "hardlink", "oversized", "mode", "directory", "pipe"])
    func rejectsUnsafeMarker(_ kind: String) throws {
        try fixture { root in
            try directory(root)
            let marker = root.appendingPathComponent("via-storage-v1")
            let other = root.appendingPathComponent("unrelated")
            switch kind {
            case "missing-target": try fm.createSymbolicLink(at: marker, withDestinationURL: other)
            case "hardlink":
                try create(other, data: binding)
                try fm.linkItem(at: other, to: marker)
            case "oversized": try create(marker, data: binding + binding)
            case "mode":
                try create(marker, data: binding)
                try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: marker.path)
            case "directory": try directory(marker)
            default: try #require(mkfifo(marker.path, 0o600) == 0)
            }
            refusedBeforeKeychain(root)
            if kind == "missing-target" { #expect(!fm.fileExists(atPath: other.path)) }
        }
    }

    @Test(arguments: ["Chromium", "Chromium/Default", "Chromium/default", "Chromium/Profile 2", "Chromium/Container A",
                      "Chromium/Default/Login Data", "Chromium/Default/Login Data-wal", "Chromium/Default/Network",
                      "Chromium/Default/Network/Cookies", "Chromium/Local State", "settings.json"])
    func rejectsRedirectedData(_ component: String) throws {
        try fixture { root in
            try directory(root)
            try create(root.appendingPathComponent("via-storage-v1"), data: binding)
            let link = root.appendingPathComponent(component)
            var dir = root
            for name in component.split(separator: "/").dropLast() {
                dir.appendPathComponent(String(name))
                try directory(dir)
            }
            try fm.createSymbolicLink(at: link, withDestinationURL: root)
            refusedBeforeKeychain(root)
        }
    }

    @Test func rejectsRedirectedAncestorWithoutChangingPermissions() throws {
        try fixture { root in
            try directory(root)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            refusedBeforeKeychain(root)
            #expect(try fm.attributesOfItem(atPath: root.path)[.posixPermissions] as? Int == 0o755)
            let link = root.deletingLastPathComponent().appendingPathComponent("symlink")
            try fm.createSymbolicLink(at: link, withDestinationURL: root)
            refusedBeforeKeychain(link)
            refusedBeforeKeychain(link.appendingPathComponent("child"))
            #expect(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
        }
    }

    @Test func testDirectoriesAreAnchored() throws {
        try fixture { base in
            let build = base.appendingPathComponent("Cra/build")
            let temp = base.appendingPathComponent("temp")
            func allowed(_ subpath: String) -> Bool {
                ViaLaunch.testDirectory(base.path + "/" + subpath, build: build, temporary: temp) != nil
            }
            for child in ["p2/work/test", "p3/work/test/data", "Cra/build/scenarios/sample", "temp/session"] {
                #expect(allowed(child))
            }
            for child in ["p2/work", "p3/work/../file", "personal/p2/work/test", "personal/build/scenarios/test",
                          "p3/work2/test", "temp", "temporary/child", "temp/../other"] {
                #expect(!allowed(child))
            }
            let reserved = base.appendingPathComponent("Via")
            #expect(ViaLaunch.overlaps(base.appendingPathComponent("via/Chromium"), personal: reserved))
            #expect(!ViaLaunch.overlaps(base.appendingPathComponent("ViaTest"), personal: reserved))
        }
    }

    @Test func launchFlagsAreScoped() {
        #expect(ViaLaunch.permits([], testing: false))
        #expect(ViaLaunch.permits(["-psn_0_991"], testing: false))
        #expect(ViaLaunch.permits(["-ApplePersistenceIgnoreState", "YES", "--proxy-server=http://127.0.0.1:9"], testing: true))
        for flag in ["--use-mock-keychain", "--user-data-dir=test", "--cli", "-psn_foo", "--remote-debugging-port=0"] {
            #expect(!ViaLaunch.permits([flag], testing: true))
            #expect(!ViaLaunch.permits([flag], testing: false))
        }
    }
}
#endif
