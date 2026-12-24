import Foundation

/// Group the dock's actual destinations without renumbering positional shortcuts.
public enum ViaSpaceMenu {
    public struct Group {
        public let profile: UUID?
        public let rows: [SpacesMenuComposition.Row]
    }

    public static func groups(spaces: [Space], profiles: [BrowserProfile]) -> [Group] {
        let owners: [UUID?] = [nil] + profiles.map(\.id)
        let counts = Dictionary(grouping: owners, by: { $0 })
        var rows: [UUID?: [SpacesMenuComposition.Row]] = [:]
        let navigation = SpacesMenuComposition(spaceIDs: spaces.map(\.id)).navigation
        for (space, row) in zip(spaces, navigation) where space.standaloneWindowID == nil {
            rows[space.profileID, default: []].append(row)
        }
        return owners.compactMap { id in
            guard counts[id]?.count == 1, let entries = rows[id] else { return nil }
            return Group(profile: id, rows: entries)
        }
    }

    /// Number collisions after menu-width clipping, including case-only differences.
    public static func labels(_ names: [String]) -> [String] {
        let counts = Dictionary(grouping: names, by: { $0.lowercased() })
        return names.enumerated().map { index, name in
            counts[name.lowercased()]?.count == 1 ? name : "\(index + 1) · \(name)"
        }
    }
}
