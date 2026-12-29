import AppKit
import Observation
import SwiftUI

// The onboarding and import flow, after Dia 1.54's Onboarding module (see
// docs/arc-reverse-engineering.md, "Dia import onboarding" and "Dia onboarding
// steps"). First launch runs Dia's order: cover page, default browser, privacy,
// import (browser → Safari export / unlock passwords → spaces → extensions →
// progress → passwords result), pinned tabs, personalization, outro. Import
// from the menu runs only the import part.

enum ImportStep: Int, Comparable {
    case cover, defaultBrowser, privacy
    case source, safariExport, passwordsFile, unlock, spaces, extensions, progress, credentialsResult
    case pinnedTabs, personalization, outro
    static func < (a: ImportStep, b: ImportStep) -> Bool { a.rawValue < b.rawValue }
}

/// One tile on the progress step (Dia's CategoryItemView).
struct ImportCategory: Identifiable {
    enum State { case waiting, working, done, failed }
    let id: String
    let title: String
    let symbol: String
    var detail: String
    var state: State = .waiting
    /// The tile's count of what came over; its skipped items open from the tile.
    var report: ImportReport?
}

extension ImportPlan {
    var isEmpty: Bool { spaces.isEmpty && favorites.isEmpty && archive.isEmpty }
}

/// What the app does once the flow ends: focus the first imported space and,
/// when extensions or passwords and cookies came in, relaunch so Chromium
/// loads them.
struct ImportOutcome {
    var focusSpaceID: UUID?
    var extensionsImported = 0
    var credentialsStaged = false
    var skipped = false
    var needsRelaunch: Bool { extensionsImported > 0 || credentialsStaged }
}

/// A site offered on the pinned tabs step (Dia's PinnedTabButton).
struct PinCandidate: Identifiable, Hashable {
    var id: String { host }
    let host: String
    let name: String
    let url: String
}

@MainActor
@Observable
final class ImportFlowModel {
    /// Browsers with something to bring over; only these can be picked.
    let sources = ImportSource.allCases.filter(\.isAvailable)

    var step: ImportStep

    /// Direction of the last step change, for the slide transition.
    var forward = true

    private(set) var source: ImportSource?

    private(set) var plan: ImportPlan?

    private(set) var loadError: String?

    /// Reads the picked browser's plan; a later pick drops an earlier one's.
    private let planLoader = ImportPlanLoader()

    /// macOS won't let Cra read the picked browser's folder until Cra has Full Disk Access.
    private(set) var needsFullDiskAccess = false

    var selectedSpaces: Set<Int> = []

    var includeFavorites = true

    var includeArchive = true

    var includeSettings = true

    var includeHistory = false
    var viaDia: Bool { source?.kind.usesDiaExport == true }
    var diaSummary: String? {
        guard let plan, plan.diaExport else { return nil }
        let favorites = plan.spaces.reduce(0) { $0 + $1.favorites.count }
        let skipped = plan.spaces.reduce(0) { $0 + $1.skipped.count }
        let groups = plan.folderCount
        let groupCount = L10n.via(groups == 1 ? "1 group" : "\(groups) groups", "\(groups) 个分组")
        var counts = [L10n.plural("%lld spaces", plan.spaces.count), groupCount,
                      L10n.plural("%lld tabs", plan.tabCount - favorites), L10n.plural("%lld favorites", favorites)]
        if skipped > 0 {
            counts.append(L10n.via("\(skipped) skipped (internal or local)", "跳过 \(skipped) 个内部或本地链接"))
        }
        return counts.joined(separator: " · ")
    }
    var viaArc: Bool { ViaBuild.enabled && source?.kind == .arc }
    var includeArcExtensions = false
    private(set) var arcSpaceDetails: [String] = []
    private(set) var arcOutcome: String?

    var usesLoginChoices = false
    var loginChoices: [String: ViaImportLogin] = [:]
    private(set) var loginStatus: String?

    var offersLoginChoices: Bool {
        guard ViaBuild.enabled, let source, !selectedSpaces.isEmpty, !store.isStandalone(space: store.focusedSpaceID) else { return false }
        return [.arc, .dia, .chromium].contains(source.kind)
    }

    var selectedPlan: ImportPlan? {
        guard let selected = plan?.selecting(spaces: selectedSpaces, favorites: includeFavorites) else { return nil }
        guard usesLoginChoices else { return selected }
        let bindings = Dictionary(uniqueKeysWithValues: selected.loginSources.map { ($0.folder, loginChoices[$0.folder] ?? .fresh) })
        return selected.forLogins(bindings)
    }

    var googleAccounts: [ViaGoogleAccounts.Choice] {
        offersLoginChoices ? ViaGoogleAccounts.choices(store) : []
    }

    var localLogins: [(id: UUID?, label: String)] {
        let ids: [UUID?] = [nil] + store.profiles.map(\.id)
        // A profile's primary shortcut may belong to another login environment.
        let labels = ViaSpaceMenu.labels(ids.map { SpaceMenuTitle.plain(store.profileName($0)).title })
        return zip(ids, labels).map { (id: $0.0, label: $0.1) }
    }

    var offersHistory: Bool {
        ViaBuild.enabled && !viaDia && !selectedSpaces.isEmpty && source?.kind.keepsTypedHistory == true
    }
    var usesBookmarksFile: Bool {
        source?.kind == .bookmarksFile || (!BrowserImportPolicy.legacy && source?.kind == .safari)
    }

    /// The space the preview shows: the last one hovered or toggled.
    var previewSpace: Int? {
        didSet { if previewSpace != oldValue { openPreviewFolders = [] } }
    }

    /// The folders open in the preview (ImportPreviewRow.id). Another space starts with its own closed.
    private(set) var openPreviewFolders: Set<[Int]> = []

    private(set) var extensions: [ImportableExtension] = []

    var selectedExtensions: Set<String> = []

    private(set) var categories: [ImportCategory] = []

    private(set) var failures: [String] = []

    private(set) var finished = false

    private(set) var importedExtensionCount = 0

    private var importedSpaceID: UUID?

    /// The Cra profiles the import put the source's profiles on (Arc, GitHub #131).
    private var importedProfiles = ImportProfileMap()

