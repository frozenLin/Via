import CraCore
import Foundation
import Testing

struct ViaBriefTests {
    private let space = Space(id: UUID(), title: "", emoji: "", theme: SpaceTheme.presets[0],
                              favoritesContainerID: UUID(), pinnedContainerID: UUID(), todayContainerID: UUID(),
                              createdAt: .distantPast, profileID: UUID())

    private func scope(_ space: Space) throws -> ViaBrief.Scope {
        let window = WindowSession(focusedSpaceID: space.id)
        return try #require(ViaBrief.Scope(session: window, activeWindow: window.id, space: space,
                                           resolvedProfile: space.profileID, standalone: false))
    }

    @Test func activeOrdinaryWindowWithMatchingProfileAndSpaceRequired() throws {
        var session = WindowSession(focusedSpaceID: space.id)
        func allowed(active: UUID? = nil, standalone: Bool = false) -> Bool {
            ViaBrief.Scope(session: session, activeWindow: active ?? session.id, space: space,
                           resolvedProfile: space.profileID, standalone: standalone) != nil
        }
        #expect(allowed())
        #expect(!allowed(active: UUID()))
        #expect(!allowed(standalone: true))
        #expect(ViaBrief.Scope(session: session, activeWindow: session.id, space: space,
                               resolvedProfile: nil, standalone: false) == nil)
        session.isIncognito = true
        #expect(!allowed())
        session.isIncognito = false
        session.focusedSpaceID = UUID()
        #expect(!allowed())
        var reassigned = space
        reassigned.profileID = nil
        let original = try scope(space)
        let other = try scope(reassigned)
        #expect(original != other)
    }

    @Test func onlyOwnedEntriesFromTheTwoLocalTreesCount() throws {
        let owner = try scope(space)
        var pinned = SidebarItem.container(.pinned(spaceID: space.id), id: space.pinnedContainerID)
        var today = SidebarItem.container(.today(spaceID: space.id), id: space.todayContainerID)
        var split = SidebarItem.split(parent: pinned.id)
        var folder = SidebarItem.tabGroup("", parent: today.id)
        let first = SidebarItem.tab("", parent: split.id)
        var second = SidebarItem.tab("", parent: folder.id)
        second.isUnread = true
        var isolated = SidebarItem.tab("", parent: today.id)
        var tab = try #require(isolated.tab)
        tab.containerID = UUID()
        isolated.data = .tab(tab)
        let foreign = SidebarItem.tab("", parent: today.id)
        let outside = SidebarItem.tab("", parent: UUID())
        let favorite = SidebarItem.tab("", parent: space.favoritesContainerID)
        split.children = [first.id]
        folder.children = [second.id, second.id, folder.id]
        pinned.children = [split.id]
        today.children = [folder.id, isolated.id, foreign.id, outside.id]
        let items = [pinned,today,split,folder,first,second,isolated,foreign,outside,favorite]
        var rows = Dictionary(uniqueKeysWithValues: items.map { ($0.id,$0) })
        func summary() -> ViaBrief? {
            ViaBrief(scope: owner, now: .distantFuture, item: { rows[$0] },
                     profile: { $0 == foreign.id ? nil : space.profileID })
        }
        let result = try #require(summary())
        #expect(result.open == 2)
        #expect(result.pinned == 1)
        #expect(result.unread == 1)
        rows[today.id] = .container(.today(spaceID: UUID()), id: today.id)
        #expect(summary() == nil)
    }

    @Test func usesLocalMidnightAndLastActivityOnly() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        // Spring-forward day. Local 06:00 is only five hours after midnight.
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        let now = start.addingTimeInterval(20 * 3600)
        var ordinary = space
        ordinary.profileID = nil
        let owner = try scope(ordinary)
        let pinned = SidebarItem.container(.pinned(spaceID: space.id), id: space.pinnedContainerID)
        var today = SidebarItem.container(.today(spaceID: space.id), id: space.todayContainerID)
        var rows = [pinned.id:pinned]
        for offset in [-1,0,5*3600,11*3600,17*3600,20*3600,20*3600+1] {
            var item = SidebarItem.tab("", parent: today.id)
            item.createdAt = offset == 0 ? start : start.addingTimeInterval(-1)
            var tab = try #require(item.tab)
            tab.timeLastActiveAt = start.addingTimeInterval(Double(offset))
            item.data = .tab(tab)
            today.children.append(item.id)
            rows[item.id] = item
        }
        rows[today.id] = today
        let result = try #require(ViaBrief(scope: owner, now: now, calendar: calendar,
                                          item: { rows[$0] }, profile: { _ in nil }))
        #expect(result.open == 7)
        #expect(result.created == 1)
        #expect(result.active == 5)
        #expect(result.activity == [1,1,1,2])
    }
}
