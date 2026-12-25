import Foundation
import Testing
@testable import CraCore

struct ViaGoogleDirectoryTests {
    @Test func shortcutsKeepTheirOriginalLoginOwner() throws {
        let work = UUID(), personal = UUID()
        let one = try #require(ViaGoogleIdentity(label: "One", picture: nil))
        let two = try #require(ViaGoogleIdentity(label: "Two", picture: Data([2])))
        var book = ViaGoogleDirectory()
        let a = book.remember(one, owner: nil)
        let b = book.remember(two, owner: nil)
        let c = book.remember(one, owner: work)
        #expect(a != c)
        let selected0 = book.set(a, for: personal)
        #expect(selected0)
        #expect(book.entry(for: personal)?.owner == nil)
        #expect(book.entry(for: personal)?.identity == one)
        #expect(book.entry(for: work)?.id == c)
        #expect(book.entry(for: nil)?.id == b)
        let selected1 = !book.set(UUID(), for: personal)
        #expect(selected1)
        #expect(book.entry(for: personal)?.id == a)
        let new = try #require(ViaGoogleIdentity(label: "one", picture: Data([1])))
        #expect(book.remember(new, owner: nil) == a)
        #expect(book.entries.count == 3)
        #expect(book.entry(for: personal)?.identity.picture == Data([1]))
        book.remember(one, owner: nil)
        #expect(book.entry(for: personal)?.identity.picture == Data([1]))
        let selected2 = book.set(nil, for: personal)
        #expect(selected2)
        #expect(book.entry(for: personal) == nil)
        #expect(book.entries.count == 3)
        let selected3 = book.set(c, for: personal)
        #expect(selected3)
        let saved = try JSONEncoder().encode(book)
        var reopened = try #require(ViaGoogleDirectory.decode(saved))
        #expect(reopened.entry(for: personal)?.owner == work)
        reopened.remove(profile: work)
        #expect(reopened.entry(for: personal) == nil)
        #expect(reopened.entry(for: work) == nil)
        #expect(reopened.entries.count == 2)
        reopened.forget(a)
        #expect(reopened.entry(for: nil) == nil)
        #expect(reopened.entries.map(\.id) == [b])
    }

    @Test func independentSpaceClearsShortcutOnReselection() {
        let id = UUID()
        var draft = SpaceCreationDraft(theme: ViaPalette.reference, profile: nil, requireChoice: true)
        draft.chooseIndependentProfile(shortcut: id)
        #expect(draft.profileChoice == .new && draft.googleShortcut == id)
        draft.profileChoice = .existing(nil)
        #expect(draft.googleShortcut == nil)
        draft.chooseIndependentProfile(shortcut: id)
        draft.profileChoice = .new
        #expect(draft.googleShortcut == nil)
    }

    @Test func invalidDirectoryIsNotTreatedAsAnEmptyStore() throws {
        let id = UUID()
        let item = try #require(ViaGoogleIdentity(label: "Test", picture: nil))
        var book = ViaGoogleDirectory()
        book.remember(item, owner: id)
        let data = try JSONEncoder().encode(book)
        let json = String(decoding: data, as: UTF8.self)
        #expect(ViaGoogleDirectory.decode(Data(json.replacingOccurrences(of: "Test", with: "  ").utf8)) == nil)
        #expect(ViaGoogleDirectory.decode(Data(json.dropLast().utf8)) == nil)
        #expect(ViaGoogleDirectory.decode(Data(json.replacingOccurrences(of: id.uuidString, with: "bad").utf8)) == nil)
    }

    @Test func onlyTransferTheWebsiteOrigin() {
        #expect(ViaGoogleDirectory.home("https://EXAMPLE.test:8443/news?a=1#item") == "https://example.test:8443/")
        for url in ["file:///tmp/a", "http://example.test/", "https://user@example.test/",
                    "https://accounts.google.com/o/oauth2/auth", "data:text/plain,hello", "via://settings"] {
            #expect(ViaGoogleDirectory.home(url) == nil)
        }
    }
}
