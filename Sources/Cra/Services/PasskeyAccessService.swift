import AppKit
import AuthenticationServices
import Observation
import Security

/// Only the Allow action requests permission. Reading status never enumerates credentials.
@Observable @MainActor
final class PasskeyAccessService {
    static let shared = PasskeyAccessService()

    private(set) var access: PasskeyAccess = .needsEntitlement
    private(set) var isAsking = false
    let hasLocalGroup = PasskeyAccess.hasPasskeyGroup(
        applicationID: PasskeyAccessService.entitlement("com.apple.application-identifier") as? String,
        groups: PasskeyAccessService.entitlement("keychain-access-groups") as? [String])

    var localGroupDetail: String {
        hasLocalGroup ? "签名包含本地密钥组。使用 Touch ID 还需设备支持和本人验证。" : "当前签名未包含 Via 的本地通行密钥组。"
    }

    var viaStatus: String {
        refresh()
        return "系统通行密钥 · " + access.viaExplanation + "\nTouch ID · " + localGroupDetail
    }

    private init() { refresh() }

    func refresh() {
        access = PasskeyAccess(hasEntitlement: Self.hasEntitlement, deviceConfigured: Self.deviceConfigured,
                               authorization: Self.authorization)
    }

    /// macOS's prompt, once; its answer then lives under Privacy & Security ▸ Passkeys Access for Web Browsers.
    func ask() {
        refresh()
        guard access.action == .ask, !isAsking else { return }
        isAsking = true
        ASAuthorizationWebBrowserPublicKeyCredentialManager().requestAuthorizationForPublicKeyCredentials { _ in
            Task { @MainActor in
                PasskeyAccessService.shared.isAsking = false
                PasskeyAccessService.shared.refresh()
            }
        }
    }

    func perform(_ action: PasskeyAccess.Action) {
        switch action {
        case .ask: ask()
        case .openPrivacySettings: NSWorkspace.shared.open(Self.privacySettings)
        case .openAutoFillSettings: NSWorkspace.shared.open(Self.autoFillSettings)
        }
    }

    static let privacySettings =
        URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_PasskeyAccess")!
    static let autoFillSettings = URL(string: "x-apple.systempreferences:com.apple.Passwords-Settings.extension")!

    private nonisolated static func entitlement(_ name: String) -> CFTypeRef? {
        guard let task = SecTaskCreateFromSelf(nil) else { return nil }
        return SecTaskCopyValueForEntitlement(task, name as CFString, nil)
    }

    nonisolated static var hasEntitlement: Bool {
        (entitlement("com.apple.developer.web-browser.public-key-credential") as? Bool) == true
    }

    nonisolated static var deviceConfigured: Bool? {
        if #available(macOS 26.2, *) {
            return ASAuthorizationWebBrowserPublicKeyCredentialManager.isDeviceConfiguredForPasskeys
        }
        return nil
    }

    nonisolated static var authorization: PasskeyAccess.Authorization {
        switch ASAuthorizationWebBrowserPublicKeyCredentialManager().authorizationStateForPlatformCredentials {
        case .authorized: return .authorized
        case .denied: return .denied
        default: return .notDetermined
        }
    }
}