    // Default browser step: Dia's NewDefaultBrowserViewModel options.
    var setAsDefault = true

    var launchAtLogin = LoginItemChoice()

    private(set) var applyingSystemOptions = false

    private(set) var systemError: String?

    let system = SystemIntegration.shared

    // Unlock step (Dia's ImportProfilePickerView): profiles whose passwords and cookies come over.
    private(set) var credentialProfiles: [ChromiumProfile] = []

    var selectedProfiles: Set<String> = []

    private(set) var unlocking = false

    /// Read and decrypted, staged for the next launch once the import runs.
    private(set) var credentials = ImportedCredentials()

    private(set) var credentialError: String?

    /// Dia's sidebar could not be unlocked or read; the unlock step says so and offers a retry.
    private(set) var unlockError: String?

    private(set) var credentialsAttempted = false

    private(set) var credentialsStaged = false

    // Safari export / Firefox passwords file.
    private(set) var exportFileName: String?

    private(set) var exportError: String?

    private(set) var readingExport = false
    private var exportGeneration = 0

    private var exportTopSites: [TopSite] = []

    // Pinned tabs step.
    private(set) var pinCandidates: [PinCandidate] = []

    private(set) var pinIcons: [String: NSImage] = [:]

    var selectedPins: Set<String> = []

    private var pinsLoaded = false

    // Personalization step.
    private(set) var chosenTheme: Int?

    private var faviconCache: [String: NSImage] = [:]

    private let store: SidebarStore

    private let favicons: FaviconCache

    /// First launch: the flow is the onboarding, so it cannot be closed, only skipped or finished.
    let firstRun: Bool

    /// The first launch's intro over the cover (#1877), while it plays.
    private(set) var intro: FirstLaunchIntroPlayer?

    let onClose: () -> Void

    private let onFinish: (ImportOutcome) -> Void

    init(store: SidebarStore, favicons: FaviconCache, firstRun: Bool, onClose: @escaping () -> Void,
         onFinish: @escaping (ImportOutcome) -> Void) {
        self.store = store
        self.favicons = favicons
        self.firstRun = firstRun
        self.onClose = onClose
        self.onFinish = onFinish
        step = firstRun ? .cover : .source
        setAsDefault = !system.isDefaultBrowser
        if firstRun { startIntro() }
    }

    /// Once per Mac, before the cover; never with Reduce Motion on.
    private func startIntro() {
        let start = FirstLaunchIntro.start(firstRun: firstRun, played: store.settings.introPlayed,
                                           reduceMotion: ReduceMotion.isOn)
        switch start {
        case .plays: CraLog.note("first launch intro: plays")
        case .notFirstLaunch: return
        case .alreadyPlayed: CraLog.note("first launch intro: not shown, played before")
        case .reduceMotion: CraLog.note("first launch intro: not shown, Reduce motion is on")
        }
        guard start == .plays else { return }
        store.settings.introPlayed = true
        intro = FirstLaunchIntroPlayer { [weak self] _ in self?.intro = nil }
    }
}

extension ImportFlowModel {
    /// What the browser step shows: every browser Cra imports from in ImportSourceList's order, the ones this Mac
    /// has something to bring over from first and the rest after them, dimmed (#1917).
    var listedSources: [ImportSource] {
        let byID = Dictionary(uniqueKeysWithValues: ImportSource.allCases.map { ($0.id, $0) })
        return ImportSourceList.ordered(ImportSource.allCases.map(\.id), importable: Set(sources.map(\.id))).compactMap { byID[$0] }
    }

    /// For scenarios (#1917): the browser step's cards in order, "*" after the ones that can be imported.
    var debugListedSources: String { listedSources.map { $0.id + (sources.contains($0) ? "*" : "") }.joined(separator: ",") }

    /// Nothing to offer once Cra already opens links.
    static var offersDefaultBrowserStep: Bool {
        let s = SystemIntegration.shared
        s.refreshDefaultBrowser()
        return !s.isDefaultBrowser
    }

    func finish() {
        onFinish(ImportOutcome(focusSpaceID: importedSpaceID, extensionsImported: importedExtensionCount,
                               credentialsStaged: credentialsStaged))
    }

    func go(_ s: ImportStep) {
        forward = s > step
        withAnimation(.easeInOut(duration: 0.28)) { step = s }
    }

    // MARK: Onboarding steps

    func continueFromCover() { go(Self.offersDefaultBrowserStep ? .defaultBrowser : .privacy) }

    /// Applies the ticked options in Dia's order (the default browser prompt first, then the login item), then moves on.
    /// Dia's "Add to Dock" row isn't here: it rewrote the Dock's preferences and restarted the Dock, which on macOS 26
    /// could leave the Mac with no Dock, wallpaper or ⌘Tab (#1962). Cra is in the Dock while it runs, and the Dock's
    /// own Options ▸ Keep in Dock keeps it there.
    func continueFromDefaultBrowser(applying: Bool = true) {
        guard !applyingSystemOptions else { return }
        Task { @MainActor in
            // After a refusal has been shown, Continue moves on instead of asking again.
            if applying && systemError == nil {
                applyingSystemOptions = true
                systemError = nil
                if setAsDefault && !system.isDefaultBrowser { await system.makeDefaultBrowser() }
                if let on = launchAtLogin.change(current: system.launchesAtLogin), let err = system.setLaunchAtLogin(on) { systemError = err }
                applyingSystemOptions = false
                // A refusal is worth reading before the step goes away.
                if systemError != nil { return }
            }
            go(.privacy)
        }
    }

    var adAwayEnabled: Bool {
        get { store.settings.adAwayEnabled }
        set { store.settings.adAwayEnabled = newValue }
    }

    var anudeepEnabled: Bool {
        get { store.settings.anudeepEnabled }
        set { store.settings.anudeepEnabled = newValue }
    }

    /// Dia's disclosure step, its other checkbox ("Help improve Dia by sharing content data"):
    /// usage stats and crash reports together, off until ticked (CraCore Sharing).
    var sharesToImproveCra: Bool {
        get { store.settings.sharesToImproveCra }
        set { store.settings.setSharesToImproveCra(newValue) }
    }

    /// Ticked or not, the row was the question: the sidebar's sharing card doesn't ask again.
    func continueFromPrivacy() {
        store.settings.askedToShare = true
        go(.source)
    }

