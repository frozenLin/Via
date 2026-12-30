import AppKit
import CraEngine

/// Native tabs skip Chromium's initializer, so they must report their own
/// identity when BrowserManager rechecks a restored or transferred page.
class NativePageBrowser: CraBrowser, NativePage {
    let address: String
    private let profile: String?
    private let incognitoPage: Bool

    override init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?, incognito: Bool, profilePath: String?) {
        address = url ?? ""
        profile = incognito ? nil : profilePath
        incognitoPage = incognito
        super.init()
        self.delegate = delegate
    }

    override convenience init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?) {
        self.init(frame: frame, url: url, delegate: delegate, incognito: false, profilePath: nil)
    }

    override convenience init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?, incognito: Bool) {
        self.init(frame: frame, url: url, delegate: delegate, incognito: incognito, profilePath: nil)
    }

    nonisolated func owns(_ url: String) -> Bool { address == url }
    final override var currentURL: String { address }
    final override var profilePath: String? { profile }
    final override var isIncognito: Bool { incognitoPage }
    final override var hostWindow: NSWindow? { nil }
    final override var isLoading: Bool { false }
    final override var hasCommittedLoad: Bool { true }
}
