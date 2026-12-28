import AppKit
import CraEngine
import PDFKit
import WebKit

/// The browser gets an opaque tab address. A page cannot turn a string containing a path into a file grant.
@MainActor
enum MiaFileReference {
    static let prefix = "mia-preview://"
    private static var ephemeral: [UUID: URL] = [:]
    private static var directory: URL { AppPaths.supportDir.appendingPathComponent("LocalPreviews", isDirectory: true) }
    private struct Record: Codable {
        let url: URL
        let owner: String?
    }

    static func grant(_ file: URL, profile: String?, incognito: Bool) throws -> String {
        let id = UUID()
        if incognito {
            ephemeral[id] = file
        } else {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let data = try JSONEncoder().encode(Record(url: file, owner: profile))
            try data.write(to: directory.appendingPathComponent(id.uuidString), options: .atomic)
        }
        return prefix + id.uuidString.lowercased()
    }

    static func resolve(_ address: String, profile: String?, incognito: Bool) -> URL? {
        guard let id = UUID(uuidString: String(address.dropFirst(prefix.count))) else { return nil }
        if incognito { return ephemeral[id] }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(id.uuidString)),
              let record = try? JSONDecoder().decode(Record.self, from: data), record.owner == profile,
              record.url.isFileURL else { return nil }
        return record.url
    }

    static func endPrivateSession() { ephemeral.removeAll() }
}

extension MainWindowController {
    func chooseLocalFiles() {
        guard let window, window.attachedSheet == nil else { return }
        if commandBar.isOpen { commandBar.close() }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.resolvesAliases = true
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK { self?.openLocalFiles(panel.urls) }
        }
    }

    func openLocalFiles(_ files: [URL]) {
        if commandBar.isOpen { commandBar.close() }
        let spaceID = focusedSpaceID
        for file in files where file.isFileURL {
            guard let space = store.space(spaceID), store.isIncognito(space: spaceID) == isIncognito else { return }
            do {
                let profile = store.profilePathForNewTab(in: space, fresh: true)
                let url = try MiaFileReference.grant(file, profile: profile, incognito: isIncognito)
                store.createTab(url: url, title: file.lastPathComponent, in: spaceID, window: windowID, fresh: true)
            } catch { window?.presentError(error) }
        }
    }
}

/// A native document is a real tab, including inside split views. No web page gets its contents or file URL.
final class MiaFileBrowser: CraBrowser, NativePage, LocalHTMLPage {
    private let address: String
    private let page: MiaFileView
    private var closed = false
    private let title: String
    nonisolated func owns(_ url: String) -> Bool { address == url }

    @MainActor static func register() {
        let factory = PageEngines.nativePage
        let matches = PageEngines.isNativePage
        PageEngines.isNativePage = { $0.hasPrefix(MiaFileReference.prefix) || matches?($0) == true }
        PageEngines.nativePage = { frame, url, delegate, incognito, profile in
            guard url.hasPrefix(MiaFileReference.prefix) else { return factory?(frame, url, delegate, incognito, profile) }
            return MiaFileBrowser(frame: frame, url: url, delegate: delegate, incognito: incognito, profilePath: profile)
        }
    }

