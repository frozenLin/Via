import AppKit
import CryptoKit
import Foundation

// Importers read Arc's and Dia's on-disk stores (see docs/arc-reverse-engineering.md)
// into a neutral ImportPlan that the store applies.

struct ImportedItem {
    var customTitle: String?
    var pageTitle: String = ""
    var url: String?
    var isFolder = false
    var children: [ImportedItem] = []
    var createdAt = Date()
    /// Cached favicon file in the source browser, if any.
    var faviconPath: String?
    /// A live folder's source and filter (Arc's GitHub live folder, #215): it keeps refreshing.
    var liveFolder: LiveFolderData?
    /// An imported folder's custom icon (Arc: `data.list.customInfo.iconType`).
    var folderIconPick: FolderIconPick? = nil
    /// The live item a tab in a live folder stands for (Arc: `liveItemID.url`).
    var liveItemURL: String?
    /// The source's list a favorite came from, when it isn't its space's (Arc: the Top Apps
    /// container a space shows or borrows). The favorites tile counts each list once.
    var favoritesList: String?
    /// Arc's split view: `children` are its panes in pane order, and it comes over as a split (#979).
    /// `isFolder` stays true so counts and icons reach the panes like a folder's tabs.
    var split: ImportedSplit?
    var arcID: String?
    var muted = false
    var unread = false
}

/// Arc's SidebarSplitViewData, by pane index (the panes' Arc ids don't come over).
struct ImportedSplit: Equatable {
    var orientation: SplitOrientation = .horizontal
    /// Each pane's share, in pane order; Arc keeps only the first's on a split never resized.
    var widthFactors: [Double?] = []
    /// The pane that had the keyboard (Arc: focusItemID).
    var focusIndex: Int?
}

struct ImportedSpace {
    var arcID: String? = nil
    var title: String
    var emoji: String
    /// An SF Symbol shown instead of `emoji` (then empty): Arc's Icon-tab glyphs.
    var symbol: String? = nil
    var theme: SpaceTheme?
    /// The space's own favorites (Arc: the top apps of the space's profile).
    var favorites: [ImportedItem] = []
    var pinned: [ImportedItem] = []
    var today: [ImportedItem] = []
    /// The source browser's profile the space was on, when it is not Default (Arc, GitHub #131).
    var profile: ImportedProfile?
    /// The source's list `favorites` is, when spaces share it (Zen's Essentials, Yab's shared tiles);
    /// nil for the space's own. A favorite's own `favoritesList` comes first.
    var favoritesList: String?
    /// What the importer left out of this space, listed after the import.
    var skipped: [ImportSkip] = []
    /// The source profile folder the space's tabs come from, when `profile` doesn't say (Chrome's and
    /// Dia's spaces land on Default whatever their profile): its History's typed addresses come along (#809).
    var historyFolder: String? = nil
    /// Preserve a source label without changing which imports land on Default.
    var historyProfileName: String? = nil

    /// The source profile folder whose History holds what was typed in this space.
    var historySource: String { historyFolder ?? profile?.folder ?? "Default" }
    var sourceProfileName: String? { profile?.name ?? historyProfileName }
    var loginSource: ImportedProfile {
        ImportedProfile(folder: historySource, name: sourceProfileName ?? ChromiumImporter.fallbackName(for: historySource))
    }
}

/// A source profile whose typed addresses an import brings (#809), and the Cra profile they go on (nil: Default).
struct ImportHistorySource: Hashable {
    var folder: String
    var profile: UUID?
}

/// A Chromium profile of the source browser: its folder under `User Data` and the name it shows.
struct ImportedProfile: Hashable {
    var folder: String
    var name: String
}

struct ImportedArchiveEntry {
    var arcSpaceID: String? = nil
    var customTitle: String?
    var pageTitle: String
    var url: String
    var archivedAt: Date
    var reason: ArchiveReason
    var spaceTitle: String?
    /// Cached favicon file in the source browser, if any.
    var faviconPath: String? = nil
    var arcID: String?
    var fromLittleWindow = false
}

/// Resolve Arc's stable IDs only after the chosen spaces have been assigned their local IDs.
enum ImportedLinkDestination {
    case mostRecentSpace
    case space(arcID: String)
    case littleWindow(arcID: String?)
}

struct ImportedLinkRoute {
    var match: LinkMatchStyle
    var text: String
    var destination: ImportedLinkDestination
}

/// The profile folder picked for a site in a Little Arc.
struct ImportedSiteProfile: Equatable {
    var site: String
    var folder: String
}

struct ImportedSettings {
    var autoArchive: AutoArchiveThreshold?
    var sidebarWidth: Double?
    var showToolbar: Bool?
    var toolbarShowsFullURL: Bool?
    var linkRoutes: [ImportedLinkRoute] = []
    var defaultLinkDestination: ImportedLinkDestination?
    /// Arc's domainToProfilePreferences, by site, so two reads of one file are equal.
    var siteProfiles: [ImportedSiteProfile] = []
    /// Arc's switches it stored a value for (ArcHabitsImport, #1726), in that table's order.
    var habits: [ArcHabitsImport.Value] = []

    var isEmpty: Bool {
        autoArchive == nil && sidebarWidth == nil && showToolbar == nil && toolbarShowsFullURL == nil && linkRoutes.isEmpty && defaultLinkDestination == nil
            && siteProfiles.isEmpty && habits.isEmpty
    }
}

struct ImportPlan {
    var source: String
    var spaces: [ImportedSpace] = []
    /// Favorites that belong to no imported space; they go to the focused space.
    var favorites: [ImportedItem] = []
    var archive: [ImportedArchiveEntry] = []
    var settings = ImportedSettings()
    /// What the importer left out that belongs to no space it brings, listed after the import.
    var skipped: [ImportSkip] = []
    /// Archived tabs the importer left out, listed when the archive comes over.
    var archiveSkipped: [ImportSkip] = []
    /// Arc's ⌘T memory, what was picked for each text typed in its bar (#1726). No tile: like the typed addresses
    /// (#809), it comes with the import, and the log says how many.
    var commandBarPicks: [ImportedCommandBarPicks.Pick] = []
    var loginBindings: [String: ViaImportLogin]?
    /// Dia's Markdown export is an ordered snapshot. Every import adds its own spaces.
    var diaExport = false

    var tabCount: Int {
        if source == "Arc", !BrowserImportPolicy.legacy {
            let counts = report(includeArchive: false)
            return counts[.tabs].copied + counts[.favorites].copied
        }
        func count(_ items: [ImportedItem]) -> Int { items.reduce(0) { $0 + ($1.isFolder ? count($1.children) : 1) } }
        return spaces.reduce(count(favorites)) { $0 + count($1.favorites) + count($1.pinned) + count($1.today) }
    }
    var folderCount: Int {
        func count(_ items: [ImportedItem]) -> Int { items.reduce(0) { $0 + ($1.isFolder ? ($1.split == nil ? 1 : 0) + count($1.children) : 0) } }
        return spaces.reduce(count(favorites)) { $0 + count($1.favorites) + count($1.pinned) + count($1.today) }
    }

    /// The plan restricted to what the user picked.
    func selecting(spaces: Set<Int>, favorites: Bool) -> ImportPlan {
        if diaExport { return self }
        var p = self
        p.spaces = spaces.sorted().compactMap { self.spaces.indices.contains($0) ? self.spaces[$0] : nil }
        if source == "Arc", !BrowserImportPolicy.legacy, p.spaces.count != self.spaces.count {
            let ids = Set(p.spaces.compactMap(\.arcID))
            let folders = Set(p.spaces.map(\.historySource))
            // Unscoped archive rows and skip details may belong to an omitted profile.
            p.archive.removeAll { !($0.arcSpaceID.map(ids.contains) ?? false) }
            p.archiveSkipped.removeAll()
            p.settings.siteProfiles.removeAll { !folders.contains($0.folder) }
            func allowed(_ target: ImportedLinkDestination) -> Bool {
                switch target {
                case .space(let id), .littleWindow(let id?): return ids.contains(id)
                default: return !ids.isEmpty
                }
            }
            p.settings.linkRoutes.removeAll { !allowed($0.destination) }
            if let target = p.settings.defaultLinkDestination, !allowed(target) { p.settings.defaultLinkDestination = nil }
        }
        if !favorites {
            p.favorites = []
            // What was left out of the favorites of no space goes with them.
            p.skipped.removeAll { $0.kind == .favorites }
        }
        return p
    }

