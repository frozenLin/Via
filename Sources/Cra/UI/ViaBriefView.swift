import AppKit
import Combine
import SwiftUI

extension MainWindowController {
    private var viaBriefScope: ViaBrief.Scope? {
        guard ViaBuild.enabled, !isStandalone,
              let session = store.prefs.windows.first(where: { $0.id == windowID }),
              let spaceID = session.focusedSpaceID, let space = store.space(spaceID) else { return nil }
        return ViaBrief.Scope(session: session, activeWindow: store.activeWindowID, space: space,
                              resolvedProfile: store.profileID(space: spaceID), standalone: store.isStandalone(space: spaceID))
    }

    var canShowViaBrief: Bool { viaBriefScope != nil }

    func showViaBrief() {
        guard let window, window.attachedSheet == nil, let scope = viaBriefScope else { return }
        if commandBar.isOpen { commandBar.close() }
        guard viaBriefScope == scope,
              let brief = ViaBrief(scope: scope, now: store.clock.now, item: store.item, profile: store.profileID(item:))
        else { return }
        DialogPanel.present(over: window) { close in
            ViaBriefView(brief: brief, isCurrent: { [weak self] in self?.viaBriefScope == scope }, close: close)
        }
    }
}

private struct ViaBriefView: View {
    let brief: ViaBrief
    let isCurrent: () -> Bool
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if isCurrent() {
                HStack {
                    Text(L10n.via("Today’s Recap", "今日回顾")).font(.title2.weight(.semibold))
                    Spacer()
                    Text(brief.date.formatted(.dateTime.month().day().year().hour().minute().locale(Locale(identifier: L10n.language)))).foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    metric(L10n.via("Open Tabs", "当前标签"), brief.open)
                    metric(L10n.via("New Today", "今日新增"), brief.created)
                    metric(L10n.via("Active Today", "今日活跃"), brief.active)
                }
                Divider()
                activity
                Text(guidance)
                Text(L10n.via(
                    "Includes Today and pinned tabs still in this Space. Each tab counts once, at its last active time. Restored or background tabs may count. Via doesn’t read history or page contents for this recap.",
                    "仅统计本空间仍保留的 Today 和固定标签。每个标签只计最后活跃时段，恢复和后台打开也可能计入。未读取历史记录或网页正文。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Label(L10n.via("On this Mac only", "仅本机汇总"), systemImage: "lock").foregroundStyle(.secondary)
                Spacer()
                Button(L10n.tr("Done"), action: close).keyboardShortcut(.cancelAction)
            }
        }
        .frame(width: 408)
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onChange(of: isCurrent()) { _, current in if !current { close() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification))) { _ in
            // The app updates activeWindowID during the same notification.
            Task { @MainActor in if !isCurrent() { close() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))) { _ in close() }
    }

    private func metric(_ name: String, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.callout).foregroundStyle(.secondary)
            Text(count, format: .number).font(.system(size: 26, weight: .medium)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.via("Last active", "最后活跃时段")).fontWeight(.medium)
            ForEach(brief.activity.indices, id: \.self) { index in
                let label = ["00–06", "06–12", "12–18", "18–24"][index]
                let count = brief.activity[index]
                HStack(spacing: 12) {
                    Text(label).foregroundStyle(.secondary)
                    ProgressView(value: Double(count), total: Double(max(brief.active, 1))).tint(.secondary)
                    Text(count, format: .number).frame(minWidth: 28, alignment: .trailing)
                }
                .monospacedDigit()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.via("\(label), \(L10n.plural("%lld tabs", count))", "\(label) 时，\(count) 个标签"))
            }
        }
    }

    private var guidance: String {
        if brief.open == 0 { return L10n.via("There are no tabs to count in this Space yet.", "当前空间还没有可统计的标签。") }
        if brief.unread > 0 { return L10n.via("Pinned tabs · \(brief.pinned). Unread tabs · \(brief.unread).", "已固定 \(brief.pinned) 个标签。可以先查看 \(brief.unread) 个未读标签。") }
        return L10n.via("Pinned tabs · \(brief.pinned). No unread tabs.", "已固定 \(brief.pinned) 个标签，当前没有未读标签。")
    }
}