    /// Skipping the import on first launch still shows the rest of the onboarding.
    func skipImport() {
        if firstRun { goToOnboardingTail() } else { onClose() }
    }

    private func goToOnboardingTail() {
        go(offersPinnedTabs ? .pinnedTabs : .personalization)
    }

    /// Ends the import part: the rest of the onboarding, or close.
    func afterImport() {
        if firstRun { goToOnboardingTail() } else { finish() }
    }

    // MARK: Source

    func select(_ s: ImportSource) {
        // Only a browser with something to bring over; the others are listed dimmed (ImportSourceList).
        guard s != source || loadError != nil, sources.contains(s) else { return }
        load(s)
    }

    /// Back from System Settings: read the browser again once Full Disk Access is on.
    func recheckFullDiskAccess() {
        guard needsFullDiskAccess, let source, !source.needsFullDiskAccess else { return }
        load(source)
    }

    static let fullDiskAccessSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    func openFullDiskAccessSettings() { NSWorkspace.shared.open(Self.fullDiskAccessSettings) }

    private func load(_ s: ImportSource) {
        source = s
        includeHistory = BrowserImportPolicy.legacy
        loadError = nil
        needsFullDiskAccess = s.needsFullDiskAccess
        credentials = ImportedCredentials()
        credentialError = nil
        unlockError = nil
        credentialsAttempted = false
        clearExport()
        exportTopSites = []
        plan = nil
        usesLoginChoices = false
        loginChoices = [:]
        loginStatus = nil
        selectedSpaces = []
        previewSpace = nil
        arcSpaceDetails = []
        includeArcExtensions = false
        if s.needsExportedFile || needsFullDiskAccess {
            planLoader.cancel()
        } else {
            planLoader.load({ try s.plan() }) { result in
                switch result {
                case .success(let p): self.setPlan(p)
                case .failure(let error):
                    self.loadError = self.viaArc
                        ? L10n.via("Can’t read Arc’s sidebar. Check your local data and select Arc again.", "无法读取本机 Arc 侧栏。请检查资料后重新选择 Arc。")
                        : error.localizedDescription
                }
            }
        }
        credentialProfiles = s.credentialProfiles
        selectedProfiles = Set(credentialProfiles.map(\.id))
        extensions = viaArc ? [] : s.extensions()
        selectedExtensions = ViaBuild.enabled ? [] : Set(extensions.filter { $0.isEnabled && !ExtensionStore.isInstalled(id: $0.id) }.map(\.id))
    }

    private func setPlan(_ p: ImportPlan) {
        if viaArc {
            guard !p.spaces.isEmpty else {
                loadError = L10n.via("No Arc spaces found. Check your local data and select Arc again.", "本机 Arc 中没有可导入的空间。请检查资料后重新选择 Arc。")
                return
            }
            let archived = p.archive.reduce(into: [String: Int]()) { counts, entry in
                if let id = entry.arcSpaceID { counts[id, default: 0] += 1 }
            }
            arcSpaceDetails = p.spaces.map { sp in
                let favorites = ImportPlan(source: p.source, spaces: [sp]).report(includeArchive: false)[.favorites].copied
                let count = sp.arcID.flatMap { archived[$0] } ?? 0
                return [L10n.plural("%lld tabs", sp.itemCount), L10n.plural("%lld favorites", favorites),
                        L10n.via("\(count) archived", "\(count) 归档"), sp.sourceProfileName ?? L10n.tr("Default")].joined(separator: " · ")
            }
        }
        plan = p
        selectedSpaces = Set(p.spaces.indices)
        previewSpace = p.spaces.isEmpty ? nil : 0
        includeFavorites = !p.favorites.isEmpty
        includeArchive = !p.archive.isEmpty || (viaArc && !p.archiveSkipped.isEmpty)
        includeSettings = !viaArc && !p.settings.isEmpty
    }

    var canContinueFromSource: Bool { source != nil && (plan != nil || source?.needsExportedFile == true) }

    func continueFromSource() {
        guard canContinueFromSource, let source else { return }
        if viaDia { go(.safariExport); return }
        switch source.kind {
        case .safari, .bookmarksFile: go(.safariExport)
        case .firefox, .zen: BrowserImportPolicy.legacy ? go(.passwordsFile) : goToSpaces()
        case .arc, .dia, .yab, .ardia, .phi, .crest, .chromium: credentialProfiles.isEmpty ? goToSpaces() : go(.unlock)
        }
    }

    /// The space picker, or straight on when the browser had nothing for the sidebar.
    func goToSpaces() {
        if plan?.isEmpty ?? true { continueFromSpaces() } else { go(.spaces) }
    }

    func toggleSpace(_ i: Int) {
        if viaDia { previewSpace = i; return }
        if selectedSpaces.contains(i) { selectedSpaces.remove(i) } else { selectedSpaces.insert(i) }
        if ViaBuild.enabled {
            includeHistory = false
            if selectedSpaces.isEmpty { usesLoginChoices = false }
            let sources = Set(selectedSpaces.compactMap { plan?.spaces[$0].historySource })
            loginChoices = loginChoices.filter { sources.contains($0.key) }
        }
        if viaArc {
            includeArcExtensions = false
            includeSettings = false
            extensions = []
            selectedExtensions = []
        }
        previewSpace = i
    }

    func toggleExtension(_ id: String) {
        if selectedExtensions.contains(id) { selectedExtensions.remove(id) } else { selectedExtensions.insert(id) }
    }

    var hasAnythingSelected: Bool {
        if usesLoginChoices { return offersLoginChoices && selectedPlan.map { store.acceptsImportLogins($0) } == true }
        if viaArc { return !selectedSpaces.isEmpty }
        return !selectedSpaces.isEmpty || (includeFavorites && !(plan?.favorites.isEmpty ?? true)) || includeArchive || includeSettings
    }