    override init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?, incognito: Bool, profilePath: String?) {
        let value = url ?? ""
        address = value
        let file = MainActor.assumeIsolated { MiaFileReference.resolve(value, profile: profilePath, incognito: incognito) }
        title = file?.lastPathComponent ?? L10n.via("File unavailable", "文件不可用")
        page = MainActor.assumeIsolated { MiaFileView(frame: frame, file: file) }
        super.init()
        self.delegate = delegate
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closed else { return }
            self.page.historyChanged = { [weak self] in
                guard let self, !self.closed else { return }
                self.delegate?.browser(self, didChangeLoading: false, canGoBack: self.canGoBack, canGoForward: self.canGoForward)
            }
            self.delegate?.browser(self, didChangeURL: self.address)
            self.delegate?.browser(self, didChangeTitle: self.title)
            self.delegate?.browser?(self, didChangeCommittedLoad: true)
            self.delegate?.browser(self, didChangeLoading: false, canGoBack: false, canGoForward: false)
            self.delegate?.browser(self, didFinishLoadingURL: self.address, title: self.title, statusCode: file == nil ? 404 : 200)
            self.page.load()
        }
    }

    override convenience init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?) {
        self.init(frame: frame, url: url, delegate: delegate, incognito: false, profilePath: nil)
    }
    override convenience init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?, incognito: Bool) {
        self.init(frame: frame, url: url, delegate: delegate, incognito: incognito, profilePath: nil)
    }
    override var containerView: NSView { page }
    override var currentURL: String { address }
    override var currentTitle: String { title }
    override var hostWindow: NSWindow? { nil }
    override var isLoading: Bool { false }
    override var hasCommittedLoad: Bool { true }
    override var canGoBack: Bool { MainActor.assumeIsolated { page.html?.canGoBack == true } }
    override var canGoForward: Bool { MainActor.assumeIsolated { page.html?.canGoForward == true } }
    @MainActor var hasLiveHTML: Bool { page.html != nil }
    @MainActor func suspendHTML(ifHidden: @escaping () -> Bool) { page.suspendHTML(ifHidden: ifHidden) }
    @MainActor func resumeHTML() { page.resumeHTML() }
    override var isCreated: Bool { !closed }
    override var isClosed: Bool { closed }
    override var hasDevTools: Bool { false }
    override func loadURL(_ url: String) {
        if url != address { _ = delegate?.browser?(self, handsOffNavigationToURL: url, method: "GET") }
    }
    override func reload() { MainActor.assumeIsolated { page.load() } }
    override func reloadIgnoringCache() { reload() }
    override func stopLoading() {}
    override func goBack() { MainActor.assumeIsolated { _ = page.html?.goBack() } }
    override func goForward() { MainActor.assumeIsolated { _ = page.html?.goForward() } }
    override func setFocused(_ focused: Bool) { MainActor.assumeIsolated { if focused { page.focus() } } }
    override func zoomLevel() -> Double { MainActor.assumeIsolated { page.zoom } }
    override func setZoomLevel(_ level: Double) { MainActor.assumeIsolated { page.zoom = level } }
    override func executeJavaScript(_ script: String) {}
    override func evaluate(inIsolatedWorld world: String, params: String, completion: @escaping (String?, String?) -> Void) {
        DispatchQueue.main.async { completion(nil, "Local preview") }
    }
    override func sendDevToolsMethod(_ method: String, params: String, completion: @escaping (String?, String?) -> Void) {
        DispatchQueue.main.async { completion(nil, "Local preview") }
    }
    override func sslStatus() -> CraSSLStatus? { nil }
    override func print() { MainActor.assumeIsolated { page.printContent() } }
    @MainActor private var search: UUID?
    @MainActor private var match = 0

    override func findText(_ text: String, forward: Bool, matchCase: Bool, findNext: Bool,
                           generation: UUID, quote: Bool) {
        MainActor.assumeIsolated {
            guard !text.isEmpty else { stopFinding(true); return }
            if search != generation || !findNext { match = 0 }
            search = generation
            let report: @MainActor (Int) -> Void = { [weak self] count in
                guard let self, search == generation else { return }
                if count == 0 { match = 0 }
                else if forward { match = match % count + 1 }
                else { match = match <= 1 ? count : match - 1 }
                delegate?.browser?(self, didFindMatches: count, activeMatch: match, generation: generation,
                                   quote: quote, identifier: -1, finalUpdate: true)
            }
            if let pdf = page.content as? PDFView, let doc = pdf.document {
                let hits = doc.findString(text, withOptions: matchCase ? [] : [.caseInsensitive])
                report(hits.count)
                if match > 0 {
                    pdf.setCurrentSelection(hits[match - 1], animate: true)
                    pdf.scrollSelectionToVisible(nil)
                } else { pdf.clearSelection() }
            } else if let web = page.content as? WKWebView {
                let config = WKFindConfiguration()
                config.wraps = true
                config.backwards = !forward
                config.caseSensitive = matchCase
                web.find(text, configuration: config) { [weak web] result in
                    guard result.matchFound else { report(0); return }
                    let count = """
                    const t = document.body.innerText;
                    let n=0, i=0, s=cs?t:t.toLowerCase(), a=cs?q:q.toLowerCase();
                    while (a && (i=s.indexOf(a,i)) >= 0) { n++; i+=a.length }
                    return n;
                    """
                    web?.callAsyncJavaScript(count, arguments: ["q": text, "cs": matchCase], in: nil, in: .defaultClient) { r in
                        report(max((try? r.get()) as? Int ?? 1, 1))
                    }
                }
            } else { report(0) }
        }
    }
    override func stopFinding(_ clearSelection: Bool) {
        MainActor.assumeIsolated {
            search = nil
            guard clearSelection else { return }
            (page.content as? PDFView)?.clearSelection()
            (page.content as? WKWebView)?.evaluateJavaScript("getSelection().removeAllRanges()", in: nil, in: .defaultClient, completionHandler: nil)
        }
    }
    override func notifyMoveOrResizeStarted() {}
    override func close() {
        guard !closed else { return }
        closed = true
        MainActor.assumeIsolated { page.stop() }
        DispatchQueue.main.async { [self] in delegate?.browserDidClose(self) }
    }
}
