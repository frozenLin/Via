import AppKit

extension SpaceListView {
    /// A drag spans windows, but each window has independent picks. Keep the source selection
    /// in-process only. Neither the full group nor its profile details belong on the pasteboard.
    struct RowDrag {
        let store: ObjectIdentifier
        let window: UUID
        let id: UUID
        let rows: [UUID]
    }
    static var rowDrag: RowDrag?

    func sourceDrag(_ id: UUID) -> RowDrag? {
        guard let drag = Self.rowDrag, drag.id == id, drag.store == ObjectIdentifier(store) else { return nil }
        return drag
    }

    func dragRows(_ id: UUID) -> [UUID] {
        sourceDrag(id)?.rows ?? ui.group(for: id, in: store)
    }

    /// A profile-change sheet may stay open while another window rearranges the source or destination.
    /// The sheet authorizes only the original rows, account boundaries and destination.
    struct DropState: Equatable {
        struct Row: Equatable {
            let id: UUID
            let parent: UUID?
            let profile: String?
        }
        let rows: [Row]
        let destination: UUID
        let children: [UUID]
        let profile: UUID?
        let focusedSpace: UUID
    }

    func dropState(_ target: SidebarListDrop.Target, rows: [UUID]) -> DropState? {
        let destination: UUID
        switch target {
        case .insert(let parent, _), .into(let parent): destination = parent
        case .split(let tab, _):
            guard let parent = store.item(tab)?.parentID else { return nil }
            destination = parent
        }
        guard store.isInSpace(destination, spaceID), let parent = store.item(destination),
              let space = store.space(spaceID) else { return nil }
        var members: [DropState.Row] = []
        for id in rows {
            guard let item = store.item(id) else { return nil }
            for row in item.isTab ? [item] : [item] + store.tabs(under: id) {
                members.append(.init(id: row.id, parent: row.parentID, profile: store.profilePath(item: row.id)))
            }
        }
        return .init(rows: members, destination: destination, children: parent.children, profile: space.profileID,
                     focusedSpace: store.focusedSpaceID(window: ui.windowID))
    }

    /// Whether letting go of `drop` copies the dragged tab instead of moving it: ⌥ held, which leaves the drag copy
    /// and takes move away (Arc's ⌥-drag, SidebarOptionDrop, #1067).
    func copies(_ drop: SidebarListDrop, operations: NSDragOperation) -> Bool {
        SidebarOptionDrop.copies(allowsCopy: operations.contains(.copy), allowsMove: operations.contains(.move),
                                 draggedIsTab: store.item(drop.draggedID)?.isTab == true,
                                 picked: dragRows(drop.draggedID).count, place: place(of: drop))
    }

    /// Where letting go of `drop` puts the dragged row: a slot of a list, a folder, a split it makes or a split's row.
    func place(of drop: SidebarListDrop) -> SidebarOptionDrop.Place? {
        switch drop.target {
        case .insert?: .slot
        case .into(let target)?: store.item(target)?.isFolder == true ? .folder : .splitRow
        case .split?: .split
        case nil: nil
        }
    }

    /// `copying` (see `copies`): a new tab of the dragged tab's page goes where it's let go, and opens; the dragged
    /// tab stays where it was.
    func applyDrop(_ drop: SidebarListDrop, group: [UUID], copying: Bool = false) {
        store.withPinningWindow(ui.windowID) {
            let id = drop.draggedID
            if copying {
                switch drop.target {
                case .insert(let parent, let index)?: store.copyTab(id, to: parent, index: index, window: ui.windowID)
                case .into(let folder)?: store.copyTab(id, to: folder, index: 0, window: ui.windowID)
                default: break
                }
                return
            }
            // A picked tab carries the other picks along, into a split as well (SplitDropPicks).
            switch drop.target {
            case .insert(let parent, let index)?:
                store.moveItems(group, to: parent, index: index)
            case .split(let tab, let leading)?:
                // Arc opens the tab a drag picks up, so the new split ends up open on its pane (#180).
                if store.combineIntoSplit(id, picks: group, onto: tab, leading: leading) != nil { store.selectTab(id, window: ui.windowID) }
            case .into(let target)?:
                if store.item(target)?.isFolder == true {
                    store.dropIntoFolder(group, folder: target)
                } else {
                    for t in group { store.moveItem(t, to: target, index: nil) }
                }
            case nil:
                break
            }
        }
        // Tabs that went into a split are no longer picked, as after Open in Split View (PicksAfterDrop).
        if PicksAfterDrop.end(at: place(of: drop)) { ui.clearPicks() }
    }
}