    func continueFromSpaces() {
        if usesLoginChoices {
            if hasAnythingSelected { startImport(withExtensions: false) }
            return
        }
        if viaArc {
            guard let source, let selection = selectedPlan, !selection.spaces.isEmpty else { return }
            guard includeArcExtensions else { startImport(withExtensions: false); return }
            selectedExtensions = []
            extensions = ExtensionImporter.arcExtensions(inUserData: source.dataDir, profiles: Set(selection.spaces.map(\.historySource)),
                                                         read: BrowserImportPolicy.read)
            go(.extensions)
        } else if extensions.isEmpty { startImport(withExtensions: false) } else { go(.extensions) }
    }

    /// The profiles an extension will load in, by name, while the picked spaces bring Arc profiles
    /// along; nil when it loads in every profile (GitHub #131).
    func profileNames(of e: ImportableExtension) -> [String]? {
        guard let plan else { return nil }
        if viaArc {
            return Set(plan.spaces.filter { e.sourceProfiles.contains($0.historySource) }.map { $0.sourceProfileName ?? L10n.tr("Default") }).sorted()
        }
        var map = ImportProfileMap()
        var names = ["Default": store.profileName(nil)]
        for sp in plan.selecting(spaces: selectedSpaces, favorites: false).spaces {
            if let p = sp.profile { map.folders[p.folder] = p.folder; names[p.folder] = p.name } else { map.folders["Default"] = "Default" }
        }
        // Cra profiles the import doesn't reuse keep counting as profiles the extension may miss.
        let others = store.profiles.filter { p in !names.values.contains(p.name) }.map(\.directoryName)
        guard let targets = map.extensionProfiles(sources: e.sourceProfiles, allFolders: Set(["Default"] + map.folders.values + others)) else { return nil }
        return targets.sorted { $0 == "Default" || ($1 != "Default" && (names[$0] ?? $0) < (names[$1] ?? $1)) }.map { names[$0] ?? $0 }
    }

    // MARK: Passwords and cookies

    func toggleProfile(_ id: String) {
        if selectedProfiles.contains(id) { selectedProfiles.remove(id) } else { selectedProfiles.insert(id) }
    }

    /// Dia 1.55 encrypts its sidebar with the same Keychain secret as passwords and cookies.
    var unlockReadsSidebar: Bool { BrowserImportPolicy.legacy && source?.kind == .dia && DiaImporter.hasEncryptedSidebar }

    /// Reads the Keychain secret (macOS asks for the login password) and
    /// decrypts the picked profiles' passwords and cookies, then moves on.
    func unlock() { unlock(profiles: credentialProfiles.filter { selectedProfiles.contains($0.id) }) }

    private func unlock(profiles: [ChromiumProfile]) {
        guard BrowserImportPolicy.legacy else { goToSpaces(); return }
        guard let source, let service = source.keychainService, let account = source.keychainAccount, !unlocking else { return }
        let readsSidebar = unlockReadsSidebar
        guard !profiles.isEmpty || readsSidebar else { goToSpaces(); return }
        unlocking = true
        credentialError = nil
        unlockError = nil
        Task { @MainActor in
            let (result, sidebar) = await Task.detached(priority: .userInitiated) { () -> (Result<ImportedCredentials, Error>, Result<ImportPlan, Error>?) in
                guard let secret = ChromiumCrypto.keychainSecret(service: service, account: account) else {
                    CraLog.note("import: no Keychain secret for \(service)")
                    let denied = CredentialImportError.keychainDenied(source.name)
                    return (.failure(denied), readsSidebar ? .failure(denied) : nil)
                }
                CraLog.note("import: unlocked \(service)\(readsSidebar ? ", reading the sidebar" : "")")
                let credentials = profiles.isEmpty ? .success(ImportedCredentials()) : Result {
                    try ChromiumImporter.credentials(browser: source.name, profiles: profiles, secret: secret, cookies: true, passwords: true)
                }
                return (credentials, readsSidebar ? Result { try DiaImporter.plan(secret: secret) } : nil)
            }.value
            unlocking = false
            switch sidebar {
            case .success(let plan)?: setPlan(plan)
            case .failure(let error)?:
                // Dia's older files no longer match its sidebar: stay here rather than import them.
                unlockError = error is CredentialImportError
                    ? L10n.tr("macOS didn't unlock Dia's data. Dia encrypts your spaces and tabs, so Via needs your computer password to bring them over.")
                    : L10n.tr("Via couldn't read your Dia spaces and tabs. This version of Dia may store them differently.")
                return
            case nil: break
            }
            guard !profiles.isEmpty else { goToSpaces(); return }
            credentialsAttempted = true
            switch result {
            case .success(let c): credentials = c
            case .failure(let e): credentials = ImportedCredentials(); credentialError = e.localizedDescription
            }
            goToSpaces()
        }
    }

    func skipCredentials() {
        credentials = ImportedCredentials()
        credentialsAttempted = false
        if unlockReadsSidebar { unlock(profiles: []) } else { goToSpaces() }
    }

