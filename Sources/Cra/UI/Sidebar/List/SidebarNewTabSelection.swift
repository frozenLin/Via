/// The private home page and an uncommitted search share one presentation-only row.
/// A real tab owns its own selection, even when it has no URL yet.
enum SidebarNewTabSelection {
    case none, button, privateHome

    init(privateRecents: Bool, homeEnabled: Bool, noTab: Bool, searching: Bool, collapsed: Bool) {
        if privateRecents && homeEnabled {
            self = !collapsed && (noTab || searching) ? .privateHome : .none
        } else {
            self = searching ? .button : .none
        }
    }
}
