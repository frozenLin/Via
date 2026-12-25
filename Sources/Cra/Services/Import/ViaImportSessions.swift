import Foundation

/// Only existing reuses a browser session (nil is Default). A Google shortcut
/// still gives each source folder a new, isolated browser profile.
enum ViaImportLogin: Hashable {
    case fresh
    case google(UUID)
    case existing(UUID?)

    var reusesProfile: Bool {
        if case .existing = self { return true }
        return false
    }
}

extension ImportPlan {
    var loginSources: [ImportedProfile] {
        var seen = Set<String>()
        return spaces.compactMap { space in
            guard seen.insert(space.historySource).inserted else { return nil }
            return ImportedProfile(folder: space.historySource, name: space.profile?.name ?? space.historySource)
        }
    }

    /// Construct the narrow plan from scratch. In particular, Chromium's pinned rows
    /// and legacy Dia's pinned rows are reconstructed from bookmarks.
    func forLogins(_ bindings: [String: ViaImportLogin]) -> Self {
        if diaExport {
            var snapshot = self
            snapshot.loginBindings = bindings
            return snapshot
        }
        func plain(_ item: ImportedItem) -> ImportedItem {
            var copy = item
            copy.liveFolder = nil
            copy.liveItemURL = nil
            copy.children = item.children.map(plain)
            return copy
        }
        var result = ImportPlan(source: source)
        result.loginBindings = bindings
        result.spaces = spaces.map { space in
            var copy = space
            copy.favorites = []
            copy.pinned = source == "Arc" ? space.pinned.map(plain) : []
            copy.today = space.today.map(plain)
            copy.skipped.removeAll { $0.kind != .tabs }
            return copy
        }
        return result
    }
}

extension SidebarStore {
    /// Validate every choice before creating a single profile or touching a space.
    func acceptsImportLogins(_ plan: ImportPlan, origins: ArcOrigins? = nil) -> Bool {
        guard let bindings = plan.loginBindings else { return true }
        guard !bindings.isEmpty, Set(bindings.keys) == Set(plan.spaces.map(\.historySource)) else { return false }
        var owners = Set<ViaImportLogin>()
        lazy var accounts = Set(ViaGoogleAccounts.choices(self).map(\.id))
        for choice in bindings.values {
            switch choice {
            case .existing(let id):
                guard owners.insert(choice).inserted, id == nil || profile(id) != nil else { return false }
            case .google(let account):
                guard accounts.contains(account) else { return false }
            case .fresh: break
            }
        }
        if let origins {
            for space in plan.spaces {
                guard let key = space.arcID, let prior = origins.spaces[key], let existing = self.space(prior) else { continue }
                guard !isStandalone(space: prior), !isIncognito(space: prior),
                      bindings[space.historySource] == .existing(existing.profileID) else { return false }
            }
        }
        return true
    }
}

#if DEBUG
extension SidebarStore {
    /// The offscreen two-profile fixture only. No account or website is reached here.
    func checkImportLogin(_ action: String, window: UUID) -> Bool {
        guard let target = profiles.first?.id else { return false }
        if action == "google-restart" {
            let ids = Set(orderedSpaces.suffix(2).compactMap(\.profileID))
            guard ids.count == 2, !ids.contains(target), let account = ViaGoogleAccounts.primary(target),
                  ids.allSatisfy({ ViaGoogleAccounts.primary($0) == account }),
                  let space = orderedSpaces.last else { return false }
            focusSpace(space.id, window: window)
            return true
        }
        guard ["import", "retry", "conflict", "rename", "google"].contains(action) else { return false }
        let one = ImportedItem(pageTitle: "Example", url: "about:blank", arcID: "tab")
        let spaces = ["one", "two", "three"].map { key -> ImportedSpace in
            let folder = key == "three" ? "Profile 3" : "Profile 1"
            let shortcut = action == "google"
            return ImportedSpace(arcID: shortcut ? "google-" + key : key, title: key, emoji: "", favorites: [one], today: shortcut ? [] : [one],
                                 profile: ImportedProfile(folder: folder, name: "Same"))
        }
        let source = ImportPlan(source: "Arc", spaces: spaces, favorites: [one])
        let before = orderedSpaces.count
        if action == "google" {
            guard let account = ViaGoogleAccounts.primary(target), let home = ViaGoogleAccounts.primary(nil), home != account,
                  !acceptsImportLogins(source.forLogins(["Profile 1": .google(UUID()), "Profile 3": .fresh])) else { return false }
            let plan = source.forLogins(["Profile 1": .google(account), "Profile 3": .google(account)])
            let result = apply(plan, includeArchive: false, includeSettings: false)
            let ids = result.spaceIDs.compactMap { space($0)?.profileID }
            guard !result.failed, ids.count == 3, ids[0] == ids[1], ids[0] != ids[2], !ids.contains(target),
                  ids.allSatisfy({ ViaGoogleAccounts.primary($0) == account }),
                  apply(plan, includeArchive: false, includeSettings: false).loginConflict,
                  before + 3 == orderedSpaces.count, ViaGoogleAccounts.primary(nil) == home else { return false }
            focusSpace(result.spaceIDs[0], window: window)
            return true
        }
        if action == "rename" { renameProfile(target, to: "Renamed") }
        let mapping: [String: ViaImportLogin] = ["Profile 1": .existing(target),
                                              "Profile 3": .existing(action == "conflict" ? target : nil)]
        let plan = source.forLogins(mapping)
        guard plan.favorites.isEmpty, plan.spaces.allSatisfy({ $0.favorites.isEmpty }),
              !acceptsImportLogins(source.forLogins(["Profile 1": .existing(UUID()), "Profile 3": .fresh])) else { return false }
        let result = apply(plan, includeArchive: false, includeSettings: false)
        if action == "conflict" { return result.loginConflict && before == orderedSpaces.count }
        guard !result.failed, result.spaceIDs.count == 3, result.historySources.isEmpty,
              result.profiles.folders.isEmpty, orderedSpaces.count == before + (action == "import" ? 3 : 0),
              result.spaceIDs.prefix(2).allSatisfy({ space($0)?.profileID == target }),
              space(result.spaceIDs[2])?.profileID == nil else { return false }
        focusSpace(result.spaceIDs[0], window: window)
        return true
    }
}
#endif