    /// Safari's exported .zip or folder (bookmarks, history, passwords) or
    /// Firefox's (or Zen's) exported passwords CSV.
    func readExport(_ url: URL) {
        guard let source, !readingExport else { return }
        if !BrowserImportPolicy.legacy && !usesBookmarksFile && !viaDia {
            exportError = L10n.via("This export may contain passwords. Export bookmarks separately as HTML and choose that file.",
                                   "Via 暂不读取可能包含密码的浏览器导出文件。请使用单独导出的 HTML 书签。")
            return
        }
        clearExport()
        let generation = exportGeneration
        readingExport = true
        let kind = usesBookmarksFile ? ImportSource.Kind.bookmarksFile : source.kind
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<SafariExport, Error> in
                Result {
                    if kind.usesDiaExport {
                        return SafariExport(plan: try ViaDiaExport.read(url), logins: [], topSites: [])
                    }
                    if kind == .safari { return try SafariImporter.read(url) }
                    if kind == .bookmarksFile { return try BookmarksFileImporter.read(url) }
                    guard url.pathExtension.lowercased() == "csv", let text = try? String(contentsOf: url, encoding: .utf8) else {
                        throw SafariExportError.invalid
                    }
                    let logins = PasswordCSV.logins(in: text)
                    if logins.isEmpty { throw SafariExportError.invalid }
                    return SafariExport(plan: ImportPlan(source: source.name), logins: logins, topSites: [])
                }
            }.value
            guard generation == exportGeneration else { return }
            readingExport = false
            switch result {
            case .success(let export):
                exportFileName = url.lastPathComponent
                if kind.takesExportedFile { setPlan(export.plan) }
                exportTopSites = export.topSites
                credentials = ImportedCredentials(logins: export.logins)
                credentialsAttempted = !export.logins.isEmpty
            case .failure(let e):
                exportFileName = nil
                exportError = e.localizedDescription
            }
        }
    }

    func clearExport() {
        exportGeneration &+= 1
        readingExport = false
        openPreviewFolders.removeAll()
        loginChoices.removeAll()
        usesLoginChoices = false
        exportFileName = nil
        exportError = nil
        credentials = ImportedCredentials()
        credentialsAttempted = false
        if source?.kind.takesExportedFile == true { plan = nil }
    }

    func continueFromExport() { if !readingExport, exportFileName != nil { goToSpaces() } }

    func skipExport() {
        clearExport()
        if source?.kind.takesExportedFile == true { afterImport() } else { goToSpaces() }
    }

    /// Back to the step that produced the passwords, for "Try Again".
    func retryCredentials() {
        guard BrowserImportPolicy.legacy, let source else { return }
        credentialsStaged = false
        switch source.kind {
        case .safari, .bookmarksFile: go(.safariExport)
        case .firefox, .zen: go(.passwordsFile)
        default: go(.unlock)
        }
    }

    var credentialsSucceeded: Bool { credentialError == nil && credentialsStaged }

    func continueFromProgress() {
        if credentialsAttempted { go(.credentialsResult) } else { afterImport() }
    }

    // MARK: Preview data

    var previewTheme: SpaceTheme? {
        // Personalization previews the picked swatch, or the space's current theme.
        if step == .personalization { return chosenTheme.map { SpaceTheme.presets[$0] } ?? store.focusedSpace.theme }
        guard let plan, let i = previewSpace, i < plan.spaces.count else { return nil }
        return plan.spaces[i].theme
    }

    enum PreviewList: Int { case pinned, today }

    /// What opens in the preview: a folder with something in it. A split's panes share its row.
    static func previewChildren(_ item: ImportedItem) -> [ImportedItem]? {
        item.isFolder && item.split == nil && !item.children.isEmpty ? item.children : nil
    }

    func previewRows(_ items: [ImportedItem], _ list: PreviewList) -> [ImportPreviewRow<ImportedItem>] {
        if usesLoginChoices, !viaArc, !viaDia, list == .pinned { return [] }
        return ImportPreviewRows.rows(items, list: list.rawValue, open: openPreviewFolders, children: Self.previewChildren)
    }

    func previewFavorites(of space: ImportedSpace) -> [ImportedItem] {
        usesLoginChoices && !viaDia ? [] : (space.favorites + (includeFavorites ? plan?.favorites ?? [] : [])).filter { !$0.isFolder }
    }

    func togglePreviewFolder(_ id: [Int]) {
        if openPreviewFolders.contains(id) { openPreviewFolders.remove(id) } else { openPreviewFolders.insert(id) }
    }

    func favicon(for item: ImportedItem) -> NSImage? {
        guard let url = item.url else { return nil }
        let key = item.faviconPath ?? url
        if let img = faviconCache[key] { return img }
        let img = item.faviconPath.flatMap { NSImage(contentsOfFile: $0) } ?? favicons.image(for: url)
        if let img { faviconCache[key] = img }
        return img
    }

    // MARK: Importing

    func startImport(withExtensions: Bool) {
        guard step != .progress else { return }
        let selection = selectedPlan ?? ImportPlan(source: source?.name ?? "")
        guard !viaArc || !selection.spaces.isEmpty else { return }
        let chosen = !usesLoginChoices && withExtensions && (!viaArc || includeArcExtensions) ? extensions.filter { selectedExtensions.contains($0.id) } : []
        // A tile with only skips still shows, so a file that could not be read is seen.
        let expected = selection.report(includeArchive: includeArchive)
        var cats: [ImportCategory] = []
        if !selection.spaces.isEmpty {
            cats.append(ImportCategory(id: "spaces", title: L10n.tr("Spaces"), symbol: "square.stack.fill",
                                       detail: L10n.plural("%lld spaces", selection.spaces.count)))
        }
        if expected[.tabs].isShown {
            cats.append(ImportCategory(id: "tabs", title: L10n.tr("Tabs & Folders"), symbol: "pin.fill", detail: L10n.plural("%lld tabs", expected[.tabs].copied)))
        }
        if expected[.favorites].isShown {
            cats.append(ImportCategory(id: "favorites", title: L10n.tr("Favorites"), symbol: "star.fill", detail: L10n.plural("%lld favorites", expected[.favorites].copied)))
        }
        if expected[.archive].isShown {
            cats.append(ImportCategory(id: "archive", title: L10n.tr("Archive"), symbol: "archivebox.fill", detail: L10n.plural("%lld tabs", expected[.archive].copied)))
        }
        if !credentials.logins.isEmpty {
            cats.append(ImportCategory(id: "passwords", title: L10n.tr("Passwords"), symbol: "key.fill", detail: L10n.plural("%lld passwords", credentials.logins.count)))
        }
        if !credentials.cookies.isEmpty {
            cats.append(ImportCategory(id: "cookies", title: L10n.tr("Sign-ins"), symbol: "person.badge.key.fill", detail: L10n.plural("%lld cookies", credentials.cookies.count)))
        }
        if !chosen.isEmpty {
            cats.append(ImportCategory(id: "extensions", title: L10n.tr("Extensions"), symbol: "puzzlepiece.extension.fill", detail: L10n.plural("%lld extensions", chosen.count)))
        }
        if includeSettings && !selection.settings.isEmpty {
            cats.append(ImportCategory(id: "settings", title: L10n.tr("Settings"), symbol: "gearshape.fill", detail: L10n.tr("Auto-archive")))
        }
        categories = cats
        failures = []
        arcOutcome = nil
        finished = false
        go(.progress)
        // A fresh install starts with one empty space; once real spaces arrive it only gets in the way.
        let emptyBefore = firstRun && !selection.diaExport && !selection.spaces.isEmpty
            ? store.orderedSpaces.filter { store.tabs(under: $0.pinnedContainerID).isEmpty && store.tabs(under: $0.todayContainerID).isEmpty }
            : []
        let priorSpaces = viaArc ? Set(store.orderedSpaces.map(\.id)) : []
        let result = store.apply(selection, includeArchive: includeArchive, includeSettings: includeSettings,
                                 replacing: emptyBefore.map(\.id))
        guard !result.failed else {
            for i in categories.indices { categories[i].state = .failed }
            if result.loginConflict {
                failures.append(L10n.via("Sign-ins changed or a space uses a different profile. Check the original profile and try again.",
                                         "登录环境发生变化，或已导入的空间使用其他 Profile。请核对原空间的 Profile 再重试。"))
            } else if viaDia {
                failures.append(L10n.via("Via couldn’t save the Dia workspace. Import canceled. Check the file and available storage.",
                                         "未能完整保存 Dia 工作区，本次导入已取消。请检查文件及磁盘空间。"))
            } else if ViaBuild.enabled {
                failures.append(L10n.via("Via couldn’t save this import. Check available storage and try again.", "无法保存导入的数据。请检查可用磁盘空间后重试。"))
            } else {
                failures.append(L10n.tr("Could not save the Arc import. Check available disk space and try again."))
            }
            finished = true
            return
        }
        // Only a successful import may link native messaging manifests (#757).
        if !viaDia, let source { NativeMessagingHosts.recordImport(from: source, into: AppPaths.chromiumCache) }
        importedSpaceID = result.spaceIDs.first
        importedProfiles = result.profiles
        if let bindings = selection.loginBindings {
            let fresh = result.freshProfiles.count
            let shortcuts = fresh - bindings.values.filter { $0 == .fresh }.count
            let summary = L10n.via("\(bindings.count - fresh) existing · \(fresh) new profiles. ",
                                   "沿用 \(bindings.count - fresh) 个已有 Profile，新建 \(fresh) 个独立 Profile。")
            if result.googleShortcuts < shortcuts {
                loginStatus = summary + L10n.via("Choose the missing Google shortcuts again in profile settings.", "Google 入口未保存，请在 Profile 设置中重新选择。")
            } else {
                loginStatus = summary + (shortcuts > 0
                    ? L10n.via("\(shortcuts) Google \(shortcuts == 1 ? "shortcut" : "shortcuts") added. Sign-ins stay in the original profile.", "已设置 \(shortcuts) 个 Google 入口，仍在原 Profile 登录。")
                    : L10n.via("No website sign-ins were imported from other browsers.", "未迁入其他浏览器的网站登录。"))
            }
        }
        if viaArc {
            arcOutcome = L10n.via("Added \(L10n.plural("%lld tabs", result.tabs)) including favorites · Folders \(result.folders) · Archived \(result.archived)",
                                  "新增 \(result.tabs) 个标签（含收藏）、\(result.folders) 个文件夹、\(result.archived) 条归档。")
        }
        // What was typed in the browser's profiles comes with their spaces, so ⌘T completes as it did there (#809).
        if !usesLoginChoices, includeHistory, let source, source.kind.keepsTypedHistory {
            store.importTypedHistory(userData: source.dataDir, sources: result.historySources, kind: source.kind)
        }
        favicons.reset()
        let creds = credentials, profiles = result.profiles
        Task { @MainActor in
            // Dia paces the tiles (ImportProgressController.progressUIIntervals) so
            // each category visibly lands; the sidebar work above is already done.
            for i in categories.indices {
                categories[i].state = .working
                switch categories[i].id {
                case "extensions":
                    await importExtensions(chosen, tile: i)
                case "passwords", "cookies":
                    // Both land in one staged file; the first tile writes it.
                    if !credentialsStaged && credentialError == nil {
                        let ok = await Task.detached(priority: .userInitiated) { CredentialImport.stage(creds, profiles: profiles) }.value
                        credentialsStaged = ok
                        if !ok { credentialError = L10n.tr("Via could not save the imported passwords and cookies.") }
                    }
                    try? await Task.sleep(nanoseconds: 420_000_000)
                    categories[i].state = credentialsStaged ? .done : .failed
                default:
                    if categories[i].id == "spaces" {
                        let reused = result.spaceIDs.filter(priorSpaces.contains).count
                        categories[i].detail = viaArc ? L10n.via("\(result.spaces - reused) new · \(reused) existing", "新增 \(result.spaces - reused) · 已有 \(reused)")
                                                      : L10n.plural("%lld spaces", result.spaces)
                    }
                    if let kind = ["tabs": ImportKind.tabs, "favorites": .favorites, "archive": .archive][categories[i].id] {
                        categories[i].detail = result.report[kind].summary
                        categories[i].report = result.report[kind]
                    }
                    try? await Task.sleep(nanoseconds: 420_000_000)
                    categories[i].state = .done
                }
            }
            // After the extensions are in: a reload drops pins of extensions Cra doesn't have.
            if !viaArc && (!ViaBuild.enabled || importedExtensionCount > 0) { seedPinnedExtensions(profiles) }
            finished = true
        }
    }

    /// Each profile the import used shows the toolbar pins its source profile had; Default first,
    /// so its list is in place before the file exists.
    private func seedPinnedExtensions(_ map: ImportProfileMap) {
        guard let source, map.bindsProfiles else { return }
        for (folder, target) in map.folders.sorted(by: { $0.value == "Default" && $1.value != "Default" }) {
            guard let ids = ExtensionImporter.pinnedIDs(inProfile: source.dataDir.appendingPathComponent(folder, isDirectory: true)) else { continue }
            ExtensionStore.shared.seedPinned(ids, inProfile: target)
        }
    }

    /// The Cra profiles an extension loads in: those the import put its source profiles on.
    private func targetProfiles(of ext: ImportableExtension) -> Set<String>? {
        if viaArc { return importedProfiles.viaExtensionProfiles(sources: ext.sourceProfiles) }
        return importedProfiles.extensionProfiles(sources: ext.sourceProfiles, allFolders: Set(["Default"] + store.profiles.map(\.directoryName)))
    }

    private func importExtensions(_ chosen: [ImportableExtension], tile i: Int) async {
        var failed: [String] = []
        let scoped = viaArc
        for ext in chosen {
            let profiles = targetProfiles(of: ext)
            if !ViaBuild.enabled, let profiles { CraLog.note("import: extension \(ext.id) for \(profiles.sorted().joined(separator: ", "))") }
            let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
                if scoped {
                    return (try? ExtensionStore.importScopedExtension(ext, profiles: profiles ?? [],
                                                                     copyFile: BrowserImportPolicy.copySnapshotFile)) != nil
                }
                return (try? ExtensionStore.importExtension(ext, profiles: profiles)) != nil
            }.value
            if ok { importedExtensionCount += 1 } else { failed.append(ext.name) }
        }
        if importedExtensionCount > 0 { store.settings.chromeEngine = true }
        categories[i].detail = L10n.plural("%lld extensions", importedExtensionCount)
        categories[i].state = failed.isEmpty ? .done : .failed
        if !failed.isEmpty {
            failures.append(scoped
                ? L10n.via("Via couldn’t safely import \(L10n.plural("%lld extensions", failed.count)).", "有 \(failed.count) 个扩展未能安全导入。")
                : L10n.tr("Extensions import failed for \(failed.joined(separator: ", "))"))
        }
    }

    /// Restarting is needed for extensions and for staged passwords and cookies.
    var needsRelaunch: Bool { importedExtensionCount > 0 || credentialsStaged }

    // MARK: Pinned tabs (Dia's PinnedTabsView)

    /// Shown unless the favorites grid already has a full row.
    var offersPinnedTabs: Bool { store.tabs(under: store.focusedSpace.favoritesContainerID).count < 4 }

    /// Dia's pre-pinnable apps (PinnedTabs/Icons/* in its Onboarding bundle).
    static let presetPins: [PinCandidate] = [
        PinCandidate(host: "mail.google.com", name: "Gmail", url: "https://mail.google.com/"),
        PinCandidate(host: "calendar.google.com", name: "Calendar", url: "https://calendar.google.com/"),
        PinCandidate(host: "app.slack.com", name: "Slack", url: "https://app.slack.com/"),
        PinCandidate(host: "notion.so", name: "Notion", url: "https://www.notion.so/"),
        PinCandidate(host: "github.com", name: "GitHub", url: "https://github.com/"),
        PinCandidate(host: "figma.com", name: "Figma", url: "https://www.figma.com/"),
        PinCandidate(host: "youtube.com", name: "YouTube", url: "https://www.youtube.com/"),
        PinCandidate(host: "open.spotify.com", name: "Spotify", url: "https://open.spotify.com/"),
        PinCandidate(host: "drive.google.com", name: "Drive", url: "https://drive.google.com/"),
        PinCandidate(host: "docs.google.com", name: "Docs", url: "https://docs.google.com/"),
        PinCandidate(host: "linear.app", name: "Linear", url: "https://linear.app/"),
        PinCandidate(host: "canva.com", name: "Canva", url: "https://www.canva.com/"),
    ]

    /// Most visited sites from the browser imported from (Dia's rankedTopSitesTask),
    /// then the presets, twelve in all; the first four visited sites start ticked. Without an
    /// import, only the presets: no other browser's history is read unasked (#757).
    func loadPinCandidates() {
        guard !pinsLoaded else { return }
        pinsLoaded = true
        // Via never suggests other profiles' top sites based on a space-scoped import.
        let source = ViaBuild.enabled || self.source?.kind.takesExportedFile == true || needsFullDiskAccess ? nil : self.source
        let fromExport = exportTopSites
        let existing = Set(store.tabs(under: store.focusedSpace.favoritesContainerID).compactMap { $0.tab.flatMap { FaviconKey.key(for: $0.url) } })
        pinCandidates = Self.presetPins
        let presetHosts = Self.presetPins.map(\.host)
        Task { @MainActor in
            let (sites, icons) = await Task.detached(priority: .userInitiated) { () -> ([TopSite], [String: NSImage]) in
                let sites = fromExport.isEmpty ? (source?.topSites(limit: 16) ?? []) : fromExport
                let hosts = sites.map(\.host) + presetHosts
                return (sites, source?.favicons(hosts: hosts) ?? [:])
            }.value
            var seen = Set<String>()
            var out: [PinCandidate] = []
            for s in sites where out.count < 6 && seen.insert(s.host).inserted && !existing.contains(s.host) {
                let preset = Self.presetPins.first { $0.host == s.host }
                out.append(preset ?? PinCandidate(host: s.host, name: Self.displayName(s), url: s.url))
            }
            let visited = out.prefix(4).map(\.host)
            for p in Self.presetPins where out.count < 12 && seen.insert(p.host).inserted { out.append(p) }
            pinIcons = icons
            pinCandidates = out
            selectedPins = Set(visited)
        }
    }

    private static func displayName(_ s: TopSite) -> String {
        let title = s.title.split(whereSeparator: { "|–—-·:".contains($0) }).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        if !title.isEmpty && title.count <= 18 { return title }
        let base = s.host.split(separator: ".").dropLast().last.map(String.init) ?? s.host
        return base.prefix(1).uppercased() + base.dropFirst()
    }

    func togglePin(_ host: String) {
        if selectedPins.contains(host) { selectedPins.remove(host) } else { selectedPins.insert(host) }
    }

    /// Adds the picked sites to the favorites grid and moves on.
    func continueFromPinnedTabs() {
        let picked = pinCandidates.filter { selectedPins.contains($0.host) }
        if !picked.isEmpty {
            var plan = ImportPlan(source: "Onboarding")
            plan.favorites = picked.map { ImportedItem(customTitle: $0.name, pageTitle: $0.name, url: $0.url) }
            store.apply(plan, includeArchive: false, includeSettings: false)
            for p in picked { if let icon = pinIcons[p.host], let key = FaviconKey.key(for: p.url) { favicons.store(icon, forKey: key) } }
        }
        go(.personalization)
    }

    // MARK: Personalization (Dia's PersonalizationView)

    func chooseTheme(_ i: Int) {
        chosenTheme = i
        var space = store.focusedSpace
        space.theme = SpaceTheme.presets[i]
        store.updateSpace(space)
    }

    var classicLayout: Bool {
        get { store.settings.showToolbar }
        set { store.settings.showToolbar = newValue }
    }

    func continueFromPersonalization() { go(.outro) }
}

