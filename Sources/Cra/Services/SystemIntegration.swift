import AppKit
import Observation
import ServiceManagement
import UniformTypeIdentifiers

/// Default browser and login item: what Dia's onboarding step (NewDefaultBrowserController: DefaultBrowserClient,
/// LaunchAtLoginClient) and Arc's "Set as Default Browser" menu item change, and whether the Dock keeps Cra. Dia's
/// DockClient, which rewrote the Dock's preferences and ran `killall Dock`, is left out: on macOS 26 the Dock didn't
/// always come back (#1962), and Arc never touches the Dock. See docs/arc-reverse-engineering.md, "Default browser".
@MainActor
@Observable
final class SystemIntegration {
    static let shared = SystemIntegration()

    static var canChangeBrowser: Bool {
        ViaBuild.distribution || (!ViaBuild.enabled && Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") != nil)
    }
    nonisolated static let documents = ViaDefaultHandlers(ViaBuild.distribution ? Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") : nil)

    private(set) var isDefaultBrowser = false
    private(set) var browserNotice: String?
    private(set) var assignedDocuments = Set<String>()
    private(set) var documentNotice: String?
    /// The app that opens web links now, when it is not Cra.
    private(set) var defaultBrowserURL: URL?
    private(set) var isInDock = false
    private(set) var launchesAtLogin = false
    /// The system's "change your default web browser" dialog is up.
    private(set) var isPromptingDefault = false

    var defaultBrowserName: String? {
        defaultBrowserURL.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
    }

    private init() {
        refreshDefaultBrowser()
        refreshSoon()
        // The default browser and login items can change in System Settings while Cra runs.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshSoon() }
        }
    }

    /// How often each look ran since launch, for cra://debug?systemLooks (#1584), and how often the Dock's and the
    /// login item's ran on the main thread (systemLooksOnMain).
    @ObservationIgnored private(set) var looks = (browser: 0, dock: 0, loginItem: 0)
    @ObservationIgnored private(set) var looksOnMain = (dock: 0, loginItem: 0)

    /// Counts the looks made on the main thread, so one started off it before them doesn't bring back what was true then.
    @ObservationIgnored private var newest = (browser: 0, rest: 0)

    /// Every look at once, on the main thread, which can stand still for a second: only for the login item just changed,
    /// whose switch shows the answer. Anything else, the first look at launch included, is `refreshSoon`.
    private func refresh() {
        refreshDefaultBrowser()
        newest.rest += 1
        looks.dock += 1
        looksOnMain.dock += 1
        let docked = Dock.contains(bundleID: Bundle.main.bundleIdentifier ?? "", in: Dock.persistentApps())
        if isInDock != docked { isInDock = docked }
        looks.loginItem += 1
        looksOnMain.loginItem += 1
        let login = SMAppService.mainApp.status == .enabled
        if launchesAtLogin != login { launchesAtLogin = login }
    }

    /// The same looks at launch, for Cra coming forward and for a Settings page coming up, made off the main thread. The login
    /// item's status is a round trip to macOS's background task service (#1584), and made on every ⌘Tab back it held
    /// the main thread as Cra came to the front, where the windows wait for it (Discord, nyx: Cra took about a second
    /// to come forward). Settings froze the same way as it opened, 0.9 s for each page that asked.
    func refreshSoon() {
        let id = Bundle.main.bundleIdentifier ?? ""
        let started = newest
        Task.detached(priority: .userInitiated) { [weak self] in
            let browser = Self.browserStatus()
            let assigned = Self.assignedTypes()
            let docked = Dock.contains(bundleID: id, in: Dock.persistentApps())
            let login = SMAppService.mainApp.status == .enabled
            await self?.took(browser: browser, assigned: assigned, docked: docked, login: login, started: started)
        }
    }

    private func took(browser: (URL?, Bool), assigned: Set<String>, docked: Bool, login: Bool, started: (browser: Int, rest: Int)) {
        looks.browser += 1
        looks.dock += 1
        looks.loginItem += 1
        if started.browser == newest.browser { setDefaultBrowser(browser.0, isCra: browser.1) }
        guard started.rest == newest.rest else { return }
        if assignedDocuments != assigned { assignedDocuments = assigned; documentNotice = nil }
        if isInDock != docked { isInDock = docked }
        if launchesAtLogin != login { launchesAtLogin = login }
    }

    /// Only which app opens web links: what the Cra menu's Set as Default Browser row needs each time the menu opens.
    /// The menu ran the whole `refresh`, and the login item's status is a round trip to macOS's background task
    /// service, which can keep the main thread waiting: the Cra menu took about three seconds to open on a 2019
    /// MacBook Pro with macOS 15 (#1584).
    func refreshDefaultBrowser() {
        newest.browser += 1
        looks.browser += 1
        let (handler, current) = Self.browserStatus()
        setDefaultBrowser(handler, isCra: current)
    }

    private nonisolated static let links = [URL(string: "http://example.com")!, URL(string: "https://example.com")!]

    private nonisolated static func browserStatus() -> (URL?, Bool) {
        let app = Bundle.main.bundleURL
        for link in links.reversed() {
            let handler = NSWorkspace.shared.urlForApplication(toOpen: link)
            if !ViaDefaultHandlers.matches(handler, app: app) { return (handler, false) }
        }
        return (app, true)
    }

    private func setDefaultBrowser(_ handler: URL?, isCra: Bool) {
        if isDefaultBrowser != isCra { isDefaultBrowser = isCra }
        if isCra { browserNotice = nil }
        let other = isCra ? nil : handler
        if defaultBrowserURL != other { defaultBrowserURL = other }
    }

    /// Recheck each scheme: one macOS confirmation may already have assigned both.
    private func requestBrowser(_ app: URL) async -> Bool {
        guard Self.canChangeBrowser, !isPromptingDefault else { return false }
        isPromptingDefault = true
        defer { refreshDefaultBrowser(); isPromptingDefault = false }
        let workspace = NSWorkspace.shared
        return await ViaDefaultHandlers.assign(Self.links, to: app, current: { workspace.urlForApplication(toOpen: $0) }) {
            try await workspace.setDefaultApplication(at: app, toOpenURLsWithScheme: $0.scheme!)
        }
    }

    @discardableResult
    func makeDefaultBrowser() async -> Bool {
        guard !isPromptingDefault else { return false }
        browserNotice = nil
        let changed = await requestBrowser(Bundle.main.bundleURL)
        if ViaBuild.distribution && !isDefaultBrowser {
            browserNotice = L10n.via("Via is not the default for both link types. Check System Settings → Desktop & Dock → Default web browser.",
                                     "macOS 尚未把两种网页链接都交给这份 Via。可在「系统设置 → 桌面与程序坞 → 默认网页浏览器」中检查。")
        }
        return changed && isDefaultBrowser
    }

    /// Gives web links back to the chosen app after a trial.
    @discardableResult
    func makeDefaultBrowser(_ app: URL) async -> Bool {
        await requestBrowser(app)
    }

    private nonisolated static func assignedTypes() -> Set<String> {
        Set(documents.identifiers.filter { id in
            guard let type = UTType(id) else { return false }
            return ViaDefaultHandlers.matches(NSWorkspace.shared.urlForApplication(toOpen: type), app: Bundle.main.bundleURL)
        })
    }

    /// Only the signed release's declared groups are selectable. Never continue prompting after a refusal.
    func makeDefaultViewer(group: String? = nil) async {
        guard ViaBuild.distribution, !isPromptingDefault else { return }
        let ids = Self.documents.groups.filter { group == nil || $0.name == group }.flatMap(\.identifiers)
        guard !ids.isEmpty else { return }
        isPromptingDefault = true
        documentNotice = nil
        defer { isPromptingDefault = false }
        let workspace = NSWorkspace.shared, app = Bundle.main.bundleURL
        let types = ids.compactMap { UTType($0) }.filter { !$0.isDynamic }
        let applied = await ViaDefaultHandlers.assign(types, to: app, current: { workspace.urlForApplication(toOpen: $0) }) {
            try await workspace.setDefaultApplication(at: app, toOpen: $0)
        }
        newest.rest += 1
        assignedDocuments = Self.assignedTypes()
        let count = assignedDocuments.intersection(ids).count
        documentNotice = L10n.via("Via opens \(count) of \(ids.count) selected file types.", "本次所选类型已有 \(count)/\(ids.count) 项由 Via 打开。")
        if count < ids.count {
            documentNotice? += applied
                ? L10n.via(" macOS did not recognize some file types.", "当前系统未识别部分文件类型。")
                : L10n.via(" macOS did not confirm the change. No further requests were made.", "macOS 未确认更改，已停止后续请求。")
        }
    }

    /// Returns an error message when macOS refused the change.
    @discardableResult
    func setLaunchAtLogin(_ on: Bool) -> String? {
        defer { refresh() }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if on && SMAppService.mainApp.status == .requiresApproval {
                return L10n.tr("Allow Via in System Settings ▸ General ▸ Login Items.")
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

/// The Dock's `persistent-apps` list (com.apple.dock), read only (CraCore's DockTiles says why: #1962).
enum Dock {
    static func persistentApps() -> [[String: Any]] {
        CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] ?? []
    }

    static func contains(bundleID id: String, in apps: [[String: Any]]) -> Bool {
        DockTiles.contains(bundleID: id, in: apps)
    }
}
