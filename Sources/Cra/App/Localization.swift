import Foundation

/// Install the interface catalog before creating menus, windows or authentication prompts.
enum CraLocalization {
    static func installAtLaunch() {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("l10n", isDirectory: true) else { return }
        // Standard defaults are scoped by bundle ID. A test build never changes the installed app's language.
        let defaults = UserDefaults.standard
        if ViaBuild.quietTest {
            var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
            let selection = ViaInterfaceLanguage(saved: ProcessInfo.processInfo.environment["CRA_VIA_TEST_LANGUAGE"])
            arguments[ViaInterfaceLanguage.defaultsKey] = selection.rawValue
            defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }
        let language = ViaInterfaceLanguage(saved: defaults.string(forKey: ViaInterfaceLanguage.defaultsKey))
        let preferred = ViaBuild.enabled ? [language.rawValue] : Locale.preferredLanguages
        let preview = ViaBuild.enabled ? nil : defaults.string(forKey: L10nLaunch.previewDefaultsKey)
        L10n.install(L10nLaunch.catalog(folder: folder, platform: "mac", preferred: preferred,
                                        environment: ProcessInfo.processInfo.environment,
                                        previewDefault: preview))
    }
}
