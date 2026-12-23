// swiftc Sources/Cra/UI/Sidebar/List/SidebarNewTabSelection.swift Tests/ViaPrivateRecentsTests.swift -o /tmp/via-recents-tests
@main
enum ViaPrivateRecentsTests {
    static func main() {
        func selection(recents: Bool = true, home: Bool = true, noTab: Bool = true, searching: Bool = false,
                       collapsed: Bool = false) -> SidebarNewTabSelection {
            SidebarNewTabSelection(privateRecents: recents, homeEnabled: home, noTab: noTab,
                                   searching: searching, collapsed: collapsed)
        }

        // Launch, focus search, commit the first page, then ⌘T and cancel.
        precondition(selection() == .privateHome)
        precondition(selection(searching: true) == .privateHome)
        precondition(selection(noTab: false) == .none)
        precondition(selection(noTab: false, searching: true) == .privateHome)
        precondition(selection(noTab: false, searching: false) == .none)
        precondition(selection(collapsed: true) == .none)
        precondition(selection(searching: true, collapsed: true) == .none)

        // Ordinary windows and the alternate "New tab opens" modes keep the original command row.
        precondition(selection(recents: false) == .none)
        precondition(selection(recents: false, searching: true) == .button)
        precondition(selection(home: false) == .none)
        precondition(selection(home: false, noTab: false, searching: true) == .button)
        print("Via private Recents selection passed")
    }
}