/// Dia shows the import as its own 928×544 window with no title bar.
@MainActor
final class ImportWindowController: NSWindowController, NSWindowDelegate {
    static let size = NSSize(width: 928, height: 544)
    private let model: ImportFlowModel
    func beginDiaExport() {
        model.select(.dia)
        model.continueFromSource()
    }

    /// For scenarios (#1917): the browser step's cards in order, after going to that step as Get Started does.
    func debugShowSources() -> String {
        model.step = .source
        return model.debugListedSources
    }
    /// For scenarios: the space step's preview. "pick" reads Arc, "show" goes to the space step, "folder" clicks the first
    /// pinned folder's row, "bottom" scrolls to the end and "read" only reports: the rows, and how tall they are against
    /// the room the preview's scroll view has.
    func debugPreview(_ action: String) -> String {
        #if DEBUG
        if ViaBuild.quietTest, action.hasPrefix("dia-") {
            switch action {
            case "dia-load":
                beginDiaExport()
                model.readExport(DiaImporter.supportDir.appendingPathComponent("Workspace.md"))
            case "dia-review": model.continueFromExport()
            case "dia-google" where model.step == .spaces:
                guard let account = model.googleAccounts.first(where: { $0.owner != nil }),
                      let sources = model.plan?.loginSources else { return "ready=false" }
                model.usesLoginChoices = true
                for source in sources { model.loginChoices[source.folder] = .google(account.id) }
                return "ready=\(model.hasAnythingSelected)"
            case "dia-apply" where model.step == .spaces && model.hasAnythingSelected: model.continueFromSpaces()
            default: break
            }
            return "step=\(model.step) spaces=\(model.plan?.spaces.count ?? 0) groups=\(model.plan?.folderCount ?? 0) tabs=\(model.plan?.tabCount ?? 0) finished=\(model.finished) failed=\(model.exportError != nil || !model.failures.isEmpty)"
        }
        #endif
        switch action {
        case "pick": model.step = .source; model.select(.arc)
        case "show": model.goToSpaces()
        case "folder": if let row = debugPreviewRows.first(where: { ImportFlowModel.previewChildren($0.item) != nil }) { model.togglePreviewFolder(row.id) }
        case "bottom": if let v = debugPreviewScroll, let d = v.documentView { d.scroll(NSPoint(x: 0, y: d.isFlipped ? d.frame.height : 0)) }
        default: break
        }
        guard let plan = model.plan, let i = model.previewSpace else { return "step=\(model.step) plan=none" }
        let scroll = debugPreviewScroll
        let tall = scroll?.documentView?.frame.height ?? 0, room = scroll?.contentView.bounds.height ?? 0
        return "step=\(model.step) favorites=\(model.previewFavorites(of: plan.spaces[i]).count) rows=\(debugPreviewRows.count)"
            + " tall=\(Int(tall)) room=\(Int(room)) at=\(Int(scroll?.contentView.bounds.minY ?? 0))"
    }

