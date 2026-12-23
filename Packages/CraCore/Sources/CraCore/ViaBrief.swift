import Foundation

/// Point-in-time counts only. A history entry has no Space owner, so it cannot be used here.
public struct ViaBrief {
    public struct Scope: Equatable {
        fileprivate let space, pinned, today: UUID
        fileprivate let profile: UUID?

        public init?(session: WindowSession, activeWindow: UUID, space: Space, resolvedProfile: UUID?, standalone: Bool) {
            guard session.id == activeWindow, session.focusedSpaceID == space.id,
                  !standalone, !session.isIncognito, space.standaloneWindowID == nil,
                  resolvedProfile == space.profileID,
                  Set([space.favoritesContainerID, space.pinnedContainerID, space.todayContainerID]).count == 3
            else { return nil }
            self.space = space.id
            self.profile = resolvedProfile
            pinned = space.pinnedContainerID
            today = space.todayContainerID
        }
    }

    public let date: Date
    public private(set) var open = 0
    public private(set) var pinned = 0
    public private(set) var unread = 0
    public private(set) var created = 0
    /// Last activity of each remaining tab, in four local six-hour ranges, not page visits.
    public private(set) var activity = [0, 0, 0, 0]
    public var active: Int { activity.reduce(0,+) }

    public init?(scope: Scope, now: Date, calendar: Calendar = .current,
                 item: (UUID) -> SidebarItem?, profile: (UUID) -> UUID?) {
        date = now
        let day = calendar.startOfDay(for: now)...now
        var seen = Set<UUID>()
        for kind in [ContainerKind.pinned(spaceID: scope.space), .today(spaceID: scope.space)] {
            let isPinned = kind == .pinned(spaceID: scope.space)
            let root = isPinned ? scope.pinned : scope.today
            guard let list = item(root), list.id == root, list.container == kind, list.parentID == nil else { return nil }
            var stack = [list]
            while let parent = stack.popLast() {
                for id in parent.children {
                    guard let row = item(id), row.id == id, row.parentID == parent.id,
                          seen.insert(id).inserted else { continue }
                    if row.isFolder || row.isSplit { stack.append(row); continue }
                    guard let tab = row.tab, tab.containerID == nil, profile(id) == scope.profile else { continue }
                    open += 1
                    if isPinned { pinned += 1 }
                    if row.isUnread { unread += 1 }
                    if day.contains(row.createdAt) { created += 1 }
                    if let last = tab.timeLastActiveAt, day.contains(last) {
                        activity[calendar.component(.hour, from: last) / 6] += 1
                    }
                }
            }
        }
    }
}
