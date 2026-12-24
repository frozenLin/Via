import CraCore
import Foundation
import Testing

/// What ⌘T suggests from history and the archive: the bar's profile's own (#609).
struct CommandBarProfileScopeTests {
    let work = UUID(uuidString: "B0000000-0000-0000-0000-000000000001")!
    @Test func viaOpenTabsRequireBothOwnersAndRespectStandaloneWindows() {
        func allowed(_ owner: UUID?, _ space: UUID?, _ current: UUID?, same: Bool = false, isolated: Bool = false) -> Bool {
            CommandBarProfileScope.allowsOpenTab(owner: owner, destination: space, on: current,
                                                  sameSpace: same, standalone: isolated)
        }
        #expect(allowed(nil, nil, nil))
        #expect(allowed(work, work, work))
        #expect(!allowed(work, nil, nil, same: true))
        #expect(!allowed(nil, work, nil))
        #expect(!allowed(work, work, nil))
        #expect(!allowed(nil, nil, nil, isolated: true))
        #expect(allowed(nil, nil, nil, same: true, isolated: true))
    }

    func entry(_ profiles: [String]?) -> HistoryEntry {
        var e = HistoryEntry(url: "https://example.com/", title: "Example", lastVisit: Date(timeIntervalSince1970: 0), visitCount: 1)
        e.profiles = profiles
        return e
    }

    /// Only an individual profile's own visits are suggested, even with legacy data.
    @Test(.bug("https://github.com/crabrowser/cra/issues/609"))
    func eachProfileSuggestsItsOwn() {
        #expect(CommandBarProfileScope.suggests(entry([work.uuidString]), on: work))
        #expect(!CommandBarProfileScope.suggests(entry([work.uuidString]), on: nil))
        #expect(CommandBarProfileScope.suggests(entry(["default"]), on: nil))
        #expect(!CommandBarProfileScope.suggests(entry(["default"]), on: work))
        #expect(!CommandBarProfileScope.suggests(entry(["default", work.uuidString]), on: work))
        #expect(!CommandBarProfileScope.suggests(entry(nil), on: work) && !CommandBarProfileScope.suggests(entry(nil), on: nil))

        #expect(CommandBarProfileScope.suggests(archivedFrom: .some(work), on: work))
        #expect(!CommandBarProfileScope.suggests(archivedFrom: .some(work), on: nil))
        #expect(CommandBarProfileScope.suggests(archivedFrom: .some(nil), on: nil))
        #expect(!CommandBarProfileScope.suggests(archivedFrom: .some(nil), on: work))
        #expect(CommandBarProfileScope.suggests(archivedFrom: nil, on: work) && CommandBarProfileScope.suggests(archivedFrom: nil, on: nil))
    }

    /// A visit adds its profile once; history.json from before #609 loads with none and saves as it was.
    @Test func visitsAddTheirProfileAndOldFilesStayTheSame() throws {
        var e = entry(nil)
        e.visited(in: work)
        e.visited(in: nil)
        e.visited(in: work)
        #expect(e.profiles == [work.uuidString, "default"])
        let old = #"{"url":"https://example.com/","title":"Example","lastVisit":0,"visitCount":1}"#
        let loaded = try JSONDecoder().decode(HistoryEntry.self, from: Data(old.utf8))
        #expect(loaded.profiles == nil)
        #expect(!String(decoding: try JSONEncoder().encode(loaded), as: UTF8.self).contains("profiles"))
        #expect(try JSONDecoder().decode(HistoryEntry.self, from: JSONEncoder().encode(e)) == e)
    }

    /// Ambiguous and missing Chromium matches stay quarantined.
    @Test(.bug("https://github.com/crabrowser/cra/issues/729"))
    func historyFromBeforeProfilesTakesThemFromChromium() {
        func old(_ url: String) -> HistoryEntry {
            HistoryEntry(url: url, title: "", lastVisit: Date(timeIntervalSince1970: 0), visitCount: 1)
        }
        var tagged = old("https://example.com/tagged")
        tagged.visited(in: nil)
        let entries = [old("https://example.com/work"), old("https://example.com/both"), old("https://example.com/gone"), tagged]
        let chromium: [String: Set<String>] = [
            work.uuidString: ["https://example.com/work", "https://example.com/both", "https://example.com/tagged"],
            "default": ["https://example.com/both"],
        ]
        let changed = Dictionary(uniqueKeysWithValues: CommandBarProfileScope.attributing(entries, chromiumURLs: chromium).map { ($0.url, $0) })
        #expect(changed["https://example.com/work"]?.profiles == [work.uuidString], "only Work's history has it")
        #expect(changed["https://example.com/both"]?.profiles == [work.uuidString, "default"].sorted(), "both histories have it")
        #expect(changed["https://example.com/gone"]?.profiles == [], "no history has it")
        #expect(changed["https://example.com/tagged"] == nil, "an entry that has its profiles keeps them")
        #expect(changed.count == 3)
        let work = changed["https://example.com/work"]!
        #expect(CommandBarProfileScope.suggests(work, on: self.work) && !CommandBarProfileScope.suggests(work, on: nil))
        #expect(CommandBarProfileScope.attributing(entries, chromiumURLs: [:]).isEmpty, "no profile read: nothing changes")
    }

    /// A Little Window's archived page is suggested on the profile it was on only (#1019); one with no profile recorded
    /// (archived before Cra kept it) everywhere; a tab closed in a space by that space's profile, as before.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1019"))
    func aLittleWindowsArchivedPageStaysOnItsProfile() {
        let work = UUID(), space = UUID()
        func entry(space s: UUID? = nil, profile: String? = nil) -> ArchivedItem {
            ArchivedItem(archivedAt: Date(), reason: .manual, sourceSpaceID: s, wasPinned: false,
                         item: SidebarItem.tab("https://example.com/", title: "", parent: nil), fromLittleWindow: s == nil, sourceProfile: profile)
        }
        let spaces: (UUID) -> UUID? = { $0 == space ? work : nil }
        let little = entry(profile: CommandBarProfileScope.key(work))
        #expect(CommandBarProfileScope.suggests(little, spaceProfile: spaces, on: work))
        #expect(!CommandBarProfileScope.suggests(little, spaceProfile: spaces, on: nil), "not on Default")
        #expect(!CommandBarProfileScope.suggests(little, spaceProfile: spaces, on: UUID()), "nor on a new profile")
        let onDefault = entry(profile: CommandBarProfileScope.key(nil))
        #expect(CommandBarProfileScope.suggests(onDefault, spaceProfile: spaces, on: nil) && !CommandBarProfileScope.suggests(onDefault, spaceProfile: spaces, on: work))
        #expect(CommandBarProfileScope.suggests(entry(), spaceProfile: spaces, on: UUID()), "an older entry: everywhere, as before")
        let closed = entry(space: space)
        #expect(CommandBarProfileScope.suggests(closed, spaceProfile: spaces, on: work) && !CommandBarProfileScope.suggests(closed, spaceProfile: spaces, on: nil))
    }
}
