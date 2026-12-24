import Testing
@testable import CraCore

struct ViaArcImportTests {
    @Test func explicitExtensionTargetsNeverExpandToAllProfiles() {
        let map = ImportProfileMap(folders: ["Default": "Default", "Profile 2": "Profile A"])
        #expect(map.viaExtensionProfiles(sources: ["Profile 2"]) == ["Profile A"])
        #expect(map.viaExtensionProfiles(sources: ["Default", "Profile 2"]) == ["Default", "Profile A"])
        #expect(map.viaExtensionProfiles(sources: ["Profile 2", "Profile 3"]).isEmpty)
        #expect(map.viaExtensionProfiles(sources: []).isEmpty)
        let one = ImportProfileMap(folders: ["Default": "Default"])
        #expect(one.viaExtensionProfiles(sources: ["Default"]) == ["Default"])
        #expect(one.viaExtensionProfiles(sources: ["Profile 2"]).isEmpty)
    }

    @Test func sourceTotalsCountSharedFavoritesOnceAndIncludeReadErrors() {
        let page = "https://example.invalid/"
        let skip = ImportSkip(title: "", url: "", reason: .onlyInItsBrowser, kind: .favorites)
        let reports = ImportReports(tabs: 4, favorites: [("one", page), ("one", page), ("two", page)], archive: 7,
                                    skipped: [("one", skip), ("one", skip), ("", .unreadable("archive", file: ""))])
        #expect(reports[.favorites].copied == 2)
        #expect(reports.skippedCount == 2)
    }
}