    /// What the import counts and lists, a tile each: the spaces' pinned and Today tabs, the
    /// favorites, the archive when it comes over, and the skips that go with them. Favorites of no
    /// space are a list of their own ("").
    func report(includeArchive: Bool) -> ImportReports {
        func urls(_ items: [ImportedItem]) -> [String] { items.flatMap { $0.isFolder ? urls($0.children) : [$0.url].compactMap { $0 } } }
        let lists = spaces.enumerated().map { i, sp in sp.favoritesList.map { "list " + $0 } ?? "space \(i)" }
        let favorites = urls(favorites).map { (list: "", url: $0) } + spaces.indices.flatMap { i in
            spaces[i].favorites.flatMap { item in
                let list = item.favoritesList.map { "list " + $0 } ?? lists[i]
                return urls([item]).map { (list: list + (item.arcID.map { ":" + $0 } ?? ""), url: $0) }
            }
        }
        let skips = spaces.indices.flatMap { i in spaces[i].skipped.map { (list: $0.favoritesList.map { "list " + $0 } ?? lists[i], skip: $0) } }
            + (skipped + (includeArchive ? archiveSkipped : [])).map { (list: "", skip: $0) }
        var reports = ImportReports(tabs: spaces.reduce(0) { $0 + $1.itemCount }, favorites: favorites,
                                    archive: includeArchive ? archive.count : 0, skipped: skips)
        if diaExport { reports[.favorites].copied = favorites.count }
        return reports
    }

    /// Export files carry only workspace content. Never let a source name select a local login.
    fileprivate func diaWorkspace() -> ImportPlan? {
        guard source == "Dia", !spaces.isEmpty, favorites.isEmpty, Set(spaces.map(\.historySource)).count == spaces.count else { return nil }
        let bindings = loginBindings ?? Dictionary(uniqueKeysWithValues: spaces.map { ($0.historySource, ViaImportLogin.fresh) })
        var plan = ImportPlan(source: source, spaces: spaces, skipped: skipped, loginBindings: bindings, diaExport: true)
        func valid(_ entries: [ImportedItem], depth: Int = 0) -> Bool {
            guard depth <= 64 else { return false }
            return entries.allSatisfy { item in
                guard item.arcID == nil, item.split == nil, item.liveFolder == nil, item.faviconPath == nil else { return false }
                if item.isFolder { return item.url == nil && valid(item.children, depth: depth + 1) }
                return item.children.isEmpty && item.url?.isEmpty == false
            }
        }
        for (index, space) in spaces.enumerated() {
            guard space.arcID == nil, !space.historySource.isEmpty, let target = bindings[space.historySource],
                  valid(space.favorites), valid(space.pinned), valid(space.today) else { return nil }
            // The favorites grid only draws tabs. Never merge into a user's existing shared grid.
            if !space.favorites.isEmpty && (target.reusesProfile || space.favorites.contains(where: \.isFolder)) {
                let folder = ImportedItem(pageTitle: "Favorites", isFolder: true, children: space.favorites)
                plan.spaces[index].pinned.insert(folder, at: 0)
                plan.spaces[index].favorites = []
            }
        }
        return plan
    }
}

extension ImportedSpace {
    var itemCount: Int {
        func count(_ items: [ImportedItem]) -> Int { items.reduce(0) { $0 + ($1.isFolder ? count($1.children) : 1) } }
        return count(pinned) + count(today)
    }
}

enum ImportError: LocalizedError {
    case notFound(String)
    case unreadable(String)
    var errorDescription: String? {
        switch self {
        case .notFound(let s): return L10n.via("\(s) data was not found on this Mac.", "这台 Mac 上没有找到 \(s) 的数据。")
        case .unreadable(let s): return L10n.via("Could not read \(s).", "无法读取 \(s)。")
        }
    }
}

private func refDate(_ v: Any?) -> Date {
    if let d = v as? Double { return Date(timeIntervalSinceReferenceDate: d) }
    return Date()
}

/// Arc stores `[id, object, id, object…]` for ordered dictionaries.
private func pairs(_ list: Any?) -> [(String, [String: Any])] {
    guard let arr = list as? [Any] else { return [] }
    var out: [(String, [String: Any])] = []
    var i = 0
    while i + 1 < arr.count {
        if let id = arr[i] as? String, let obj = arr[i + 1] as? [String: Any] { out.append((id, obj)); i += 2 }
        else { i += 1 }
    }
    return out
}

/// Arc wraps an enum case's value as `{case: {_0: value}}`.
private func tagged<T>(_ value: Any?, _ key: String) -> T? {
    ((value as? [String: Any])?[key] as? [String: Any])?["_0"] as? T
}

// MARK: - Arc

enum ArcImporter {
    /// CRA_ARC_DIR points a test instance at a made-up profile (Tests/Fixtures/Arc).
    static let supportDir = ProcessInfo.processInfo.environment["CRA_ARC_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Arc", isDirectory: true)

    static var isAvailable: Bool { FileManager.default.fileExists(atPath: supportDir.appendingPathComponent("StorableSidebar.json").path) }

    /// Arc's Chromium profiles: Default and "Profile <n>", one per profile a space can be on.
    static var userData: URL { supportDir.appendingPathComponent("User Data", isDirectory: true) }

    private static func preference(_ key: String) -> Any? {
        if ProcessInfo.processInfo.environment["CRA_ARC_DIR"] != nil {
            return NSDictionary(contentsOf: supportDir.appendingPathComponent("company.thebrowser.Browser.plist"))?[key]
        }
        return UserDefaults(suiteName: "company.thebrowser.Browser")?.object(forKey: key)
    }

    /// Arc's View ▸ Show Toolbar (topBarURLEnabled, off by default); nil when Arc never stored it.
    static var showsToolbar: Bool? {
        preference("topBarURLEnabled") as? Bool
    }

    /// Arc's "Show Full URL" on the toolbar address (off by default); nil when Arc never stored it.
    static var showsFullURL: Bool? {
        preference("toolbarShowFullURLsEnabledPreference") as? Bool
    }

