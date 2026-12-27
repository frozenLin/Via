import AppKit
import SwiftUI

extension MainWindowController {
    var viaWelcomePanel: DialogPanel? {
        guard let panel = window?.attachedSheet as? DialogPanel,
              panel.identifier?.rawValue == "ViaWelcome" else { return nil }
        return panel
    }

    /// A short, optional introduction over the existing window. Import remains a separate flow.
    @discardableResult
    func showViaWelcome(configureAI: @escaping () -> Void) -> Bool {
        guard ViaBuild.enabled, !isIncognito, !isStandalone, !isImportVisible,
              let window, window.isVisible, window.attachedSheet == nil else { return false }
        if commandBar.isOpen { commandBar.close() }
        var next: ViaWelcome.Action = .start
        let welcome = ViaWelcome { [weak self] action in
            guard let panel = self?.viaWelcomePanel, !panel.isDismissing else { return }
            next = action
            panel.close()
        }
        let panel = DialogPanel(over: window, content: welcome)
        panel.identifier = NSUserInterfaceItemIdentifier("ViaWelcome")
        panel.title = welcome.title
        panel.handleKey = { [weak panel] event in
            guard event.keyCode == 53 else { return false }
            panel?.close()
            return true
        }
        panel.onDismiss = { [weak self] in
            guard let self, self.window?.isVisible == true else { return }
            switch next {
            case .start: break
            case .importData: self.showImport()
            case .configureAI: configureAI()
            }
        }
        panel.show()
        return true
    }
}

private struct ViaWelcome: View {
    enum Action { case start, importData, configureAI }
    let finish: (Action) -> Void
    var title: String { L10n.via("Welcome to Via", "欢迎使用 Via") }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                BrandMark(size: 52).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 23, weight: .semibold))
                    Text(L10n.via("Browsing data stays on this Mac. AI is off by default.", "浏览资料保存在本机。AI 默认关闭。"))
                        .font(.callout).foregroundStyle(.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button(L10n.tr("Skip")) { finish(.start) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("ViaWelcome.skip")
            }
            .foregroundStyle(.white)
            .padding(24)
            .background(LinearGradient(colors: ViaPalette.reference.palette.gradientColors,
                                       startPoint: .topLeading, endPoint: .bottomTrailing))

            VStack(alignment: .leading, spacing: 20) {
                feature("square.stack.3d.up", L10n.via("Spaces and profiles", "空间与账号"),
                        L10n.via("Click the avatar to switch spaces. Right-click to choose a profile for work or personal sign-ins.",
                                 "点击左上角头像切换空间。右键选择 Profile，分开工作和个人账号。"))
                feature("magnifyingglass", L10n.via("Search from any page", "随时搜索"),
                        L10n.via("Enter an address, search the web or find an open tab.",
                                 "在当前页上方输入网址、搜索或查找已打开的标签。"), key: "⌘T")
                feature("doc.richtext", L10n.via("Preview local files", "预览本机文件"),
                        L10n.via("Open Markdown, PDFs, spreadsheets or 3D point clouds.",
                                 "打开 Markdown、PDF、表格或三维点云。"), key: "⌘O")
            }
            .padding(24)
            Divider()
            HStack(spacing: 10) {
                Button(L10n.via("Import data…", "导入资料…")) { finish(.importData) }
                    .accessibilityIdentifier("ViaWelcome.import")
                Button(L10n.via("AI settings…", "AI 设置…")) { finish(.configureAI) }
                    .accessibilityIdentifier("ViaWelcome.ai")
                Spacer()
                Button(L10n.via("Start browsing", "开始使用")) { finish(.start) }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("ViaWelcome.start")
            }
            .controlSize(.large)
            .padding(.horizontal, 24).padding(.vertical, 18)
        }
        .frame(width: 480)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String, key: String? = nil) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.accentColor).frame(width: 34, height: 34)
                .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let key {
                Text(key).font(.system(size: 13, weight: .medium, design: .rounded))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
    }
}
