import Foundation
import LocalAuthentication

/// Optional privacy screen on app launch. macOS owns both the challenge and the reply.
/// This preference is not an encryption key or a defence against control of the login account.
enum ViaLaunchAuthentication {
    private static let key = "ViaAuthenticateAtLaunch"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: key) }

    static func verifyIfEnabled() {
        guard enabled else { return }
        // Called once before AppKit starts its event loop. LA delivers its reply on a private queue.
        let verified = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        let context = authenticate(reason: L10n.via("Verify your identity to open your local Via data", "验证身份以打开 Via 的本机资料")) { ok in
            if ok { verified.signal() }
            finished.signal()
        }
        defer { context.invalidate() }
        guard finished.wait(timeout: .now() + 120) == .success,
              verified.wait(timeout: .now()) == .success else {
            ViaBuild.refuse(L10n.via("macOS authentication was not completed. Your Via data is still closed.", "未完成 macOS 身份验证，Via 未打开资料。"))
        }
    }

    @MainActor private static var pending: LAContext?

    @MainActor static func change(to requested: Bool, completion: @escaping @MainActor (Bool) -> Void) {
        guard pending == nil else { return }
        let reason = requested ? L10n.via("Enable authentication when Via opens", "为 Via 启用启动身份验证") : L10n.via("Turn off authentication when Via opens", "关闭 Via 的启动身份验证")
        pending = authenticate(reason: reason) { ok in
            Task { @MainActor in
                pending?.invalidate()
                pending = nil
                if ok { UserDefaults.standard.set(requested, forKey: key) }
                completion(ok && enabled == requested)
            }
        }
    }

    private static func authenticate(reason: String, completion: @escaping @Sendable (Bool) -> Void) -> LAContext {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            completion(false)
            return context
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in completion(ok) }
        return context
    }
}
