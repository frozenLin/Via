import AppKit
import Observation
import SwiftUI

/// A website shortcut never gets a prompt in the URL, nor access to Via's API key.
@MainActor @Observable
final class ViaAI {
    enum Mode: String, CaseIterable {
        case off, device, api, chatGPT, gemini
        var label: String {
            switch self {
            case .off: return L10n.language.hasPrefix("zh") ? "关闭" : "Off"
            case .device: return L10n.language.hasPrefix("zh") ? "本机" : "On device"
            case .api: return "API"
            case .chatGPT: return "ChatGPT"
            case .gemini: return "Gemini"
            }
        }
        var website: String? {
            switch self {
            case .chatGPT: return "https://chatgpt.com/"
            case .gemini: return "https://gemini.google.com/app"
            default: return nil
            }
        }
    }

    static let shared = ViaAI()
    private(set) var mode: Mode
    private(set) var offerRemoteTidy = false
    private(set) var revision = 0
    private let provider = ViaAIProvider.shared
    private static let tidyKey = "ViaOfferRemoteTidy"
    private init() {
        let saved = Mode(rawValue: UserDefaults.standard.string(forKey: ViaModelConsent.preferenceName) ?? "") ?? .off
        mode = ViaBuild.local ? (saved == .api && !provider.isEnabled ? .off : saved) : .off
        offerRemoteTidy = ViaBuild.local && mode == .api && UserDefaults.standard.bool(forKey: Self.tidyKey)
    }

    func select(_ next: Mode, remoteTidy: Bool = false) {
        if next != .api { provider.suspend() }
        for window in (NSApp.delegate as? AppDelegate)?.mainWindows ?? [] {
            if window.commandBar.isOpen { window.commandBar.close() }
            window.commandBar.reply.clear()
        }
        revision &+= 1
        mode = next
        offerRemoteTidy = next == .api && remoteTidy
        if ViaBuild.local {
            UserDefaults.standard.set(next.rawValue, forKey: ViaModelConsent.preferenceName)
            UserDefaults.standard.set(offerRemoteTidy, forKey: Self.tidyKey)
        } else if ViaBuild.testing {
            UserDefaults.standard.register(defaults: [ViaModelConsent.preferenceName: next.rawValue])
        }
        TidyTabsService.shared.cancelAll()
        TidyTabsService.shared.refresh()
        (NSApp.delegate as? AppDelegate)?.refreshViaAIMenu()
    }

    func openWebsite(_ url: String, query: String, from bar: CommandBarController) {
        guard let main = (NSApp.delegate as? AppDelegate)?.main, main.commandBar === bar,
              !main.isIncognito, !main.isStandalone, let window = main.window else { return }
        let sid = main.focusedSpaceID, profile = main.focusedSpace.profileID, choice = revision
        bar.close()
        let prompt = NSAlert()
        prompt.messageText = L10n.via("Open \(mode.label) in this profile?", "在当前 Profile 中打开 \(mode.label)？")
        prompt.informativeText = L10n.via("You can copy your question to the system clipboard, then paste, review and send it on the website. Other apps may read the clipboard.",
                                         "可将问题复制到系统剪贴板，随后在网页里粘贴、确认并发送。其他应用可能读取剪贴板。")
        prompt.addButton(withTitle: L10n.via("Open Website Only", "仅打开网页"))
        prompt.addButton(withTitle: L10n.via("Copy Question and Open", "复制问题并打开"))
        prompt.addButton(withTitle: L10n.tr("Cancel")).keyEquivalent = "\u{1b}"
        prompt.beginSheetModal(for: window) { [weak self, weak main] result in
            guard let main, self?.revision == choice, main.focusedSpaceID == sid,
                  main.focusedSpace.profileID == profile, main.window?.isVisible == true,
                  result == .alertFirstButtonReturn || result == .alertSecondButtonReturn else { return }
            if result == .alertSecondButtonReturn {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(query, forType: .string)
            }
            main.openTab(url)
        }
    }
}

struct ViaAISettings: View {
    @Environment(SidebarStore.self) private var store
    private let ai = ViaAI.shared
    private let provider = ViaAIProvider.shared
    @State private var choice = ViaAI.shared.mode
    @State private var address = ViaAIProvider.shared.baseURL
    @State private var model = ViaAIProvider.shared.model
    @State private var token = ""
    @State private var allowTidy = ViaAI.shared.offerRemoteTidy
    @State private var saving = false
    @State private var status = ""
    private var zh: Bool { L10n.language.hasPrefix("zh") }