    private var debugPreviewRows: [ImportPreviewRow<ImportedItem>] {
        guard let plan = model.plan, let i = model.previewSpace else { return [] }
        return model.previewRows(plan.spaces[i].pinned, .pinned) + model.previewRows(plan.spaces[i].today, .today)
    }

    /// The preview's scroll view: the one in the art panel, right of the step's own list.
    private var debugPreviewScroll: NSScrollView? {
        func find(_ v: NSView) -> NSScrollView? {
            if let s = v as? NSScrollView, s.convert(s.bounds, to: nil).minX > ImportMetrics.artX { return s }
            for sub in v.subviews { if let s = find(sub) { return s } }
            return nil
        }
        return window?.contentView.flatMap(find)
    }
    /// For scenarios: the privacy step, and whether its rows' texts fit on their lines (PrivacyStep.debugRows).
    func debugShowPrivacy() -> String {
        model.step = .privacy
        return "step=\(model.step) \(PrivacyStep(model: model, c: ImportColors(dark: false)).debugRows)"
    }
    /// For scenarios (#1962): "show" goes to the default browser step, "continue" presses its Continue with nothing
    /// ticked that asks macOS (the default browser prompt, a login item change), the press that restarted the Dock, and
    /// "read" says which step is up.
    func debugDefaultBrowserStep(_ action: String) -> String {
        switch action {
        case "show": model.step = .defaultBrowser
        case "continue":
            model.setAsDefault = false
            model.launchAtLogin = LoginItemChoice()
            model.continueFromDefaultBrowser()
        default: break
        }
        return "step=\(model.step) applying=\(model.applyingSystemOptions) error=\(model.systemError ?? "none")"
    }
    private let onClosed: () -> Void

