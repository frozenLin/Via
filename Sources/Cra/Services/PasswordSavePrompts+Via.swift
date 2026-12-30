import AppKit
import CraEngine

extension PasswordSavePrompts {
    /// Chromium supplies the pending form's origin host. The visible URL after login can be a redirect.
    /// Chromium treats a nil withdrawal as permission to show a second, native bubble. Decline explicitly instead.
    func offerVia(_ request: [String: Any], over window: NSWindow,
                  answer: @escaping (PasswordSavePrompt.Answer) -> Void) -> () -> Void {
        guard let page = request[CraBrowser.passwordSourceKey] as? CraBrowser,
              let prompt = PasswordSavePrompt(bridge: request), !prompt.host.isEmpty,
              let (scope, spaceProfile) = Self.scope(window, page) else {
            answer(.dismissed)
            return {}
        }
        let message = scope.label + "\n" + PasswordSavePrompt.message
        let fixture = ViaBuild.testing && prompt.host == "127.0.0.1"
        guard let dialog = offer(prompt, over: window, message: message, answer: { [weak page, weak window] choice in
            let current = Self.scope(window, page)
            let result = scope.answer(choice, current: current?.spaceProfile == spaceProfile ? current?.target : nil)
            if fixture { CraLog.note("password save 127.0.0.1 answered \(result)") }
            answer(result)
        }) else {
            answer(.dismissed)
            return {}
        }
        if fixture { CraLog.note("password save asked 127.0.0.1: \(readout())") }
        return { [weak dialog] in dialog?.close() }
    }

    private static func scope(_ window: NSWindow?, _ page: CraBrowser?) -> (target: ViaPasswordScope, spaceProfile: UUID?)? {
        guard let window, window.isVisible, let page, !page.isClosed else { return nil }
        let store: SidebarStore
        let space: UUID
        let tab, profile, spaceProfile, containerID: UUID?
        if let main = window.windowController as? MainWindowController {
            store = main.store
            space = main.focusedSpaceID
            guard !main.isTornDown, !main.isIncognito, main.window === window,
                  store.activeWindowID == main.windowID, main.currentBrowser === page,
                  let id = main.browsers.tabID(of: page), main.selectedTabID == id,
                  store.isInSpace(id, space), let item = store.item(id)?.tab,
                  let owner = store.space(space), store.profile(owner.profileID)?.id == owner.profileID else { return nil }
            tab = id
            // An existing tab may still use the prior profile. Recheck both identities on answer.
            spaceProfile = owner.profileID
            if let list = store.profileList(ofItem: id), list.profileID != spaceProfile { return nil }
            profile = store.profileID(item: id)
            containerID = item.containerID
        } else if let little = window.windowController as? LittleWindowController {
            guard !little.isIncognito, !little.isParked, !little.isCard,
                  little.window === window, little.browser === page else { return nil }
            // Little windows retain their original identity even if the destination space changes.
            store = little.app.store
            space = little.state.targetSpaceID
            tab = nil
            profile = little.state.profileID
            spaceProfile = profile
            containerID = little.state.containerID
        } else { return nil }
        let container = store.container(containerID)
        guard container?.id == containerID, store.profile(profile)?.id == profile else { return nil }
        let path = container.map(store.containerPath) ?? store.profilePath(profile: profile)
        guard let target = ViaPasswordScope(space: space, tab: tab, profile: profile, defaultName: store.profileName(nil),
                                           profiles: store.profiles, containerID: containerID, containers: store.tabContainers,
                                           incognito: page.isIncognito, expectedPath: path, actualPath: page.profilePath) else { return nil }
        return (target, spaceProfile)
    }
}
