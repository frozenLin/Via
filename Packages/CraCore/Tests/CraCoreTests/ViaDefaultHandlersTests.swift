#if os(macOS)
import CraCore
import Foundation
import Testing

struct ViaDefaultHandlersTests {
    private func document(_ name: String, _ extensions: [String], _ types: [String]) -> [String: Any] {
        ["CFBundleTypeName": name, "CFBundleTypeRole": "Viewer", "LSHandlerRank": "Alternate",
         "CFBundleTypeExtensions": extensions, "LSItemContentTypes": types]
    }

    @Test func declarations() {
        let manifest = ViaDefaultHandlers([
            document("HTML", ["html", "htm"], ["public.html"]),
            document("Ignored", ["*"], ["public.data"]),
            document("PDF", ["pdf"], ["com.adobe.pdf", "com.adobe.pdf"]),
            document("Images", ["jpeg", "jpg"], ["public.jpeg"]),
        ])
        #expect(manifest.groups.map(\.name) == ["HTML", "PDF", "Images"])
        #expect(manifest.identifiers == ["public.html", "com.adobe.pdf", "public.jpeg"])
        #expect(ViaDefaultHandlers(nil).groups.isEmpty)
    }

    @Test func documents() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let manifest = ViaDefaultHandlers([document("HTML", ["html", "htm"], ["public.html"])])
        let page = root.appendingPathComponent("本地 #1.HTML")
        let script = root.appendingPathComponent("test.js")
        let alias = root.appendingPathComponent("link.htm")
        let directory = root.appendingPathComponent("folder.html")
        try Data().write(to: page)
        try Data().write(to: script)
        try fm.createSymbolicLink(at: alias, withDestinationURL: page)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        #expect(manifest.accepts(page))
        #expect(!ViaDefaultHandlers(nil).accepts(page))
        for url in [script, alias, directory, root.appendingPathComponent("missing.html")] {
            #expect(!manifest.accepts(url))
        }
        for address in ["file://remote.invalid", "file://user@localhost", "file://localhost:62000"] {
            let url = try #require(URL(string: address + page.path(percentEncoded: true)))
            #expect(!manifest.accepts(url))
        }
        for extra in ["?example", "#page"] {
            let url = try #require(URL(string: page.absoluteString + extra))
            #expect(!manifest.accepts(url))
        }
    }

    @Test @MainActor func assignmentsStopWhenUnconfirmed() async {
        let app = URL(fileURLWithPath: "/Apps/Via.app")
        for decline in [true, false] {
            var assignments = ["HTML": app]
            let ok = await ViaDefaultHandlers.assign(["HTML", "PDF", "CSV", "Office"], to: app,
                                                     current: { assignments[$0] }) { type in
                if type == "CSV" {
                    if decline { throw CocoaError(.userCancelled) }
                    return // A different app still owns the type.
                }
                assignments[type] = app
            }
            #expect(!ok)
            #expect(assignments == ["HTML": app, "PDF": app])
        }
    }

    @Test @MainActor func oneConfirmationCanSetBothSchemes() async {
        let app = URL(fileURLWithPath: "/Apps/Via.app")
        var handler: URL?
        let ok = await ViaDefaultHandlers.assign(["http", "https"], to: app, current: { _ in handler }) { scheme in
            if scheme == "https" { throw CocoaError(.userCancelled) }
            handler = app
        }
        #expect(ok)
        #expect(handler == app)
    }

    @Test func webLinksAndCopies() throws {
        for valid in ["https://example.com/a?q=b", "http://localhost:8080/"] {
            #expect(ViaDefaultHandlers.acceptsLink(try #require(URL(string: valid))))
        }
        for invalid in ["via://internal", "https://person@example.com", "file:///example.html", "https:///missing"] {
            #expect(!ViaDefaultHandlers.acceptsLink(try #require(URL(string: invalid))))
        }
        let copy = URL(fileURLWithPath: "/Apps/Via.app")
        #expect(ViaDefaultHandlers.matches(copy, app: copy))
        #expect(!ViaDefaultHandlers.matches(nil, app: copy))
        #expect(!ViaDefaultHandlers.matches(URL(fileURLWithPath: "/Archive/Via.app"), app: copy))
    }
}
#endif
