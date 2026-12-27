import AppKit
import Security

enum ViaBuild {
    static let local = Bundle.main.bundleIdentifier == "com.leyontech.via"
    static let testing = Bundle.main.bundleIdentifier == "com.leyontech.via.test"
    static let enabled = local || testing
    static let distribution = local && Bundle.main.object(forInfoDictionaryKey: "ViaDistribution") as? Bool == true
    static var releaseSummary: String {
        guard distribution else {
            return L10n.via("Development build · Automatic updates disabled", "开发签名 · 自动更新未启用")
        }
        return L10n.via("Developer ID release · Get new versions from your distributor. Source installations can opt into the local update service.",
                        "Developer ID 发行版 · 从安装包安装的用户请向分发者获取新版。源码安装可另行配置本机更新服务。")
    }
    static let verifyingStorage = CommandLine.arguments.dropFirst().elementsEqual([ViaLaunch.verifyStorage])
    // Only the isolated, signed command harness can request a background run
    // without visible windows. Screenshot and interactive tests stay unchanged.
    static let quietTest: Bool = {
        let env = ProcessInfo.processInfo.environment
        return testing && env["CRA_VIA_TEST_QUIET"] == "1" && env["CRA_TEST_BACKGROUND"] == "1"
            && env["CRA_COMMAND_FILE"] != nil
    }()
    @MainActor static func outsideDisplays(_ window: NSWindow) -> Bool {
        !NSScreen.screens.contains { $0.frame.intersects(window.frame) }
    }

    static let preview = Bundle.main.bundleIdentifier == "com.leyontech.mia.dev"
    static let name = preview ? "Mia" : "Via"

    // Do this before resolving a profile, starting a test harness or opening any browser databases.
    static func validateLaunch(filter: Bool) -> URL? {
        let env = ProcessInfo.processInfo.environment
        guard let user = getpwuid(getuid()) else { refuse(L10n.via("Could not find the signed-in Mac user.", "找不到本机登录用户。")) }
        let home = URL(fileURLWithPath: String(cString: user.pointee.pw_dir), isDirectory: true)
        let personal = home.appendingPathComponent("Library/Application Support/Via", isDirectory: true)
        if !enabled {
            guard !verifyingStorage else { refuse(L10n.via("This build cannot verify Via data.", "此构建不能验证 Via 资料。")) }
            // A dev shell or a web-app launcher can point the old build at a custom folder.
            let launched = WebAppLaunch.dataFolder(arguments: CommandLine.arguments, environment: env,
                                                  defaultFolder: AppPaths.defaultSupportDir.path)
            let custom = launched ?? env["CRA_DATA_DIR"].flatMap { $0.isEmpty ? nil : $0 }
            let url = custom.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? AppPaths.defaultSupportDir
            guard !ViaLaunch.overlaps(url, personal: personal),
                  !FileManager.default.fileExists(atPath: url.appendingPathComponent("via-storage-v1").path) else {
                refuse(L10n.via("Other builds cannot use Via’s data folder.", "其他构建不能使用 Via 的资料目录。"))
            }
            if let launched { setenv("CRA_DATA_DIR", launched, 1) }
            return nil
        }

        umask(0o077)
        guard getuid() == geteuid(), env["CFFIXED_USER_HOME"] == nil,
              env["HOME"].map({ $0 == home.path }) ?? true,
              FileManager.default.homeDirectoryForCurrentUser.path == home.path else {
            refuse(L10n.via("The home folder does not match the signed-in user.", "主目录与登录用户不匹配。"))
        }
        let args = Array(CommandLine.arguments.dropFirst())
        let folder: URL
        if testing {
            guard let path = env["CRA_DATA_DIR"] else { refuse(L10n.via("The test build requires a separate temporary folder.", "测试版需要独立临时目录。")) }
            var bytes = [CChar](repeating: 0, count: Int(PATH_MAX))
            let count = confstr(_CS_DARWIN_USER_TEMP_DIR, &bytes, bytes.count)
            guard count > 1, count <= bytes.count,
                  let candidate = ViaLaunch.testDirectory(path, build: Bundle.main.bundleURL.deletingLastPathComponent(),
                                                          temporary: URL(fileURLWithPath: String(cString: bytes), isDirectory: true)),
                  !ViaLaunch.overlaps(candidate, personal: personal) else {
                refuse(L10n.via("The test build cannot use this folder.", "测试版不能使用此目录。"))
            }
            folder = candidate
        } else {
            guard AppPaths.defaultSupportDir.path == personal.path,
                  !env.keys.contains(where: { $0.hasPrefix("CRA_") && !(filter && $0 == "CRA_NETWORK_FILTER_DIR") }) else {
                refuse(L10n.via("Open Via.app directly. Personal profiles do not accept test environments or command-line arguments.", "请直接打开 Via.app。个人资料模式不接受测试环境或命令行参数。"))
            }
            folder = personal
        }
        if filter {
            let directory = folder.appendingPathComponent("NetworkFilters").path
            guard env["CRA_NETWORK_FILTER_DIR"] == directory,
                  args.count == 1 else { refuse(L10n.via("The network filter helper arguments do not match.", "网络过滤助手参数不匹配。")) }
            let fd = open(directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            guard fd >= 0 else { refuse(L10n.via("Could not access the network filter folder.", "无法访问专用网络过滤目录。")) }
            close(fd)
        } else if !ViaLaunch.permits(args, testing: testing, distribution: distribution)
                    || env["CHROME_USER_DATA_DIR"] != nil {
            refuse(L10n.via("Open Via.app directly. These launch arguments are unsupported.", "请直接打开 Via.app，当前启动参数不受支持。"))
        }
        let id = testing ? "com.leyontech.via.test" : "com.leyontech.via"
        var app:SecCode?, requirement:SecRequirement?
        var policy = "anchor apple generic and identifier \"\(id)\""
        if verifyingStorage && local {
            policy += " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
                    + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        }
        guard SecCodeCopySelf([], &app) == errSecSuccess, let app,
              SecRequirementCreateWithString(policy as CFString, [], &requirement) == errSecSuccess,
              SecCodeCheckValidity(app, [], requirement) == errSecSuccess else {
            refuse(L10n.via("Launch stopped because signature verification failed.", "签名验证失败，已停止启动。"))
        }
        return folder
    }

    static func refuse(_ message:String) -> Never {
        FileHandle.standardError.write(Data(("Via: " + message + "\n").utf8))
        exit(78)
    }

    @MainActor static func storageFailure() -> Never {
        let reason = L10n.via("Via could not verify Chromium, the local Keychain or the profile lock. Your data remains closed. Check the Keychain and app signature.",
                              "无法验证独立的 Chromium 引擎、本机钥匙串或资料锁。已停止打开资料，请先检查钥匙串和应用签名。")
        if local {
            let alert = NSAlert()
            alert.messageText = L10n.via("Via protected your local data", "Via 已保护本地资料")
            alert.informativeText = reason
            alert.runModal()
        }
        refuse(reason)
    }
}
