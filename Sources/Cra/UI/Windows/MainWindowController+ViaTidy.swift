import AppKit

extension MainWindowController {
    func offerAPITidy() {
        guard ViaAI.shared.mode == .api, ViaAI.shared.offerRemoteTidy, !isStandalone else { return }
        viaTidy(api: true)
    }

    private func confirmTitles(_ request: TidyTabs.Request) async throws -> TidyTabsModel.Answer {
        let consent = ViaAI.shared.revision
        guard let window, window.attachedSheet == nil, !isStandalone,
              ViaAI.shared.offerRemoteTidy, let batch = ViaTidyModel(request) else { throw CancellationError() }
        let space = focusedSpaceID, profile = focusedSpace.profileID
        let alert = NSAlert()
        alert.messageText = L10n.via("Send \(batch.request.tabs.count) short tab titles to your API?", "向自定义 API 发送 \(batch.request.tabs.count) 个短标题？")
        alert.informativeText = L10n.via("Recipient · ", "接收方 · ") + (URL(string: ViaAIProvider.shared.baseURL)?.host ?? "API") +
            L10n.via("\nReview the titles below. Via sends only this batch, excluding page contents, conversations, and URLs.", "\n仅本次整理。请核对下列标题，网页正文、对话记录和地址不会附加。")
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 402, height: 170))
        scroll.hasVerticalScroller = true
        let text = NSTextView(frame: scroll.contentView.bounds)
        text.isEditable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.font = .systemFont(ofSize: 12)
        text.string = batch.request.tabs.enumerated().map { "\($0.offset + 1).  \($0.element.title)" }.joined(separator: "\n")
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: L10n.tr("Cancel")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: L10n.via("Send These Titles", "发送本次标题"))
        guard await alert.beginSheetModal(for: window) == .alertSecondButtonReturn,
              !Task.isCancelled, ViaAI.shared.revision == consent, focusedSpaceID == space,
              focusedSpace.profileID == profile, window.isVisible else { throw CancellationError() }
        return try await ViaAIProvider.shared.tidy(request)
    }

    func viaTidy(qwen: Bool = false, api: Bool = false, fixture: String? = nil) {
        let space = focusedSpaceID
        let service = TidyTabsService.shared
        guard ViaBuild.enabled, !isIncognito, !isStandalone else { return }
        if store.tidyingSpaces.contains(space) {
            service.cancel(space, store: store)
            showToast(L10n.via("Tidy Tabs canceled", "已取消整理"))
            return
        }
        guard store.settings.tidyTabs else { showToast(L10n.via("Enable Tidy Tabs in Settings first", "请先在设置中开启 Tidy Tabs")); return }
        let profile = focusedSpace.profileID
        let current = { [weak self] in
            guard let self else { return false }
            return self.focusedSpaceID == space && self.focusedSpace.profileID == profile && self.window?.isVisible == true
        }
        let review = TidyTabsService.Review(current: current, choose: { [weak self] answer, plan, excluded in
            guard let self, let window = self.window, window.attachedSheet == nil else { return nil }
            let picker = ViaTidyPicker(answer, plan, excluded: excluded, space: self.focusedSpace.title)
            return await picker.choose(in: window, fixture: fixture)
        }, notify: { [weak self] text in self?.showToast(text) })
        var preferred: TidyTabsService.Generate?
        if qwen, ViaAI.shared.mode == .device { preferred = { try await ViaLocalChat.tidy($0) } }
        if api {
            preferred = { [weak self] request in
                guard let self else { throw CancellationError() }
                do { return try await self.confirmTitles(request) }
                catch is CancellationError { throw CancellationError() }
                catch {
                    self.showToast(L10n.via("No usable API result. Using local rules.", "API 未给出可用结果，已切回本机规则"))
                    throw error
                }
            }
        }
        let ready = store.canTidy(space)
        guard service.tidy(space, store: store, review: review, preferred: preferred) != nil else {
            if ready { showToast(L10n.via("No eligible pages to organize", "这批标签没有适合整理的普通网页")) }
            else if store.tabs(under: focusedSpace.todayContainerID).count < TidyTabs.minimumTabs {
                showToast(L10n.via("Today needs at least \(TidyTabs.minimumTabs) tabs, including grouped tabs", "Today 至少需要 \(TidyTabs.minimumTabs) 个标签，已分组的也计入"))
            } else { showToast(L10n.via("No new ungrouped tabs in Today", "Today 没有新的未分组标签")) }
            return
        }
        if qwen { showToast(L10n.via("Organizing with Qwen on this Mac. Click again to cancel.", "正在使用本机 Qwen 整理，再点一次可取消")) }
    }
}

