import CraCore
import Foundation
import Testing

struct ViaSpaceMenuTests {
    private func space(_ profile: UUID? = nil) -> Space {
        Space(id: UUID(), title: "Project", emoji: "", theme: ViaPalette.reference, favoritesContainerID: UUID(),
              pinnedContainerID: UUID(), todayContainerID: UUID(), createdAt: Date(), profileID: profile)
    }

    @Test func groupsKeepGlobalShortcutsAndIdentity() {
        let work = BrowserProfile(id: UUID(), name: "Default")
        let ordered = [space(work.id), space(), space(work.id)] + (0..<7).map { _ in space() }
        let groups = ViaSpaceMenu.groups(spaces: ordered, profiles: [work])
        #expect(groups.map(\.profile) == [nil, work.id])
        #expect(groups[0].rows.first?.shortcutID == "space2")
        #expect(groups[0].rows.last?.shortcutID == nil)
        #expect(groups[1].rows.map(\.spaceID) == [ordered[0].id, ordered[2].id])
        #expect(groups[1].rows.map(\.shortcutID) == ["space1", "space3"])
    }

    @Test func absentOrAmbiguousProfilesNeverFallBackToDefault() {
        let work = BrowserProfile(id: UUID(), name: "Project")
        let unused = BrowserProfile(id: UUID(), name: "Project")
        var blank = space()
        blank.standaloneWindowID = UUID()
        let spaces = [blank, space(UUID()), space(work.id)]
        #expect(ViaSpaceMenu.groups(spaces: spaces, profiles: [unused, work]).map(\.profile) == [work.id])
        #expect(ViaSpaceMenu.groups(spaces: spaces, profiles: [work, work]).isEmpty)
    }

    @Test func namesAfterClippingStayDistinct() {
        #expect(ViaSpaceMenu.labels(["A…", "a…", "Research"]) == ["1 · A…", "2 · a…", "Research"])
    }
}
