import AppKit
import Security

enum ViaBuild {
    static let local = Bundle.main.bundleIdentifier == "com.leyontech.via"
    static let testing = Bundle.main.bundleIdentifier == "com.leyontech.via.test"
    static let enabled = local || testing
    static let preview = Bundle.main.bundleIdentifier == "com.leyontech.mia.dev"
    static let name = enabled ? "Via" : preview ? "Mia" : "Cra"

    // Do this before resolving a profile, starting a test harness or opening any browser databases.
    static func validateLaunch() {
        guard enabled else { return }
        umask(0o077)
        let env = ProcessInfo.processInfo.environment
        let args = CommandLine.arguments.dropFirst()
        if testing {
            guard let path = env["CRA_DATA_DIR"] else { refuse("测试版需要独立临时目录。") }
            let dir = URL(fileURLWithPath:path).standardizedFileURL.resolvingSymlinksInPath().path + "/"
            let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/"
            guard dir.hasPrefix(temp) || dir.contains("/p2/work/") || dir.contains("/build/scenarios/") else {
                refuse("测试版不能使用此目录。")
            }
        } else {
            guard !env.keys.contains(where: { $0.hasPrefix("CRA_") }), args.allSatisfy({ $0.hasPrefix("-psn_") }) else {
                refuse("请直接打开 Via.app。个人资料模式不接受测试环境或命令行参数。")
            }
            let home = FileManager.default.homeDirectoryForCurrentUser
            guard let user = getpwuid(getuid()), home.path == String(cString:user.pointee.pw_dir) else {
                refuse("主目录与登录用户不匹配。")
            }
            let folder = AppPaths.defaultSupportDir
            for url in [folder, folder.appendingPathComponent("Chromium")] {
                guard url.resolvingSymlinksInPath().path == url.path else { refuse("资料目录不能是符号链接。") }
            }
            do {
                try FileManager.default.createDirectory(at:folder, withIntermediateDirectories:true)
                try FileManager.default.setAttributes([.posixPermissions:0o700], ofItemAtPath:folder.path)
            } catch { refuse("无法创建专用资料目录。") }
        }
        let id = testing ? "com.leyontech.via.test" : "com.leyontech.via"
        var app:SecCode?, requirement:SecRequirement?
        let policy = "anchor apple generic and identifier \"\(id)\""
        guard SecCodeCopySelf([], &app) == errSecSuccess, let app,
              SecRequirementCreateWithString(policy as CFString, [], &requirement) == errSecSuccess,
              SecCodeCheckValidity(app, [], requirement) == errSecSuccess else {
            refuse("签名验证失败，已停止启动。")
        }
    }

    static func refuse(_ message:String) -> Never {
        FileHandle.standardError.write(Data(("Via: " + message + "\n").utf8))
        exit(78)
    }

    @MainActor static func storageFailure() -> Never {
        let reason = "无法验证独立的 Chromium 引擎、本机钥匙串或资料锁。已停止打开资料，请先检查钥匙串和应用签名。"
        if local {
            let alert = NSAlert()
            alert.messageText = "Via 已保护本地资料"
            alert.informativeText = reason
            alert.runModal()
        }
        refuse(reason)
    }
}