/// The picker can only remove destinations from a validated plan. It cannot introduce new tab IDs.
@MainActor
private final class ViaTidyPicker: NSObject {
    private let sheet = NSAlert()
    private var choices: [(button: NSButton, target: UUID?, group: TidyTabs.Proposal)] = []

    init(_ answer: TidyTabsModel.Answer, _ plan: TidyTabs.Plan, excluded: Int, space: String) {
        super.init()
        let source = answer.request
        sheet.messageText = L10n.via("Tidy “\(space)”", "整理「\(space)」")
        sheet.icon = NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: nil)
        let total = source.tabs.count + excluded
        sheet.informativeText = L10n.via(
            "\(L10n.lookup(answer.provider)) · \(total) tabs reviewed, \(excluded) skipped. Only selected groups will move. Press ⌘Z to undo.",
            "\(L10n.lookup(answer.provider)) · 本轮查看 \(total) 个标签，跳过 \(excluded) 个。只移动勾选组中的标签，可按 ⌘Z 撤销。")
        sheet.addButton(withTitle: L10n.via("Apply", "应用"))
        sheet.addButton(withTitle: L10n.tr("Cancel")).keyEquivalent = "\u{1b}"
        let list = NSStackView()
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 4
        func append(_ group: TidyTabs.Proposal, target: UUID? = nil) {
            let prefix = target == nil ? L10n.via("Create", "新建") : L10n.via("Add to", "加入")
            let button = NSButton(checkboxWithTitle: "\(prefix)  \(group.name)  ·  \(group.tabs.count)",
                                  target: self, action: #selector(update))
            button.state = .on
            button.font = .systemFont(ofSize: 13, weight: .semibold)
            button.lineBreakMode = .byTruncatingTail
            button.widthAnchor.constraint(lessThanOrEqualToConstant: 382).isActive = true
            choices.append((button, target, group))
            list.addArrangedSubview(button)
            for index in group.tabs {
                let title = source.tabs[index].title.components(separatedBy: .controlCharacters).joined(separator: " ")
                let label = NSTextField(labelWithString: "      " + title)
                label.font = .systemFont(ofSize: 12)
                label.textColor = .secondaryLabelColor
                label.lineBreakMode = .byTruncatingTail
                label.toolTip = title
                label.widthAnchor.constraint(lessThanOrEqualToConstant: 382).isActive = true
                list.addArrangedSubview(label)
                if index == group.tabs.last { list.setCustomSpacing(12, after: label) }
            }
        }
        for target in source.existingGroups {
            if let tabs = plan.joins[target.id] { append(.init(name: target.name, tabs: tabs), target: target.id) }
        }
        for group in plan.newGroups { append(group) }
        list.frame.size = NSSize(width: 384, height: list.fittingSize.height)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 406, height: min(286, list.frame.height)))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        if !list.isFlipped { list.scroll(NSPoint(x: 0, y: max(0, list.frame.height - scroll.frame.height))) }
        sheet.accessoryView = scroll
        update()
    }

    @objc private func update() {
        let count = choices.reduce(0) { $0 + ($1.button.state == .on ? $1.group.tabs.count : 0) }
        sheet.buttons[0].title = L10n.via("Tidy \(L10n.plural("%lld tabs", count))", "整理 \(count) 个标签")
        sheet.buttons[0].isEnabled = count > 0
    }

    func choose(in window: NSWindow, fixture: String?) async -> TidyTabs.Plan? {
        if ViaBuild.quietTest, let fixture {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
                if fixture == "partial", choices.count > 1 { choices.first?.button.performClick(nil) }
                let cancel = fixture == "cancel"
                CraLog.note("Via review groups=\(choices.count) cancel=\(cancel)")
                sheet.buttons[cancel ? 1 : 0].performClick(nil)
            }
        }
        guard await sheet.beginSheetModal(for: window) == .alertFirstButtonReturn else { return nil }
        var result = TidyTabs.Plan(newGroups: [], joins: [:])
        for choice in choices where choice.button.state == .on {
            if let target = choice.target { result.joins[target] = choice.group.tabs }
            else { result.newGroups.append(choice.group) }
        }
        return result
    }
}
