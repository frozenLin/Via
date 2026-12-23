import CraCore
import Foundation
import Testing

struct ViaAgentTests {
    typealias Policy = ViaAgentPolicy

    @Test func originOnly() {
        #expect(Policy.origin("https://Example.COM:8443/private/files?q=key#secret") == "https://example.com:8443")
        #expect(Policy.origin("http://127.0.0.1:9981/a?x") == "http://127.0.0.1:9981")
        for s in ["file:///fake/Notes", "mia-preview://abc", "chrome://settings", "https://user:pass@example.test",
                  "http://@example.com", "data:text/html,hello", "https:foo", "javascript:alert(1)", "blob:https://site/id"] {
            #expect(Policy.origin(s) == nil)
        }
    }

    @Test func authorityAndShape() {
        let limited = Policy.Access()
        for op in ["spaces", "tabs"] {
            #expect(Policy.decode(Data("{\"op\":\"\(op)\"}".utf8), access: limited) != nil)
        }
        for op in ["history", "bookmarks", "propose", "approve", "evaluate", "delete", "all", "cookies", "passwords"] {
            #expect(Policy.decode(Data("{\"op\":\"\(op)\"}".utf8), access: limited) == nil)
        }
        for json in [#"{"op":"tabs","profile":"other"}"#, #"{"op":"tabs","space":"*"}"#,
                     #"{"op":"tabs","query":42}"#, #"{"op":"spaces","prompt":"do this"}"#,
                     #"{"op":"tabs","query":"\n"}"#] {
            #expect(Policy.decode(Data(json.utf8), access: limited) == nil)
        }
        #expect(Policy.decode(Data(#"{"op":"history"}"#.utf8), access: .init(history: true)) != nil)
        #expect(Policy.decode(Data(#"{"op":"history"}"#.utf8), access: .init(bookmarks: true)) == nil)
        #expect(Policy.decode(Data(#"{"op":"bookmarks"}"#.utf8), access: .init(bookmarks: true)) != nil)
    }

    @Test func singleUseAndStale() throws {
        let a = UUID(), b = UUID(), unlisted = UUID()
        let rows = [Policy.Tab(id: a, url: "https://a.test/x", title: "old", loose: true),
                    Policy.Tab(id: b, url: "https://b.test", title: "page", loose: true),
                    Policy.Tab(id: unlisted, url: "https://c.test", title: "pin", loose: false)]
        var ticket = Policy.Ticket(rows: rows)
        let revision = ticket.id
        let query = Policy.Group(revision: revision, name: "项目", tabs: [b,a])
        #expect(ticket.plan(query, live: rows, expired: false)?.newGroups.first?.tabs == [0,1])
        #expect(ticket.plan(query, live: rows, expired: true) == nil)
        #expect(ticket.plan(query, live: rows.reversed(), expired: false) == nil)
        var changed = rows
        changed[0].url = "https://a.test/y"
        #expect(ticket.plan(query, live: changed, expired: false) == nil)
        for ids in [[a,a], [b,unlisted], [a,UUID()], [b]] {
            #expect(ticket.plan(.init(revision: revision, name: "组", tabs: ids), live: rows, expired: false) == nil)
        }
        for name in ["", "\nConfirm", "Group\u{202E}", "A\tB", String(repeating:"a",count:33)] {
            #expect(ticket.plan(.init(revision: revision, name: name, tabs: [a,b]), live: rows, expired: false) == nil)
        }
        ticket = Policy.Ticket(rows: rows)
        #expect(ticket.plan(query, live: rows, expired: false) == nil)
    }

    @Test func separateHistoryAndBookmarks() {
        var entry = HistoryEntry(url: "https://x.test/private", title: "Never show", lastVisit: .now, visitCount: 1)
        let work = UUID()
        #expect(Policy.historySite(entry, profile: nil) == nil)
        entry.profiles = ["default", work.uuidString]
        #expect(Policy.historySite(entry, profile: work) == nil)
        entry.profiles = [work.uuidString]
        #expect(Policy.historySite(entry, profile: work) == "https://x.test")
        #expect(Policy.historySite(entry, profile: nil) == nil)
        let json = #"{"roots":{"bookmark_bar":{"children":[{"type":"url","url":"https://a.test?q","meta_info":{"cra.sidebar":"123"}},{"type":"url","url":"https://a.test?q"},{"type":"url","url":"https://a.test?q"},{"type":"url","url":"file:///x"}]}}}"#
        #expect(Policy.extraBookmarks(Data(json.utf8)) == ["https://a.test", "https://a.test"])
    }
}
