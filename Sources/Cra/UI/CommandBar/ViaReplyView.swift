import AppKit

private extension ViaChat.Model {
    var title: String {
        switch self {
        case .apple: L10n.tr("Apple Intelligence")
        case .qwen4: "Qwen 4B"
        case .qwen8: "Qwen 8B"
        }
    }
}

/// The follow-up field owns its editor and never calls the command bar's search delegate.
@MainActor
final class ViaReplyView: NSView, NSTextFieldDelegate {
    private let scroll = NSScrollView()
    private let answer = NSTextView()
    private let footer = NSView()
    private let field = CommandInputField(string: "")
    private let templateButton = NSButton()
    private var templates = ViaChat.Templates(chinese: L10n.language.hasPrefix("zh"))
    private weak var templateMenu: NSMenu?
    private let models = NSPopUpButton()
    private let run = NSButton()
    private let send = NSButton()
    private weak var reply: ViaCommandReply?
    private var close: (() -> Void)?
    var hasVisibleText: Bool { !isHidden && answer.visibleRect.width > 0 && answer.visibleRect.height > 0 }

    init() {
        super.init(frame: .zero)
        isHidden = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        answer.isEditable = false
        answer.drawsBackground = false
        answer.isVerticallyResizable = true
        answer.autoresizingMask = [.width]
        answer.textContainer?.widthTracksTextView = true
        answer.font = .systemFont(ofSize: Design.TypeSize.rowTitle)
        answer.textContainerInset = .init(width: 10, height: 8)
        scroll.documentView = answer
        addSubview(scroll)
        footer.wantsLayer = true
        footer.layer?.cornerRadius = Design.Radius.popover
        footer.layer?.cornerCurve = .continuous
        addSubview(footer)
        field.delegate = self
        field.placeholderString = L10n.via("Ask a follow-up…", "继续追问…")
        field.setAccessibilityLabel(L10n.via("On-device follow-up", "本机追问"))
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = answer.font
        field.toolTip = L10n.via("Press Return to send up to 3,072 UTF-8 bytes", "按回车发送，最多 3072 个 UTF-8 字节")
        models.setAccessibilityLabel(L10n.via("On-device model", "本机模型"))
        models.toolTip = L10n.via("Choose the local model for follow-ups and retries", "选择追问或重试使用的本机模型")
        models.font = .systemFont(ofSize: Design.TypeSize.tooltip, weight: .medium)
        for control in [templateButton, models, run, send] {
            control.isBordered = false
            control.target = self
            footer.addSubview(control)
        }
        footer.addSubview(field)
        templateButton.action = #selector(showTemplates)
        templateButton.toolTip = L10n.via("Local templates · This conversation only", "本机模板 · 仅本次对话")
        templateButton.imagePosition = .imageOnly
        templateButton.image = NSImage(systemSymbolName: "text.badge.plus", accessibilityDescription: L10n.via("Local templates", "本机模板"))
        models.action = #selector(selectModel)
        run.action = #selector(stopOrRetry)
        run.imagePosition = .imageOnly
        send.action = #selector(submit)
        send.imagePosition = .imageOnly
        send.image = NSImage(systemSymbolName: "arrow.up.circle.fill", accessibilityDescription: L10n.via("Send follow-up", "发送追问"))
    }

    required init?(coder: NSCoder) { nil }

