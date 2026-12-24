import Foundation

/// What the command bar suggests from the archive and from history: only what was browsed on the
/// profile of the space the bar is in, the way a space's history is its profile's (Chromium keeps
/// one per profile, and so did Arc). Before, a space on one profile was offered the other profiles'
/// archived tabs and visited pages (#609). Open tabs stay across spaces, as in Arc, and Library ▸
/// Archived Tabs keeps every space's, as Arc's archive (with its "Where was the tab?" filter) does.
public enum CommandBarProfileScope {
    /// A profile as history records it: its id, or "default" for the Default profile (nil).
    public static func key(_ profile: UUID?) -> String { profile?.uuidString ?? "default" }

    /// Via can retain a tab's original sign-in after its space changes profile.
    /// Both the space and the page must agree before a title is offered or activated.
    public static func allowsOpenTab(owner: UUID?, destination: UUID?, on profile: UUID?,
                                     sameSpace: Bool, standalone: Bool) -> Bool {
        owner == profile && destination == profile && (sameSpace || !standalone)
    }

    /// Old combined counts and titles cannot be attributed to either profile.
    public static func suggests(_ entry: HistoryEntry, on profile: UUID?) -> Bool {
        entry.profiles == [key(profile)]
    }

    /// Whether an archived tab is suggested in a bar on `profile`. `source` is the profile of the
    /// space it was closed in, nil when it has none (closed in a Little Window): that one is suggested
    /// everywhere, as before.
    public static func suggests(archivedFrom source: UUID??, on profile: UUID?) -> Bool {
        guard let source else { return true }
        return source == profile
    }

    /// Whether an archived tab is suggested in a bar on `profile`: by the profile of the space it was closed in
    /// (`spaceProfile`, for its sourceSpaceID), else by the profile a Little Window recorded for it (#1019), else
    /// everywhere (a Little Window page archived before Cra kept its profile).
    public static func suggests(_ entry: ArchivedItem, spaceProfile: (UUID) -> UUID?, on profile: UUID?) -> Bool {
        if let space = entry.sourceSpaceID { return suggests(archivedFrom: .some(spaceProfile(space)), on: profile) }
        if let source = entry.sourceProfile { return source == key(profile) }
        return true
    }
}

public extension HistoryEntry {
    /// The disk format stays an array. Only the in-memory index uses this key. URLs on Default
    /// keep their existing key. An unowned legacy row must never seed a new visit's counts.
    static func storageKey(_ url: String, profile: UUID?) -> String {
        profile.map { $0.uuidString + "\0" + url } ?? url
    }

    var storageKey: String {
        guard let profiles, profiles.count == 1 else { return "\0" + url }
        return profiles[0] == CommandBarProfileScope.key(nil) ? url : profiles[0] + "\0" + url
    }

    /// The entry after a visit in `profile`.
    mutating func visited(in profile: UUID?) {
        let k = CommandBarProfileScope.key(profile)
        var known = profiles ?? []
        if !known.contains(k) { known.append(k) }
        profiles = known
    }
}

public extension CommandBarProfileScope {
    /// Only assign pre-#609 rows when exactly one Chromium profile has that address.
    /// An ambiguous match stays private and cannot become eligible on a later profile deletion.
    static func attributing(_ entries: [HistoryEntry], chromiumURLs: [String: Set<String>]) -> [HistoryEntry] {
        guard !chromiumURLs.isEmpty else { return [] }
        return entries.compactMap { e in
            guard e.profiles == nil else { return nil }
            var out = e
            let found = chromiumURLs.keys.filter { chromiumURLs[$0]?.contains(e.url) == true }
            out.profiles = found.sorted()
            return out
        }
    }
}