    init(store: SidebarStore, favicons: FaviconCache, firstRun: Bool,
         onFinish: @escaping (ImportOutcome) -> Void, onClosed: @escaping () -> Void) {
        self.onClosed = onClosed
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                              styleMask: firstRun ? [.titled, .fullSizeContentView] : [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = firstRun ? L10n.tr("Welcome to Via") : L10n.tr("Import")
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(b)?.isHidden = true }
        var closeWindow: () -> Void = {}
        model = ImportFlowModel(store: store, favicons: favicons, firstRun: firstRun,
                                onClose: { closeWindow() },
                                onFinish: { outcome in closeWindow(); onFinish(outcome) })
        super.init(window: window)
        closeWindow = { [weak window] in window?.close() }
        window.delegate = self
        let host = NSHostingView(rootView: ImportFlowView(model: model))
        host.sizingOptions = []
        window.contentView = host
        // A titled window adds the title bar to the content rect; Dia's is 544 pt overall.
        window.setFrame(NSRect(origin: .zero, size: Self.size), display: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    var intro: FirstLaunchIntroPlayer? { model.intro }

    func show(over parent: NSWindow?) {
        guard let window else { return }
        if let p = parent {
            let f = p.frame
            window.setFrameOrigin(NSPoint(x: f.midX - Self.size.width / 2, y: f.midY - Self.size.height / 2))
        } else {
            window.centerOnTestScreen()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // The intro's clock starts once its window is up, so a slow first launch doesn't eat its start.
        model.intro?.begin()
    }

    func windowWillClose(_ notification: Notification) { onClosed() }
}