    override func cancelOperation(_ sender: Any?) { close?() }

    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 8)
        let selectorWidth = min(128, width * 0.36)
        scroll.frame = NSRect(x: 0, y: 40, width: bounds.width, height: max(0, bounds.height - 40))
        footer.frame = NSRect(x: 4, y: 0, width: width, height: 36)
        templateButton.frame = NSRect(x: 4, y: 3, width: 30, height: 30)
        send.frame = NSRect(x: width - 34, y: 3, width: 30, height: 30)
        run.frame = send.frame.offsetBy(dx: -30, dy: 0)
        models.frame = NSRect(x: run.frame.minX - selectorWidth, y: 5, width: selectorWidth, height: 26)
        field.frame = NSRect(x: 38, y: 8, width: max(0, models.frame.minX - 42), height: 20)
    }

    func display(_ reply: ViaCommandReply, dark: Bool, close: @escaping () -> Void) {
        guard let message = reply.text else { return }
        if isHidden {
            self.reply = reply
            self.close = close
            reply.onClear = { [weak self] in self?.clear() }
            models.removeAllItems()
            models.addItems(withTitles: reply.models.map { L10n.via("On-device · ", "本机 · ") + $0.title })
            if reply.models.isEmpty { models.addItem(withTitle: reply.remote ? L10n.via("Custom API", "自定义 API") : L10n.via("No local models available", "本机 · 无可用模型")) }
            models.setAccessibilityLabel(reply.remote ? L10n.via("Custom API", "自定义 API") : L10n.via("On-device model", "本机模型"))
            models.toolTip = reply.remote ? L10n.via("Follow-ups go to your configured API", "追问会发送至配置的 API") : L10n.via("Choose the local model for follow-ups and retries", "选择追问或重试使用的本机模型")
            field.setAccessibilityLabel(reply.remote ? L10n.via("API follow-up", "API 追问") : L10n.via("On-device follow-up", "本机追问"))
            isHidden = false
            window?.makeFirstResponder(field)
        }
        let generating = reply.state == .generating
        let ink: NSColor = dark ? .white : .black
        footer.layer?.backgroundColor = ink.withAlphaComponent(Design.Ink.rowHover(light: !dark).alpha).cgColor
        field.textColor = ink
        answer.textColor = ink
        models.isEnabled = !generating && !reply.models.isEmpty
        send.isEnabled = !generating
        run.isEnabled = generating || reply.chat.interrupted != nil || !reply.chat.turns.isEmpty
        run.toolTip = generating ? L10n.via("Stop generating", "停止生成") : L10n.via("Try again", "重新回答")
        run.image = NSImage(systemSymbolName: generating ? "stop.circle" : "arrow.clockwise", accessibilityDescription: run.toolTip)
        var blocks = reply.chat.turns.map { L10n.via("You · ", "你 · ") + $0.prompt + "\n" + $0.model.title + " · " + $0.answer }
        if reply.state != .ready {
            let prompt = reply.chat.pending?.prompt ?? reply.chat.interrupted?.prompt
            blocks.append((prompt.map { L10n.via("You · ", "你 · ") + $0 + "\n" } ?? "") + message)
        }
        let transcript = blocks.joined(separator: "\n\n")
        guard answer.string != transcript else { return }
        answer.string = transcript
        let start = transcript.utf16.count - (blocks.last?.utf16.count ?? 0)
        answer.scrollRangeToVisible(NSRange(location: start, length: min(180, transcript.utf16.count - start)))
    }

    private func clear() {
        isHidden = true
        reply = nil
        close = nil
        templateMenu?.cancelTracking()
        templates = ViaChat.Templates(chinese: L10n.language.hasPrefix("zh"))
        field.abortEditing()
        field.stringValue = ""
        (field.cell as? CommandInputCell)?.editor.string = ""
        answer.string = ""
    }

    private var draft: String { field.currentEditor()?.string ?? field.stringValue }
    private var composing: Bool { (field.currentEditor() as? NSTextView)?.hasMarkedText() == true }

    @objc private func showTemplates() {
        guard reply != nil, !composing else { return }
        let menu = NSMenu(), remove = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(.sectionHeader(title: L10n.via("Local templates · This conversation only", "本机模板 · 仅本次对话")))
        let text = draft
        for (index, template) in templates.items.enumerated() {
            if index == ViaChat.Templates.customStart { menu.addItem(.separator()) }
            let item = menu.addItem(withTitle: template.title, action: #selector(fillTemplate(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.isEnabled = templates.filling(index, draft: text) != nil
            if index >= ViaChat.Templates.customStart {
                let delete = remove.addItem(withTitle: template.title, action: #selector(removeTemplate(_:)), keyEquivalent: "")
                delete.target = self
                delete.tag = index
            }
        }
        menu.addItem(.separator())
        let save = menu.addItem(withTitle: L10n.via("Save Draft as Template", "将当前草稿存为模板"), action: #selector(saveTemplate), keyEquivalent: "")
        save.target = self
        save.isEnabled = templates.canSave(text)
        if !remove.items.isEmpty {
            menu.addItem(withTitle: L10n.via("Delete Custom Template", "删除自定义模板"), action: nil, keyEquivalent: "").submenu = remove
        }
        templateMenu = menu
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: templateButton)
    }

    @objc private func saveTemplate() {
        guard reply != nil, !composing else { return }
        templates.save(draft)
    }

    @objc private func removeTemplate(_ item: NSMenuItem) {
        templates.remove(item.tag)
    }

    @objc private func fillTemplate(_ item: NSMenuItem) {
        guard reply != nil, !composing, let text = templates.filling(item.tag, draft: draft) else { return }
        field.stringValue = text
        window?.makeFirstResponder(field)
        field.currentEditor()?.string = text
        field.currentEditor()?.selectedRange = NSRange(location: text.utf16.count, length: 0)
    }

    @objc private func selectModel() {
        guard let reply, reply.models.indices.contains(models.indexOfSelectedItem) else { return }
        reply.model = reply.models[models.indexOfSelectedItem]
    }

    @objc private func stopOrRetry() {
        guard let reply else { return }
        if reply.state == .generating { reply.stop() } else { reply.retry() }
    }

    @objc private func submit() {
        guard !composing, let reply, reply.state != .generating else { return }
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard reply.send(text) else { NSSound.beep(); return }
        field.stringValue = ""
        field.currentEditor()?.string = ""
        window?.makeFirstResponder(field)
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        guard let editor = field.currentEditor() as? NSTextView else { return }
        editor.allowsUndo = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)): close?()
        case #selector(NSResponder.insertNewline(_:)):
            guard !textView.hasMarkedText() else { return false }
            submit()
        default: return false
        }
        return true
    }
}