    /// Arc's domainToProfilePreferences: site → profile folder ("Default", "Profile 1"), written when a
    /// profile is picked in a Little Arc. Under CRA_ARC_DIR it is the fixture's
    /// company.thebrowser.Browser.plist, so a test never reads this Mac's Arc.
    static var siteProfileFolders: [String: String] {
        let key = "domainToProfilePreferences"
        if ProcessInfo.processInfo.environment["CRA_ARC_DIR"] != nil {
            return NSDictionary(contentsOf: supportDir.appendingPathComponent("company.thebrowser.Browser.plist"))?[key] as? [String: String] ?? [:]
        }
        return UserDefaults(suiteName: "company.thebrowser.Browser")?.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    /// The preferences Arc's switches are read from (ArcHabitsImport.arcKeys, #1726). Under CRA_ARC_DIR they are the
    /// fixture's company.thebrowser.Browser.plist, like siteProfileFolders, so a test never reads this Mac's Arc.
    static var habitPreferences: [String: Any] {
        if ProcessInfo.processInfo.environment["CRA_ARC_DIR"] != nil {
            let plist = NSDictionary(contentsOf: supportDir.appendingPathComponent("company.thebrowser.Browser.plist"))
            return ArcHabitsImport.arcKeys.reduce(into: [:]) { out, key in out[key] = plist?[key] }
        }
        let defaults = UserDefaults(suiteName: "company.thebrowser.Browser")
        return ArcHabitsImport.arcKeys.reduce(into: [:]) { out, key in out[key] = defaults?.object(forKey: key) }
    }

    /// The editor's pad for a space imported from Arc (#1330): the dots Arc's own editor shows, from its file; nil for
    /// a theme with its own pad, or when Arc isn't here or none of its spaces has these colours. Read when Edit Theme
    /// Color… opens, so a launch never reads Arc's file for it.
    static func pad(for theme: SpaceTheme) -> ThemePad? {
        guard BrowserImportPolicy.legacy, theme.key == nil, !theme.solid,
              let data = BrowserImportPolicy.read(supportDir.appendingPathComponent("StorableSidebar.json")) else { return nil }
        return ArcThemeImport.pad(for: theme, inSidebar: data)
    }

    /// With `favicons` (a User Data folder, for an import), a tab Arc's caches have no icon for takes its
    /// host's from the Favicons databases there. Rebuild from Arc reads only the spaces and skips them.
    static func plan(favicons userData: URL? = nil) throws -> ImportPlan {
        let url = supportDir.appendingPathComponent("StorableSidebar.json")
        guard let data = BrowserImportPolicy.read(url) else { throw ImportError.notFound("Arc") }
        var plan = try plan(sidebar: data)
        if let userData { ImportFavicons.attach(to: &plan, folder: "cra-arc-favicons", from: ImportSource.Kind.arc.iconStores(dataDir: userData)) }
        return plan
    }

    /// The plan from a StorableSidebar.json's contents, a StorableArchiveItems.json's and a
    /// StorableCommandBarAdditionalRanking.json's (favicons and profiles still come from `supportDir`).
    static func plan(sidebar data: Data,
                     archive: Data? = BrowserImportPolicy.read(supportDir.appendingPathComponent("StorableArchiveItems.json")),
                     ranking: Data? = BrowserImportPolicy.legacy ? BrowserImportPolicy.read(supportDir.appendingPathComponent("StorableCommandBarAdditionalRanking.json")) : nil) throws -> ImportPlan {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sidebar = root["sidebar"] as? [String: Any],
              let containers = sidebar["containers"] as? [[String: Any]] else { throw ImportError.unreadable("Arc's sidebar") }
        var plan = ImportPlan(source: "Arc")
        // ⌘T's picks (#1726), whatever the sidebar holds; a file that is missing or damaged brings none.
        plan.commandBarPicks = ranking.map(ImportedCommandBarPicks.picks(fromArcRanking:)) ?? []
        // A file can hold an older spaces container ahead of the real one, one untitled space with an
        // empty Today (#749): take the one holding the most items, the first of equals.
        guard let main = containers.filter({ $0["spaces"] != nil })
            .max(by: { pairs($0["items"]).count < pairs($1["items"]).count }) else { return plan }
        // A damaged file can list an id twice: the later entry wins, as when Arc decodes it.
        let items = Dictionary(pairs(main["items"]), uniquingKeysWith: { _, later in later })
        var spaceTitleByID: [String: String] = [:]
        // What `convert` leaves out, taken by the list being converted.
        var refused: [ImportSkip] = []

        // Bound recursive trees and reject repeated edges instead of expanding a cycle or DAG.
        let via = !BrowserImportPolicy.legacy
        var visited = Set<String>(), depth = 0, malformed = false
        func convert(_ id: String) -> ImportedItem? {
            guard depth < 128, !via || (!id.isEmpty && visited.insert(id).inserted) else { malformed = true; return nil }
            depth += 1
            defer { depth -= 1 }
            guard let it = items[id], let dataDict = it["data"] as? [String: Any] else { return nil }
            let custom = it["title"] as? String
            let created = refDate(it["createdAt"])
            let childIDs = it["childrenIds"] as? [String] ?? []
            if let tab = dataDict["tab"] as? [String: Any] {
                guard let u = tab["savedURL"] as? String, ImportedAddress.keeps(u) else {
                    ImportSkip.leftOut(tab["savedURL"] as? String, title: custom ?? tab["savedTitle"] as? String ?? "").map { refused.append($0) }
                    return nil
                }
                return ImportedItem(customTitle: custom, pageTitle: tab["savedTitle"] as? String ?? "", url: u, createdAt: created,
                                    faviconPath: faviconFile(forItemID: id), liveItemURL: tagged(tab["liveItemID"], "url"),
                                    arcID: via ? id : nil, muted: tab["savedMuteStatus"] as? String == "muted",
                                    unread: it["isUnread"] as? Bool == true)
            }
            if let list = dataDict["list"] as? [String: Any] {
                let iconType = (list["customInfo"] as? [String: Any])?["iconType"] as? [String: Any]
                let folderIcon = FolderIconPick.fromArcIconType(iconType, symbolExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
                return ImportedItem(customTitle: custom, pageTitle: custom ?? "Folder", url: nil, isFolder: true,
                                    children: childIDs.compactMap(convert), createdAt: created,
                                    liveFolder: liveFolder(list["automaticLiveFolderData"]), folderIconPick: folderIcon, arcID: via ? id : nil)
            }
            if dataDict["splitView"] != nil || dataDict["tabGroup"] != nil {
                // A split view comes over as a split of its panes (#979); with one pane left it is that
                // tab, and a zombie split with none (Arc logs and keeps them) is left out.
                let panes = childIDs.compactMap { cid in convert(cid).map { (id: cid, item: $0) } }
                guard panes.count > 1 else { return panes.first?.item }
                var split = ImportedSplit(widthFactors: Array(repeating: nil, count: panes.count))
                if let sv = dataDict["splitView"] as? [String: Any] {
                    if sv["layoutOrientation"] as? String == "vertical" { split.orientation = .vertical }
                    let factors = sv["itemWidthFactors"] as? [Any] ?? []
                    var i = 0
                    while i + 1 < factors.count {
                        if let pid = factors[i] as? String, let f = (factors[i + 1] as? NSNumber)?.doubleValue,
                           let at = panes.firstIndex(where: { $0.id == pid }) { split.widthFactors[at] = f }
                        i += 2
                    }
                    split.focusIndex = (sv["focusItemID"] as? String).flatMap { f in panes.firstIndex { $0.id == f } }
                }
                return ImportedItem(customTitle: custom, pageTitle: "Split View", url: nil, isFolder: true,
                                    children: panes.map(\.item), createdAt: created, split: split, arcID: via ? id : nil)
            }
            return nil
        }

        // Each space is on a Chromium profile in User Data, named as Arc's space menu shows it.
        let profileNames = ChromiumImporter.profileNames(userData: userData)

        // Favorites (topApps): one container per profile, shared by that profile's spaces.
        var favoritesByProfile: [(profile: NSDictionary, id: String, items: [ImportedItem])] = []
        var allFavorites: [ImportedItem] = [], favoritesSkipped: [String: [ImportSkip]] = [:]
        for (id, it) in items {
            guard let d = it["data"] as? [String: Any], let c = d["itemContainer"] as? [String: Any],
                  let type = c["containerType"] as? [String: Any], let top = type["topApps"] as? [String: Any] else { continue }
            let favs = (it["childrenIds"] as? [String] ?? []).compactMap(convert).map { var f = $0; f.favoritesList = id; return f }
            // A favorite left out goes with every space that shows its list, and is listed once.
            favoritesSkipped[id] = refused.map { var s = $0; s.kind = .favorites; s.favoritesList = id; return s }
            refused = []
            allFavorites += favs
            if let profile = top["_0"] as? NSDictionary { favoritesByProfile.append((profile, id, favs)) }
        }

        for (sid, space) in pairs(main["spaces"]) {
            let title = space["title"] as? String ?? "Space"
            spaceTitleByID[sid] = title
            // An emoji, an Icon-tab glyph as Cra's symbol in that slot, or no icon (a dot, #252).
            let icon = ArcSpaceIcon.icon((space["customInfo"] as? [String: Any])?["iconType"] as? [String: Any],
                                         symbolExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
            var pinnedID: String?, todayID: String?
            if let ids = space["containerIDs"] as? [Any] {
                var i = 0
                while i + 1 < ids.count {
                    if let k = ids[i] as? String, let v = ids[i + 1] as? String {
                        if k == "pinned" { pinnedID = v } else if k == "unpinned" { todayID = v }
                    }
                    i += 2
                }
            }
            // A space without a theme is Arc's default dark purple, close to Ink. Not the next
            // preset: that shifted every later space onto another colour (issue #30).
            var sp = ImportedSpace(arcID: sid, title: title, emoji: icon.emoji, symbol: icon.symbol, theme: ArcThemeImport.theme(from: space) ?? SpaceTheme.presets[0])
            let profile = space["profile"] as? NSDictionary
            let own = favoritesByProfile.first { $0.profile.isEqual(profile) }
            if via, profile?["custom"] != nil, ImportProfileMap.arcProfileFolder(profile) == nil {
                throw ImportError.unreadable("Arc profile")
            }
            sp.favorites = own?.items ?? (via ? [] : allFavorites)
            sp.skipped = own.map { favoritesSkipped[$0.id] ?? [] } ?? (via ? [] : favoritesSkipped.keys.sorted().flatMap { favoritesSkipped[$0] ?? [] })
            sp.profile = ImportProfileMap.arcProfileFolder(space["profile"]).map {
                ImportedProfile(folder: $0, name: profileNames[$0] ?? ChromiumImporter.fallbackName(for: $0))
            }
            if sp.profile == nil { sp.historyProfileName = profileNames["Default"] }
            if let p = pinnedID, let c = items[p] { sp.pinned = (c["childrenIds"] as? [String] ?? []).compactMap(convert) }
            if let t = todayID, let c = items[t] { sp.today = (c["childrenIds"] as? [String] ?? []).compactMap(convert) }
            sp.skipped += refused
            refused = []
            plan.spaces.append(sp)
        }

        if via, malformed || plan.spaces.count != spaceTitleByID.count {
            throw ImportError.unreadable("Arc sidebar tree")
        }

        // Archive
        if let adata = archive,
           let aroot = try? JSONSerialization.jsonObject(with: adata) as? [String: Any],
           let aitems = aroot["items"] as? [Any] {
            for case let e as [String: Any] in aitems {
                guard let si = e["sidebarItem"] as? [String: Any], let d = si["data"] as? [String: Any],
                      let tab = d["tab"] as? [String: Any] else { continue }
                guard let u = tab["savedURL"] as? String, ImportedAddress.keeps(u) else {
                    let title = si["title"] as? String ?? tab["savedTitle"] as? String ?? ""
                    if let skip = ImportSkip.leftOut(tab["savedURL"] as? String, title: title, kind: .archive) {
                        plan.archiveSkipped.append(skip)
                    } else if via, tab["savedURL"] as? String == nil {
                        plan.archiveSkipped.append(ImportSkip(title: L10n.via("Missing address", "缺少网址"), url: "", reason: .unreadable, kind: .archive))
                    }
                    continue
                }
                let reason = (e["reason"] as? String) == "auto" ? ArchiveReason.auto : .manual
                let arcSpaceID: String? = tagged(e["source"], "space")
                if via, let sid = arcSpaceID, spaceTitleByID[sid] == nil {
                    plan.archiveSkipped.append(ImportSkip(title: L10n.via("Original space not found", "找不到原空间"), url: "", reason: .unreadable, kind: .archive))
                    continue
                }
                let spaceTitle = arcSpaceID.flatMap { spaceTitleByID[$0] }
                plan.archive.append(ImportedArchiveEntry(arcSpaceID: arcSpaceID, customTitle: si["title"] as? String, pageTitle: tab["savedTitle"] as? String ?? "",
                                                         url: u, archivedAt: refDate(e["archivedAt"]), reason: reason, spaceTitle: spaceTitle,
                                                         faviconPath: (si["id"] as? String).flatMap { faviconFile(forItemID: $0, in: "ArchiveItemsFaviconCache") },
                                                         arcID: via ? si["id"] as? String : nil,
                                                         fromLittleWindow: (e["source"] as? [String: Any])?["littleArc"] != nil))
            }
            plan.archive.sort { $0.archivedAt > $1.archivedAt }
            if via {
                var seen = Set<String>()
                plan.archive.removeAll { $0.arcID.map { !seen.insert($0).inserted } ?? false }
            }
            // As many as Cra's archive keeps (#614), as the Crest import takes; the older ones are listed as left out.
            if plan.archive.count > ArchiveLimit.kept {
                plan.archiveSkipped += plan.archive[ArchiveLimit.kept...].map {
                    ImportSkip(title: $0.customTitle ?? $0.pageTitle, url: $0.url, reason: .olderArchive(limit: ArchiveLimit.kept), kind: .archive)
                }
                plan.archive.removeLast(plan.archive.count - ArchiveLimit.kept)
            }
        } else if via, archive != nil {
            plan.archiveSkipped.append(ImportSkip(title: L10n.via("Arc archive", "Arc 归档"), url: "", reason: .unreadable, kind: .archive))
        }

        // Settings
        if let wdata = BrowserImportPolicy.read(supportDir.appendingPathComponent("StorableWindows.json")),
           let wroot = try? JSONSerialization.jsonObject(with: wdata) as? [String: Any],
           let prefs = wroot["sidebarViewPreferences"] as? [String: Any], let w = prefs["sidebarWidth"] as? Double {
            plan.settings.sidebarWidth = w
        }
        if let threshold = preference("autoArchiveTimeThreshold") as? String {
            plan.settings.autoArchive = AutoArchiveThreshold(rawValue: threshold)
        }
        plan.settings.showToolbar = showsToolbar
        plan.settings.toolbarShowsFullURL = showsFullURL
        plan.settings.siteProfiles = siteProfileFolders.sorted { $0.key < $1.key }.map { ImportedSiteProfile(site: $0.key, folder: $0.value) }
        plan.settings.habits = ArcHabitsImport.values(in: habitPreferences)
        if let ldata = BrowserImportPolicy.read(supportDir.appendingPathComponent("StorableLinkRouting.json")),
           let lroot = try? JSONSerialization.jsonObject(with: ldata) as? [String: Any] {
            plan.settings.defaultLinkDestination = linkDestination(lroot["defaultDestination"], spaceTitles: spaceTitleByID)
            plan.settings.linkRoutes = (lroot["rules"] as? [[String: Any]] ?? []).compactMap { linkRoute($0, spaceTitles: spaceTitleByID) }
        }
        return plan
    }

    /// Arc's `automaticLiveFolderData` for a GitHub folder: `dataSource {github: {}}`, `filter
    /// {github: {_0: {attributes, hiddenRepositories [{owner, name}]}}}`, `hiddenItems [{url: {_0}}]`.
    /// Its `lastFetch` stays behind, so the folder refreshes as soon as Cra runs (#215).
    static func liveFolder(_ value: Any?) -> LiveFolderData? {
        guard let data = value as? [String: Any], (data["dataSource"] as? [String: Any])?["github"] != nil else { return nil }
        var live = LiveFolderData()
        if let filter: [String: Any] = tagged(data["filter"], "github") {
            if let bits = filter["attributes"] as? Int { live.filter.attributes = GitHubLiveFilter.Attributes(rawValue: bits).intersection(.all) }
            live.filter.hiddenRepositories = (filter["hiddenRepositories"] as? [[String: Any]] ?? []).compactMap { r in
                guard let owner = r["owner"] as? String, let name = r["name"] as? String else { return nil }
                return "\(owner)/\(name)"
            }
        }
        live.hiddenItems = (data["hiddenItems"] as? [Any] ?? []).compactMap { tagged($0, "url") }
        return live
    }

    /// One Air Traffic Control rule: `sourceComponents[0].componentType.urlMatch` is
    /// `{_0: {contains: {}} | {matches: {}}, _1: text}`.
    private static func linkRoute(_ rule: [String: Any], spaceTitles: [String: String]) -> ImportedLinkRoute? {
        guard let dest = linkDestination(rule["destination"], spaceTitles: spaceTitles),
              let component = (rule["sourceComponents"] as? [[String: Any]])?.first,
              let type = component["componentType"] as? [String: Any],
              let urlMatch = type["urlMatch"] as? [String: Any],
              let text = urlMatch["_1"] as? String else { return nil }
        let style: LinkMatchStyle = (urlMatch["_0"] as? [String: Any])?["matches"] != nil ? .equals : .contains
        return ImportedLinkRoute(match: style, text: text, destination: dest)
    }

    /// `{littleArc: {_0: <profile>}}` or `{space: {_0: {mostRecent: {}}}}`; a specific
    /// space is recognised by its id anywhere inside either. Arc's editor never wrote a
    /// Little Arc with a space, but one written by hand loaded in that space's profile;
    /// Cra's Little Window route can name the space (#258).
    private static func linkDestination(_ value: Any?, spaceTitles: [String: String]) -> ImportedLinkDestination? {
        guard let d = value as? [String: Any] else { return nil }
        func sourceID(_ v: Any) -> String? {
            if let s = v as? String, spaceTitles[s] != nil { return s }
            if let o = v as? [String: Any] { return o.values.lazy.compactMap(sourceID).first }
            if let a = v as? [Any] { return a.lazy.compactMap(sourceID).first }
            return nil
        }
        if let little = d["littleArc"] { return .littleWindow(arcID: sourceID(little)) }
        guard let space = d["space"] else { return nil }
        return sourceID(space).map { .space(arcID: $0) } ?? .mostRecentSpace
    }

    /// Arc caches favicons as 32x32 PNGs named md5(item id): the sidebar's in SidebarItemsFaviconCache,
    /// archived tabs' in ArchiveItemsFaviconCache.
    static func faviconFile(forItemID id: String, in cache: String = "SidebarItemsFaviconCache") -> String? {
        let digest = Insecure.MD5.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        let path = supportDir.appendingPathComponent("\(cache)/\(digest)").path
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }
}

// MARK: - Dia

enum DiaImporter {
    /// CRA_DIA_DIR points a test instance at a made-up profile (Tests/Fixtures/Dia).
    static let supportDir = ProcessInfo.processInfo.environment["CRA_DIA_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Dia", isDirectory: true)
    static var userData: URL { supportDir.appendingPathComponent("User Data", isDirectory: true) }

    static var isAvailable: Bool {
        FileManager.default.fileExists(atPath: supportDir.appendingPathComponent("StorableProfileContainers.json").path) || hasEncryptedSidebar
    }

    /// Dia 1.55 and later: the sidebar is in encrypted tabs.db files, read with the Keychain secret.
    static var hasEncryptedSidebar: Bool { hasEncryptedSidebar(userData: userData) }
    static func hasEncryptedSidebar(userData: URL) -> Bool { !DiaSidebar.databases(userData: userData).isEmpty }

    /// With the "Dia Safe Storage" secret the spaces come from Dia's sidebar database; without
    /// it (or from an older Dia) from the files Dia kept before 1.55, which no longer follow
    /// the sidebar: the open tabs as of then and the bookmarks bar. A secret that opens no
    /// sidebar database throws rather than fall back to those stale files. The sidebar database and
    /// favicons come from `userData`, the older files and the archive from `dir`.
    static func plan(secret: String? = nil, supportDir dir: URL = DiaImporter.supportDir, userData: URL = DiaImporter.userData) throws -> ImportPlan {
        guard secret == nil || BrowserImportPolicy.legacy else { throw CredentialImportError.disabled }
        guard isAvailable else { throw ImportError.notFound("Dia") }
        var plan = ImportPlan(source: "Dia")
        if let secret, hasEncryptedSidebar(userData: userData) {
            plan.spaces = DiaSidebar.spaces(userData: userData, rootKey: ChromiumCrypto.key(fromSecret: secret))
            if plan.spaces.isEmpty { throw ImportError.unreadable("Dia's spaces and tabs") }
        } else {
            addLegacySidebar(to: &plan, supportDir: dir, userData: userData)
        }
        addArchive(to: &plan, supportDir: dir)
        ImportFavicons.attach(to: &plan, folder: "cra-dia-favicons", from: ImportSource.Kind.dia.iconStores(dataDir: userData))
        return plan
    }

    private static func addLegacySidebar(to plan: inout ImportPlan, supportDir: URL, userData: URL) {
        // Open tabs and the favorites container.
        if let data = BrowserImportPolicy.read(supportDir.appendingPathComponent("StorableProfileContainers.json")),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let containers = root["containers"] as? [[String: Any]] {
            var openTabs: [ImportedItem] = [], openSkipped: [ImportSkip] = []
            for c in containers {
                let idInfo = c["id"] as? [String: Any]
                let kind = idInfo?["container"] as? [String: Any]
                let isFavorites = kind?["favorites"] != nil
                for tab in c["tabs"] as? [[String: Any]] ?? [] {
                    guard let contents = tab["contents"] as? [[String: Any]] else { continue }
                    for content in contents {
                        guard let variant = content["variant"] as? [String: Any], let web = variant["webContent"] as? [String: Any],
                              let w = web["_0"] as? [String: Any], let url = w["url"] as? String else { continue }
                        guard ImportedAddress.keeps(url) else {
                            let skip = ImportSkip.leftOut(url, title: w["title"] as? String ?? "", kind: isFavorites ? .favorites : .tabs)
                            if isFavorites { plan.skipped += [skip].compactMap { $0 } } else { openSkipped += [skip].compactMap { $0 } }
                            continue
                        }
                        let item = ImportedItem(pageTitle: w["title"] as? String ?? "", url: url, createdAt: refDate(tab["creationDate"]))
                        if isFavorites { plan.favorites.append(item) } else { openTabs.append(item) }
                    }
                }
            }
            if !openTabs.isEmpty { plan.spaces.append(ImportedSpace(title: "Dia", emoji: "🌀", theme: nil, today: openTabs, skipped: openSkipped)) }
            else { plan.skipped += openSkipped }
        }

        // Bookmarks: Dia keeps imported Arc spaces as folders on the bookmarks bar.
        let profiles = (try? FileManager.default.contentsOfDirectory(atPath: userData.path)) ?? []
        for prof in profiles where prof == "Default" || prof.hasPrefix("Profile ") {
            let bm = supportDir.appendingPathComponent("User Data/\(prof)/Bookmarks")
            guard let data = BrowserImportPolicy.read(bm), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let roots = root["roots"] as? [String: Any], let bar = roots["bookmark_bar"] as? [String: Any] else { continue }
            // The tile a bookmark left out is listed on: favorites for the bar's own and its Favorites folder's.
            var kind = ImportKind.tabs, refused: [ImportSkip] = []
            func convert(_ node: [String: Any]) -> ImportedItem? {
                let name = node["name"] as? String ?? ""
                if node["type"] as? String == "url", let u = node["url"] as? String, ImportedAddress.keeps(u) {
                    return ImportedItem(customTitle: name.isEmpty ? nil : name, pageTitle: name, url: u)
                }
                if node["type"] as? String == "url" { ImportSkip.leftOut(node["url"] as? String, title: name, kind: kind).map { refused.append($0) } }
                if node["type"] as? String == "folder" {
                    let kids = (node["children"] as? [[String: Any]] ?? []).compactMap(convert)
                    return ImportedItem(customTitle: name, pageTitle: name, url: nil, isFolder: true, children: kids)
                }
                return nil
            }
            // A row goes with the space its bookmark's folder becomes, else with the plan.
            func file(_ skips: [ImportSkip], in space: String?) {
                if let i = space.flatMap({ t in plan.spaces.firstIndex { $0.title == t } }) { plan.spaces[i].skipped += skips } else { plan.skipped += skips }
            }
            for child in bar["children"] as? [[String: Any]] ?? [] {
                kind = child["type"] as? String == "url" || (child["name"] as? String)?.lowercased() == "favorites" ? .favorites : .tabs
                refused = []
                guard let item = convert(child) else { file(refused, in: nil); continue }
                if item.isFolder {
                    if item.pageTitle.lowercased() == "favorites" { plan.favorites.append(contentsOf: item.children.filter { !$0.isFolder }) }
                    else if !item.children.isEmpty {
                        if let i = plan.spaces.firstIndex(where: { $0.title == item.pageTitle }) { plan.spaces[i].pinned.append(contentsOf: item.children) }
                        else { plan.spaces.append(ImportedSpace(title: item.pageTitle, emoji: "📁", theme: nil, pinned: item.children)) }
                    }
                    file(refused, in: kind == .favorites || item.children.isEmpty ? nil : item.pageTitle)
                } else {
                    plan.favorites.append(item)
                    file(refused, in: nil)
                }
            }
            kind = .tabs
            refused = []
            if let other = roots["other"] as? [String: Any], let kids = (other["children"] as? [[String: Any]])?.compactMap(convert), !kids.isEmpty {
                plan.spaces.append(ImportedSpace(title: "Other Bookmarks", emoji: "🔖", theme: nil, pinned: kids))
                file(refused, in: "Other Bookmarks")
            } else {
                file(refused, in: nil)
            }
        }
    }

    private static func addArchive(to plan: inout ImportPlan, supportDir: URL) {
        // Auto-archive store (best effort; shape varies between Dia versions).
        if let data = BrowserImportPolicy.read(supportDir.appendingPathComponent("StorableAutoArchive.json")),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let containers = root["containers"] as? [[String: Any]] {
            for c in containers {
                for t in c["archivedTabs"] as? [[String: Any]] ?? [] {
                    if let (url, title) = firstURL(in: t) {
                        plan.archive.append(ImportedArchiveEntry(customTitle: nil, pageTitle: title, url: url,
                                                                 archivedAt: refDate(t["archivedAt"] ?? t["archiveDate"] ?? t["date"]), reason: .auto, spaceTitle: "Dia"))
                    } else if let (url, title) = anyURL(in: t), let skip = ImportSkip.notAWebPage(url, title: title, kind: .archive) {
                        plan.archiveSkipped.append(skip)
                    }
                }
            }
        }
    }

    private static func firstURL(in obj: Any) -> (String, String)? {
        if let d = obj as? [String: Any] {
            if let u = d["url"] as? String, u.hasPrefix("http") { return (u, d["title"] as? String ?? "") }
            for v in d.values { if let r = firstURL(in: v) { return r } }
        } else if let a = obj as? [Any] {
            for v in a { if let r = firstURL(in: v) { return r } }
        }
        return nil
    }

    /// The first address of any scheme, for an archived tab `firstURL` finds none in.
    private static func anyURL(in obj: Any) -> (String, String)? {
        if let d = obj as? [String: Any] {
            if let u = d["url"] as? String { return (u, d["title"] as? String ?? "") }
            return d.values.lazy.compactMap(anyURL).first
        }
        return (obj as? [Any])?.lazy.compactMap(anyURL).first
    }
}

// MARK: - Applying

extension SidebarStore {
    struct ImportResult {
        var failed = false
        var loginConflict = false
        var freshProfiles: [String: UUID] = [:]
        var googleShortcuts = 0
        var spaces = 0; var tabs = 0; var folders = 0; var archived = 0; var spaceIDs: [UUID] = []
        /// The Cra profile each source profile of an imported space landed in.
        var profiles = ImportProfileMap()
        /// The source profiles of the imported spaces, each with the Cra profile its typed addresses go on (#809).
        var historySources: [ImportHistorySource] = []
        /// How much of the plan is in Cra, and what was left out, a tile each.
        var report = ImportReports(tabs: 0, favorites: [], archive: 0, skipped: [])
        /// How many of Cra's switches took Arc's value (#1726); none when they already had it.
        var habits = 0
    }

    /// Preserve other browsers' import behavior. Arc retries use the stable source IDs,
    /// including when the user renamed the imported space after the first run.
    @discardableResult
    func apply(_ plan: ImportPlan, includeArchive: Bool, includeSettings: Bool, replacing: [UUID] = []) -> ImportResult {
        var result = importWorkspace(plan, includeArchive: includeArchive, includeSettings: includeSettings, replacing: replacing)
        // Account preferences are local and outside the workspace journal. Bind
        // only profiles created by this import, after the batch has committed.
        guard !result.failed, let bindings = plan.loginBindings else { return result }
        var assignments: [UUID: UUID] = [:]
        for (source, profile) in result.freshProfiles {
            if case .google(let account) = bindings[source] { assignments[profile] = account }
        }
        if !assignments.isEmpty, ViaGoogleAccounts.select(assignments, in: self) {
            result.googleShortcuts = assignments.count
        }
        return result
    }

    private func importWorkspace(_ plan: ImportPlan, includeArchive: Bool, includeSettings: Bool, replacing: [UUID]) -> ImportResult {
        if plan.diaExport {
            guard let snapshot = plan.diaWorkspace() else { return ImportResult(failed: true) }
            return applyingWorkspaceImport(arc: false) { unused in
                let before = spaceOrder
                let result = applyPlan(snapshot, includeArchive: false, includeSettings: false, replacing: [], origins: &unused)
                guard !result.failed else { return result }
                guard spaceOrder == before + result.spaceIDs, matchesDiaWorkspace(snapshot, result: result) else {
                    return ImportResult(failed: true)
                }
                return result
            }
        }
        if plan.source == "Arc" {
            return applyingWorkspaceImport(arc: true) { origins in
                applyPlan(plan, includeArchive: includeArchive, includeSettings: includeSettings, replacing: replacing, origins: &origins)
            }
        }
        var unused = ArcOrigins()
        return applyPlan(plan, includeArchive: includeArchive, includeSettings: includeSettings, replacing: replacing, origins: &unused)
    }

    /// Compare each destination row before committing. A count alone can't detect a moved
    /// subtree, two same-name groups folded into one, or a URL copied to another profile.
    private func matchesDiaWorkspace(_ plan: ImportPlan, result: ImportResult) -> Bool {
        guard result.spaceIDs.count == plan.spaces.count, result.tabs == plan.tabCount,
              result.folders == plan.folderCount else { return false }
        var seen = Set<UUID>()
        func matches(_ entries: [ImportedItem], in parent: UUID) -> Bool {
            guard let ids = items[parent]?.children, ids.count == entries.count else { return false }
            for (entry, id) in zip(entries, ids) {
                guard seen.insert(id).inserted, let row = items[id], row.parentID == parent else { return false }
                if entry.isFolder {
                    guard row.isFolder, row.title == (entry.customTitle ?? entry.pageTitle),
                          matches(entry.children, in: id) else { return false }
                } else {
                    guard let tab = row.tab, tab.url == entry.url, tab.savedTitle == entry.pageTitle,
                          row.title == entry.customTitle else { return false }
                }
            }
            return true
        }
        var fresh = Set<UUID>()
        for (source, id) in zip(plan.spaces, result.spaceIDs) {
            guard let space = spaces[id], let binding = plan.loginBindings?[source.historySource],
                  matches(source.pinned, in: space.pinnedContainerID), matches(source.today, in: space.todayContainerID)
            else { return false }
            switch binding {
            case .existing(let target):
                guard space.profileID == target else { return false }
            case .fresh, .google:
                guard let profile = space.profileID, fresh.insert(profile).inserted,
                      matches(source.favorites, in: space.favoritesContainerID) else { return false }
            }
        }
        return true
    }

    private func applyPlan(_ plan: ImportPlan, includeArchive: Bool, includeSettings: Bool, replacing: [UUID],
                           origins: inout ArcOrigins) -> ImportResult {
        var result = ImportResult()
        guard acceptsImportLogins(plan, origins: origins) else {
            result.failed = true
            result.loginConflict = true
            return result
        }
        let selected = Set(plan.spaces.compactMap(\.arcID))
        var plan = plan
        // An omitted Arc space must never be resolved to an unrelated, same-named space.
        plan.archive.removeAll { entry in entry.arcSpaceID.map { !selected.contains($0) } ?? false }
        // A tab or favorite Cra already has (an earlier import, the same address twice here) counts as copied.
        result.report = plan.report(includeArchive: includeArchive)

        // A pinned tab that has navigated still counts as present via its home URL.
        func existingURLs(under container: UUID) -> Set<String> {
            Set(tabs(under: container).flatMap { [$0.tab?.url, $0.tab?.savedURL].compactMap { $0 } })
        }

        // Each host's favicon first, for every item (also ones skipped as duplicates): what
        // suggestions and a tab imported with no icon show.
        func file(_ key: String) -> URL { AppPaths.favicons.appendingPathComponent(FaviconCache.fileName(key)) }
        func copyFavicon(_ src: String?, url: String?) {
            guard let src, let key = url.flatMap(FaviconKey.key(for:)) else { return }
            let dst = file(key)
            if !FileManager.default.fileExists(atPath: dst.path) {
                try? FileManager.default.copyItem(atPath: src, toPath: dst.path)
            }
        }
        func copyFavicons(_ items: [ImportedItem]) {
            for it in items {
                if it.isFolder { copyFavicons(it.children) } else { copyFavicon(it.faviconPath, url: it.url) }
            }
        }
        copyFavicons(plan.favorites)
        for sp in plan.spaces { copyFavicons(sp.favorites); copyFavicons(sp.pinned); copyFavicons(sp.today) }
        if includeArchive { for e in plan.archive { copyFavicon(e.faviconPath, url: e.url) } }

        // The icon the other browser had for this very tab, under the tab's own key (FaviconKey, #211).
        // Arc keeps one per sidebar item, so a Google Doc and a Sheet come with different ones; under
        // the host alone they all showed one icon, and that of whichever page there loaded last (#673).
        func ownIconKey(_ src: String?, url: String?, tabID: UUID) -> String? {
            guard let src, let site = url.flatMap(FaviconKey.key(for:)) else { return nil }
            let key = FaviconKey.key(site: site, tabID: tabID)
            let dst = file(key)
            return (try? FileManager.default.copyItem(atPath: src, toPath: dst.path)) != nil ? key : nil
        }

        let viaArc = plan.source == "Arc" && !BrowserImportPolicy.legacy
        let oldSpaces = Set(origins.spaces.values)
        var mapped = origins.items ?? [:]
        var claimed = Set(mapped.values)
        let previousItems = viaArc && !oldSpaces.isEmpty ? Set(self.items.all.keys) : []
        // Older versions only recorded spaces. Adopt existing siblings one-to-one on
        // their first retry, never by URL across an entire subtree or across profiles.
        func adopt(_ it: ImportedItem, under parent: UUID) -> UUID? {
            children(of: parent).first { local in
                guard previousItems.contains(local.id), !claimed.contains(local.id) else { return false }
                if it.split != nil {
                    return local.split != nil && children(of: local.id).compactMap { $0.tab?.savedURL } == it.children.compactMap(\.url)
                }
                if it.isFolder { return local.isFolder && local.title == (it.customTitle ?? it.pageTitle) }
                return it.url != nil && (local.tab?.savedURL == it.url || local.tab?.url == it.url)
            }?.id
        }
        func insert(_ items: [ImportedItem], into parent: UUID, skip: Set<String>, pinned: Bool) {
            // Arc's unscoped list is empty. Do not consume the focused profile's
            // legacy adoption pass before its actual shared favorites arrive.
            guard !items.isEmpty else { return }
            var skip = skip
            let prefix = parent.uuidString + ":"
            let upgrade = viaArc && !oldSpaces.isEmpty && mapped[prefix] == nil
            if viaArc { mapped[prefix] = parent }
            for it in items {
                let key = it.arcID.map { prefix + $0 }
                var match: SidebarItem?
                if let key {
                    let prior = mapped[key] ?? (upgrade ? adopt(it, under: parent) : nil)
                    if let prior, let local = self.items[prior], local.parentID == parent {
                        mapped[key] = prior
                        claimed.insert(prior)
                        if !it.isFolder || it.split != nil { continue }
                        match = local
                    }
                }
                if let live = it.liveFolder {
                    insertLiveFolder(it, live, into: parent, pinned: pinned)
                } else if let layout = it.split {
                    // Arc's split (#979): its panes as tabs, then one split of them in their place. Panes
                    // already here (an earlier import) stay where they are.
                    var ids: [UUID: Int] = [:]
                    for (i, pane) in it.children.enumerated() {
                        guard let url = pane.url, key != nil || !skip.contains(url) else { continue }
                        skip.insert(url)
                        ids[insertTab(pane, into: parent, pinned: pinned)] = i
                    }
                    let order = ids.sorted { $0.value < $1.value }.map(\.key)
                    guard order.count > 1, let split = createSplit(with: order, inPlace: true) else { continue }
                    if let key {
                        mapped[key] = split.id
                        self.items[split.id]?.createdAt = it.createdAt
                        for (id, i) in ids {
                            if let pane = it.children[i].arcID { mapped[split.id.uuidString + ":" + pane] = id }
                        }
                    }
                    if it.customTitle != nil { rename(split.id, to: it.customTitle) }
                    if var item = self.items[split.id], var data = item.split {
                        data.orientation = layout.orientation
                        data.widthFactors = Dictionary(uniqueKeysWithValues: ids.compactMap { id, i in
                            layout.widthFactors.indices.contains(i) ? layout.widthFactors[i].map { (id, $0) } : nil
                        })
                        if let f = layout.focusIndex, let id = ids.first(where: { $0.value == f })?.key { data.focusTabID = id }
                        item.data = .split(data)
                        self.items[split.id] = item
                    }
                } else if it.isFolder {
                    let name = it.customTitle ?? it.pageTitle
                    // Re-importing must not duplicate folders: reuse one with the same name.
                    let folder: SidebarItem
                    if let match {
                        folder = match
                    } else if !plan.diaExport, key == nil, let existing = children(of: parent).first(where: { $0.isFolder && ($0.title ?? "") == name }) {
                        folder = existing
                    } else {
                        folder = createFolder(named: name, in: parent, open: false)
                        if let key {
                            mapped[key] = folder.id
                            self.items[folder.id]?.createdAt = it.createdAt
                        }
                        result.folders += 1
                    }
                    if let pick = it.folderIconPick, self.items[folder.id]?.folderIconPick == nil {
                        self.items[folder.id]?.folderIconPick = pick
                    }
                    insert(it.children, into: folder.id, skip: existingURLs(under: folder.id), pinned: pinned)
                } else if let url = it.url, plan.diaExport || key != nil || !skip.contains(url) {
                    skip.insert(url)
                    let id = insertTab(it, into: parent, pinned: pinned)
                    if let key { mapped[key] = id }
                }
            }
        }

        @discardableResult
        func insertTab(_ it: ImportedItem, into parent: UUID, pinned: Bool) -> UUID {
            var tab = SidebarItem.tab(it.url ?? "", title: it.pageTitle, parent: parent)
            tab.title = it.customTitle
            tab.createdAt = it.createdAt
            tab.isUnread = it.unread
            // An open tab was alive in the other browser: auto-archive counts from the import,
            // not from when the tab was made (Dia keeps tabs for weeks with auto-clean off).
            if var t = tab.tab {
                t.muted = it.muted
                t.timeLastActiveAt = pinned ? it.createdAt : clock.now
                if self.items[parent]?.isLiveFolder == true { t.liveItemURL = it.liveItemURL }
                if let key = ownIconKey(it.faviconPath, url: it.url, tabID: tab.id) { t.faviconKey = key }
                tab.data = .tab(t)
            }
            insertItem(tab, into: parent, at: nil)
            result.tabs += 1
            return tab.id
        }

        // A space has one GitHub live folder: importing again fills the one it has.
        func insertLiveFolder(_ it: ImportedItem, _ live: LiveFolderData, into parent: UUID, pinned: Bool) {
            guard let sid = self.spaceID(ofItem: parent), !isIncognito(space: sid) else { return }
            let folder: SidebarItem
            if let existing = self.liveFolder(live.source, inSpace: sid) {
                folder = existing
            } else {
                folder = createFolder(named: it.customTitle ?? it.pageTitle, in: parent, open: false)
                self.items[folder.id]?.liveFolder = live
                result.folders += 1
            }
            // A child that stands for no live item stays out, a folder with every tab in it.
            func tabs(_ item: ImportedItem) -> [ImportedItem] { item.isFolder ? item.children.flatMap(tabs) : [item] }
            for tab in it.children.filter({ $0.liveItemURL == nil }).flatMap(tabs) {
                result.report[.tabs].copied -= 1
                if let url = tab.url { result.report[.tabs].skipped.append(ImportSkip(title: tab.customTitle ?? tab.pageTitle, url: url, reason: .notALiveItem)) }
            }
            insert(it.children.filter { $0.liveItemURL != nil }, into: folder.id, skip: existingURLs(under: folder.id), pinned: pinned)
        }

        let current = focusedSpace.favoritesContainerID
        insert(plan.favorites, into: current, skip: existingURLs(under: current), pinned: true)

        // Other importers supply only the title. Arc uses the ID even for same-named spaces.
        var imported: [String: UUID] = [:]
        var arcSpaces: [String: UUID] = [:]
        func spaceID(titled title: String) -> UUID? {
            imported[title.lowercased()] ?? orderedSpaces.first { $0.title.caseInsensitiveCompare(title) == .orderedSame }?.id
        }
        func freeTitle(_ title: String) -> String {
            let taken = Set(orderedSpaces.filter { !replacing.contains($0.id) }.map { $0.title.lowercased() })
            guard taken.contains(title.lowercased()) else { return title }
            var n = 2
            while taken.contains("\(title) \(n)".lowercased()) { n += 1 }
            return "\(title) \(n)"
        }

        // Display names are editable and may coincide, so only a recorded folder mapping
        // can identify an Arc profile. Other importers keep their existing name matching.
        for sp in plan.spaces {
            var profileID: UUID?
            if let target = plan.loginBindings?[sp.historySource] {
                switch target {
                case .existing(let id): profileID = id
                case .fresh, .google:
                    let id = result.freshProfiles[sp.historySource] ?? createProfile(name: sp.loginSource.name).id
                    result.freshProfiles[sp.historySource] = id
                    profileID = id
                }
            } else if let source = sp.profile {
                let profile: BrowserProfile
                if sp.arcID != nil {
                    profile = profiles.first { $0.id == origins.profiles[source.folder] } ?? createProfile(name: source.name)
                    origins.profiles[source.folder] = profile.id
                } else {
                    profile = importedProfile(named: source.name)
                }
                profileID = profile.id
                result.profiles.folders[source.folder] = profile.directoryName
            } else {
                result.profiles.folders["Default"] = "Default"
            }
            let prior = sp.arcID.flatMap { origins.spaces[$0] }.flatMap { spaces[$0] }
            let space: Space
            if let prior, prior.profileID == profileID, !isStandalone(space: prior.id) {
                space = prior
            } else {
                space = createSpace(title: freeTitle(sp.title), emoji: sp.emoji, symbol: sp.symbol, theme: sp.theme, focus: false)
                if let profileID { setProfile(profileID, forSpace: space.id) }
            }
            if let id = sp.arcID {
                origins.spaces[id] = space.id
                arcSpaces[id] = space.id
            }
            let history = ImportHistorySource(folder: sp.historySource, profile: self.space(space.id)?.profileID)
            if plan.loginBindings == nil, !result.historySources.contains(history) { result.historySources.append(history) }
            result.spaceIDs.append(space.id)
            // The onboarding report counts mapped spaces, like already-present tabs in its report.
            result.spaces = result.spaceIDs.count
            if imported[sp.title.lowercased()] == nil { imported[sp.title.lowercased()] = space.id }
            // With shared favorites (#154) the profile picks which list the space shows.
            let favorites = self.space(space.id)?.favoritesContainerID ?? space.favoritesContainerID
            insert(sp.favorites, into: favorites, skip: existingURLs(under: favorites), pinned: true)
            insert(sp.pinned, into: space.pinnedContainerID, skip: existingURLs(under: space.pinnedContainerID), pinned: true)
            insert(sp.today, into: space.todayContainerID, skip: existingURLs(under: space.todayContainerID), pinned: false)
        }
        for id in replacing where !result.spaceIDs.contains(id) { deleteSpace(id) }

        if viaArc { origins.items = mapped }
        if includeArchive {
            var archived = origins.archives ?? [:]
            let existing = Set(archive.map(\.id))
            let upgrade = viaArc && !oldSpaces.isEmpty && origins.archives == nil
            var candidates = upgrade ? Dictionary(grouping: archive.indices, by: { archive[$0].item.tab?.url ?? "" }) : [:]
            let known = Dictionary(grouping: archive, by: \.sourceSpaceID).mapValues { Set($0.compactMap { $0.item.tab?.url }) }
            let anySpace = Set(archive.compactMap { $0.item.tab?.url })
            var entries: [ArchivedItem] = []
            for e in plan.archive {
                let sid = e.arcSpaceID.map { arcSpaces[$0] } ?? e.spaceTitle.flatMap(spaceID(titled:))
                if let id = e.arcID {
                    if let prior = archived[id], existing.contains(prior) { continue }
                    if let index = candidates[e.url]?.firstIndex(where: {
                        archive[$0].sourceSpaceID == sid && abs(archive[$0].archivedAt.timeIntervalSince(e.archivedAt)) < 1
                    }), let prior = candidates[e.url]?.remove(at: index) {
                        archived[id] = archive[prior].id
                        if e.fromLittleWindow { markImportedLittleWindow(at: prior) }
                        continue
                    }
                } else if e.arcSpaceID == nil ? anySpace.contains(e.url) : known[sid]?.contains(e.url) == true { continue }
                if viaArc, archive.count + entries.count >= ArchiveLimit.kept {
                    result.report[.archive].copied -= 1
                    result.report[.archive].skipped.append(ImportSkip(title: e.pageTitle, url: e.url, reason: .olderArchive(limit: ArchiveLimit.kept), kind: .archive))
                    continue
                }
                var item = SidebarItem.tab(e.url, title: e.pageTitle, parent: nil)
                item.title = e.customTitle
                if var t = item.tab, let key = ownIconKey(e.faviconPath, url: e.url, tabID: item.id) {
                    t.faviconKey = key
                    item.data = .tab(t)
                }
                var entry = ArchivedItem(archivedAt: e.archivedAt, reason: e.reason, sourceSpaceID: sid, wasPinned: false, item: item)
                if e.fromLittleWindow { entry.fromLittleWindow = true }
                if let id = e.arcID { archived[id] = item.id }
                entries.append(entry)
            }
            if viaArc { origins.archives = archived }
            appendArchived(contentsOf: entries)
            result.archived += entries.count
        }

        if includeSettings {
            if let a = plan.settings.autoArchive { settings.autoArchive = a }
            if let w = plan.settings.sidebarWidth { prefs.sidebarWidth = SidebarWidth.clamped(w) }
            if let t = plan.settings.showToolbar { settings.showToolbar = t }
            if let f = plan.settings.toolbarShowsFullURL { settings.toolbarShowsFullURL = f }
            // Arc's switches (#1726), on a copy: setting `settings` saves it and runs its hooks, so only when one changed.
            var switches = settings
            result.habits = ArcHabitsImport.apply(plan.settings.habits, to: &switches)
            if result.habits > 0 {
                settings = switches
                CraLog.note("import: \(result.habits) of Arc's switches")
            }
            func destination(_ d: ImportedLinkDestination) -> LinkDestination? {
                switch d {
                case .mostRecentSpace: return .mostRecentSpace
                case .littleWindow(nil): return .littleWindowInUse
                case .littleWindow(let id?): return arcSpaces[id].map { .littleWindow(space: $0) }
                case .space(let id): return arcSpaces[id].map { .space($0) }
                }
            }
            if let d = plan.settings.defaultLinkDestination, let target = destination(d) { settings.defaultLinkDestination = target }
            for r in plan.settings.linkRoutes where !settings.linkRoutes.contains(where: { $0.match == r.match && $0.text == r.text }) {
                guard let target = destination(r.destination) else { continue }
                settings.linkRoutes.append(LinkRoute(match: r.match, text: r.text, destination: target))
            }
            // Little Arc's profile per site, on the Cra profile its folder became; a folder no imported
            // space is on has no Cra profile, and its sites follow the window used last.
            func profile(folder: String) -> RememberedProfile? {
                if folder == "Default" { return RememberedProfile(id: nil) }
                return result.profiles.folders[folder].flatMap { dir in profiles.first { $0.directoryName == dir } }.map { RememberedProfile(id: $0.id) }
            }
            prefs.siteProfiles.adopt(Dictionary(plan.settings.siteProfiles.compactMap { pick in profile(folder: pick.folder).map { (pick.site, $0) } },
                                                uniquingKeysWith: { a, _ in a }))
        }
        // Arc's ⌘T memory (#1726) joins what Cra's bar learned; importing again adds nothing.
        let picks = adoptCommandBarPicks(plan.commandBarPicks)
        if picks > 0 { CraLog.note("import: \(picks) command bar picks") }
        touchAfterImport()
        return result
    }

    /// After an import (#809): what was typed in the source browser's profiles (Chromium History's typed
    /// counts, Firefox's and Zen's typed visits, #1341) goes into history.json on the Cra profiles their
    /// spaces landed on, so ⌘T completes a site's name as it did there; the pages visited there last go with them,
    /// without a typed count, so ⌘T's history rows know them as the other browser's did (ImportedVisitHistory, #1761).
    /// The Histories are read off the main thread; `done` hears how many entries changed.
    func importTypedHistory(userData: URL, sources: [ImportHistorySource], kind: ImportSource.Kind = .chromium,
                            done: (@MainActor (Int) -> Void)? = nil) {
        // A folder name read from the other browser's files is only ever one folder under `userData`.
        let sources = sources.filter { !$0.folder.isEmpty && !$0.folder.contains("/") && $0.folder != "." && $0.folder != ".." }
        guard !sources.isEmpty else { done?(0); return }
        Self.wholeHistory.copying += 1
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let rows = sources.map { (source: $0, rows: kind.history(dataDir: userData, folder: $0.folder)) }
            defer {
                // Then the whole history, for the profiles' Chromium history (#1726): after `done`, so nothing about the
                // import waits for it, a file per source profile that the engine takes in on its history thread.
                let folder = AppPaths.file(WholeHistoryImport.folder)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var copied = 0
                for source in sources {
                    let job = WholeHistoryImport.Job(profile: source.profile)
                    if kind.copyWholeHistory(dataDir: userData, folder: source.folder, to: folder.appendingPathComponent(job.fileName)) { copied += 1 }
                }
                // A history the browser keeps of its own (Yab's, #2108) goes to the first space's profile.
                if let first = sources.first {
                    let job = WholeHistoryImport.Job(profile: first.profile)
                    if kind.copyOwnHistory(dataDir: userData, to: folder.appendingPathComponent(job.fileName)) { copied += 1 }
                }
                // Done copying before the engine is handed a file, in the same block: a launch's clean-up between the two
                // took the next half-written copy for one still being written and left it.
                DispatchQueue.main.async { [weak self] in
                    Self.wholeHistory.copying -= 1
                    if copied > 0 { self?.takeWholeHistory() }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // Merged into Cra's own history, so that is read first.
                self.waitForSecondaryLoad()
                var changed = 0, visited = 0
                for (source, rows) in rows {
                    let entries = ImportedTypedHistory.merging(rows.typed, into: self.history, profile: source.profile)
                    self.adoptHistory(entries)
                    changed += entries.count
                    // After the typed ones, so a page both typed and visited keeps its typed count.
                    let pages = ImportedVisitHistory.merging(rows.visited, into: self.history, profile: source.profile)
                    self.adoptHistory(pages)
                    visited += pages.count
                }
                if changed > 0 { CraLog.note("import: \(changed) typed addresses into history") }
                if visited > 0 { CraLog.note("import: \(visited) visited pages into history") }
                changed += visited
                done?(changed)
            }
        }
    }

    /// Hands the next whole-history file of the data folder to the engine (WholeHistoryImport, #1726), and the one after
    /// once it's in, one at a time; a file stays until the engine has every row, so one left by a quit goes in at the
    /// next launch (`atLaunch` also clears copies a quit cut short before it). Files for a profile that's gone are removed.
    func takeWholeHistory(atLaunch: Bool = false) {
        let handoff = Self.wholeHistory
        guard !handoff.taking, let engine = handoff.engine else { return }
        let fm = FileManager.default
        let folder = AppPaths.file(WholeHistoryImport.folder)
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        // An import begun at once (the first launch's) may still be writing its copy: a half-written one is a quit's only
        // while nothing is copying.
        if atLaunch && handoff.copying == 0 {
            for name in names where name.hasSuffix(".part") { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
        }
        let jobs = WholeHistoryImport.jobs(fileNames: names, knownProfiles: Set(profiles.map(\.id)))
        for name in jobs.drop { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
        guard let job = jobs.run.first else { return }
        handoff.taking = true
        let file = folder.appendingPathComponent(job.fileName)
        engine(file, WholeHistoryImport.engineQuery, profilePath(profile: job.profile)) { [weak self] added in
            guard let self else { return }
            handoff.taking = false
            guard WholeHistoryImport.finished(engineAnswer: added) else {
                CraLog.note("import: the whole history goes into the profile's Chromium history at the next launch")
                return
            }
            try? fm.removeItem(at: file)
            CraLog.note(added >= 0 ? "import: \(added) pages into the profile's Chromium history" : "import: a whole history the engine couldn't read")
            self.takeWholeHistory()
        }
    }

    /// What hands whole-history files to the engine, held here and not in the store's @Observable body.
    static let wholeHistory = WholeHistoryHandoff()

    /// The Cra profile a source profile becomes: one already there of the same name is reused, so
    /// importing again (or rebuilding from Arc) doesn't add "Work" twice.
    private func importedProfile(named name: String) -> BrowserProfile {
        profiles.first { $0.name == name } ?? createProfile(name: name)
    }

    // MARK: Rebuild from Arc (GitHub #131)

    /// Spaces an import from before Cra kept Arc's profiles left on Default, that Arc has on a
    /// profile of their own (matched by name).
    func arcProfileMoves(_ plan: ImportPlan) -> [ArcProfileRebuild.Move] {
        let cra = orderedSpaces.map { ArcProfileRebuild.CraSpace(id: $0.id, title: $0.title, movable: $0.profileID == nil && !isIncognito(space: $0.id)) }
        let arc = plan.spaces.map { ArcProfileRebuild.ArcSpace(title: $0.title, folder: $0.profile?.folder, name: $0.profile?.name ?? "Default") }
        return ArcProfileRebuild.moves(cra: cra, arc: arc)
    }

    /// Puts each space on the Cra profile its Arc profile becomes; what Arc's profiles map to.
    @discardableResult
    func applyArcProfileMoves(_ moves: [ArcProfileRebuild.Move]) -> ImportProfileMap {
        var map = ImportProfileMap(folders: ["Default": "Default"])
        for m in moves where spaces[m.spaceID] != nil {
            let profile = map.folders[m.folder].flatMap { f in profiles.first { $0.directoryName == f } } ?? importedProfile(named: m.profileName)
            map.folders[m.folder] = profile.directoryName
            setProfile(profile.id, forSpace: m.spaceID)
        }
        return map
    }
}

/// The engine's side of WholeHistoryImport (#1726), for SidebarStore.takeWholeHistory.
@MainActor
final class WholeHistoryHandoff {
    /// Imports a whole-history file into a profile's Chromium history (CraEngineRuntime.importHistory): the file, the
    /// query to read it with, the profile's path, and what the engine answers. Set by the app; the store tests stand in.
    var engine: ((_ file: URL, _ query: String, _ profilePath: String?, _ done: @escaping @MainActor (Int) -> Void) -> Void)?
    /// A file is with the engine.
    var taking = false
    /// Imports still writing their copies.
    var copying = 0
}