    var body: some View {
        @Bindable var store = store
        SettingsScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    Image(systemName: "sparkles").foregroundStyle(.secondary)
                    Text(L10n.tr("AI and chat")).font(.headline)
                    Spacer()
                    Text((zh ? "当前 · " : "Active · ") + ai.mode.label).foregroundStyle(.secondary)
                }
                Picker("", selection: $choice) {
                    ForEach(ViaAI.Mode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented)
                .onChange(of: choice) { _, _ in status = ""; token = ""; allowTidy = false }
                switch choice {
                case .api:
                    Text(zh ? "使用兼容 Chat Completions 的服务。发送问题时，服务商会收到问题及本次会话最近最多三轮问答。Token 仅存于本机钥匙串。" :
                         "Use a Chat Completions compatible service. Each message includes up to three recent turns. The token stays in your Mac’s Keychain.")
                    TextField("Base URL", text: $address)
                        .onChange(of: address) { _, _ in token = ""; allowTidy = false }
                    SecureField(provider.hasSavedConfiguration && address == provider.baseURL ? (zh ? "Token（留空沿用已存配置）" : "Token (blank to reuse saved settings)") : "Token", text: $token)
                    TextField(zh ? "模型名称（可选，默认自动选择）" : "Model (optional, automatic by default)", text: $model)
                    Toggle(zh ? "允许选择 API 整理，每次发送标题前都询问" : "Offer API grouping and ask before sending titles each time", isOn: $allowTidy)
                case .off:
                    Text(zh ? "不加载模型，不显示 Chat。标签查找、按规则整理、文件预览和空间切换照常使用。" :
                         "No models or Chat suggestions. Find tabs, group by rules, preview files and switch spaces as usual.")
                case .device:
                    Text(zh ? "使用这台 Mac 已有的 Apple 智能或兼容的 Ollama 模型。Via 不会下载模型。" :
                         "Use available Apple Intelligence or compatible local Ollama models. Via downloads no models.")
                case .chatGPT, .gemini:
                    Text(zh ? "在 ⌘T 选择聊天后，使用当前 Profile 的网页登录。打开前可以选择复制问题，粘贴后由你发送。" :
                         "Use the current profile’s website session from ⌘T. You may copy your question before opening the site, then paste and send it yourself.")
                }
                HStack {
                    if provider.hasSavedConfiguration {
                        Button(zh ? "删除 API 配置" : "Remove API credentials", role: .destructive) { save(remove: true) }
                    }
                    Spacer()
                    if saving { ProgressView().controlSize(.small) }
                    Button(zh ? "应用" : "Apply") { save() }.buttonStyle(.borderedProminent)
                }
                Text(status).font(.callout).foregroundStyle(.secondary)
                Divider()
                Toggle(zh ? "允许整理标签" : "Enable Tidy Tabs", isOn: $store.settings.tidyTabs)
                Text(zh ? "按规则整理在本机完成，关闭 AI 时也能使用。" :
                     "Rule-based grouping runs on your Mac, even with AI off.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .disabled(saving).textFieldStyle(.roundedBorder)
            .padding(SettingsMetrics.paneInset)
        }
    }

    private func save(remove: Bool = false) {
        saving = true
        Task { @MainActor in
            defer { saving = false; token = "" }
            do {
                if remove {
                    try await provider.disable()
                    choice = .off
                    address = ""
                    model = ""
                } else if choice == .api {
                    if token.isEmpty, provider.hasSavedConfiguration, address == provider.baseURL, model == provider.model {
                        try await provider.resume()
                    } else {
                        try await provider.configure(baseURL: address, token: token, model: model)
                    }
                }
                ai.select(choice, remoteTidy: allowTidy)
                status = zh ? "已保存" : "Saved"
            } catch {
                if ai.mode == .api && !provider.isEnabled { ai.select(.off) }
                status = zh ? "无法保存，请检查地址、Token 和钥匙串权限。" : "Could not save. Check your URL, token and Keychain access."
            }
        }
    }
}
