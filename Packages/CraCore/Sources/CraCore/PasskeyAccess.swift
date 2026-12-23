import Foundation

/// macOS credential providers, including Passwords. Chromium's own local authenticator
/// has a separate Keychain group, independent of this permission.
public enum PasskeyAccess: Equatable, Sendable {
    /// The signed browser lacks Apple's managed passkey capability.
    case needsEntitlement
    /// macOS says no passkey app is set up on this Mac (macOS 26.2 or later can tell).
    case notSetUp
    /// macOS hasn't asked yet; Allow asks.
    case notAsked
    case allowed
    /// The person said no, which only System Settings can change.
    case denied

    /// What macOS's `ASAuthorizationWebBrowserPublicKeyCredentialManager` reports, without importing it.
    public enum Authorization: Sendable {
        case notDetermined, denied, authorized
    }

    /// `deviceConfigured` is nil where macOS can't tell (before macOS 26.2): Cra then goes by the authorization
    /// alone, since a Mac without a passkey app still lets Cra ask.
    public init(hasEntitlement: Bool, deviceConfigured: @autoclosure () -> Bool?,
                authorization: @autoclosure () -> Authorization) {
        if !hasEntitlement {
            self = .needsEntitlement
        } else if deviceConfigured() == false {
            self = .notSetUp
        } else {
            switch authorization() {
            case .notDetermined: self = .notAsked
            case .denied: self = .denied
            case .authorized: self = .allowed
            }
        }
    }

    /// Chromium uses this exact group in webauthn-keychain-access-group.patch.
    /// A signed group alone cannot establish that Touch ID hardware is available.
    public static func hasPasskeyGroup(applicationID: String?, groups: [String]?) -> Bool {
        guard let applicationID, !applicationID.isEmpty else { return false }
        return groups?.contains(applicationID + ".webauthn") == true
    }

    public var viaExplanation: String {
        switch self {
        case .needsEntitlement: return "当前签名缺少 Apple 浏览器通行密钥授权。"
        case .notSetUp: return "请先在系统设置的“自动填充与密码”中启用通行密钥提供方。"
        case .notAsked: return "允许 Via 请求使用系统保存的通行密钥。"
        case .allowed: return "系统已允许 Via 请求通行密钥。"
        case .denied: return "请在系统设置的“隐私与安全性”中允许 Via 访问通行密钥。"
        }
    }

    /// The row's line under "Passkeys".
    public var explanation: String {
        switch self {
        case .needsEntitlement:
            return L10n.tr("This copy can’t use the Mac’s passkeys. Cra from crabrowser.app can.")
        case .notSetUp:
            return L10n.tr("Set up a passkey app in System Settings ▸ AutoFill & Passwords.")
        case .notAsked:
            return L10n.tr("Let websites use the passkeys saved on this Mac.")
        case .allowed:
            return L10n.tr("Websites can use the passkeys saved on this Mac.")
        case .denied:
            return L10n.tr("Allow Cra in Privacy & Security ▸ Passkeys Access for Web Browsers.")
        }
    }

    /// The row's button: asking macOS, or opening System Settings where only it can change the answer.
    public enum Action: Equatable, Sendable {
        case ask, openPrivacySettings, openAutoFillSettings
    }

    public var action: Action? {
        switch self {
        case .notAsked: return .ask
        case .denied: return .openPrivacySettings
        case .notSetUp: return .openAutoFillSettings
        case .needsEntitlement, .allowed: return nil
        }
    }

    public var isReady: Bool { self == .allowed }
}
