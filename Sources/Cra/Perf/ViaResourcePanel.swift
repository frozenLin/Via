import AppKit
import SwiftUI

/// Uses the recorder's existing clock. No second polling loop, site cache on disk or process controls.
@MainActor
final class ViaResourcePanel: NSObject, ObservableObject, NSWindowDelegate {
    private static let shared = ViaResourcePanel()
    private var window: NSWindow?
    private var epoch = 0
    @Published fileprivate var usage: [PerfProcessUsage] = []
    @Published fileprivate var high: Set<Int32> = []
    @Published fileprivate var sites: [Int32: Set<String>] = [:]
    @Published fileprivate var visible: Set<Int32> = []
    fileprivate static var zh: Bool { L10n.language.hasPrefix("zh") }

    static func show() {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        if shared.window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: ViaResources(model: shared)))
            window.title = zh ? "Via 资源用量" : "Via Resource Usage"
            window.setContentSize(NSSize(width: 650, height: 450))
            window.styleMask.insert(.resizable)
            window.isReleasedWhenClosed = false
            window.delegate = shared
            window.center()
            shared.window = window
        }
        if HitchMonitor.background {
            if ViaBuild.quietTest { shared.window?.setFrameOrigin(NSPoint(x: -100_000, y: -100_000)) }
            shared.window?.orderBack(nil)
        } else {
            shared.window?.makeKeyAndOrderFront(nil)
        }
        if let recorder = PerfRecorder.shared { shared.load(app, recorder) }
    }

    static var isOpen: Bool { shared.window?.isVisible == true }
    static func close() { shared.window?.close() }

    static func refresh(app: AppDelegate, recorder: PerfRecorder) {
        guard shared.window?.occlusionState.contains(.visible) == true else { return }
        shared.load(app, recorder)
    }

    func windowWillClose(_ notification: Notification) {
        epoch += 1
        usage = []
        high = []
        sites = [:]
        visible = []
        window = nil
    }

    private func load(_ app: AppDelegate, _ recorder: PerfRecorder) {
        epoch += 1
        let generation = epoch
        let (sample, alerts) = recorder.viaSample()
        high = alerts
        usage = sample.sorted { $0.cpuPct == $1.cpuPct ? $0.pid < $1.pid : $0.cpuPct > $1.cpuPct }
        sites = [:]
        visible = []
        PerfEngine.viaSites(app) { [weak self] pid, host, shown in
            guard let self, epoch == generation else { return }
            sites[pid, default: []].insert(host)
            if shown { visible.insert(pid) }
        }
    }
}

@MainActor
private struct ViaResources: View {
    @ObservedObject var model: ViaResourcePanel
    private var zh: Bool { ViaResourcePanel.zh }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(zh ? "资源用量" : "Resource usage").font(.headline)
                Spacer()
                Button(zh ? "打开 Chromium 任务管理器" : "Open Chromium Task Manager") {
                    (NSApp.delegate as? AppDelegate)?.openTaskManager()
                }
            }
            if model.usage.isEmpty {
                Text(zh ? "等待采样。请在设置中开启性能记录，或直接使用 Chromium 任务管理器。" :
                     "Waiting for samples. Enable performance recording or open Chromium Task Manager.")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List(model.usage, id: \.pid) { item in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(label(item)).lineLimit(1).truncationMode(.middle)
                            Text(detail(item)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.high.contains(item.pid) {
                            Text(zh ? "持续高占用" : "Sustained load").font(.caption).foregroundStyle(.orange)
                        }
                        Text(String(format: "%.1f%%", item.cpuPct)).frame(width: 64, alignment: .trailing)
                        Text(PerfInsights.bytes(item.footprintBytes)).frame(width: 86, alignment: .trailing)
                    }.monospacedDigit().padding(.vertical, 3)
                }.listStyle(.inset)
            }
            Text(zh ? "按 CPU 排序，100% 表示一个核心。进程可能由多个标签共用。仅显示普通窗口的站点。渲染进程连续 6 次采样达到 20% 时标记。" :
                 "Sorted by CPU. 100% is one core. Processes may serve multiple tabs. Only regular sites are named. Renderers at 20% or more for six samples are marked.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(minWidth: 560, minHeight: 320)
    }

    private func label(_ item: PerfProcessUsage) -> String {
        if let hosts = model.sites[item.pid], !hosts.isEmpty { return hosts.sorted().joined(separator: " · ") }
        switch item.kind {
        case .browser: return "Via"
        case .renderer: return zh ? "网页" : "Pages"
        case .gpu: return "GPU"
        case .utility: return zh ? "网络、存储、音频" : "Network, storage, audio"
        case .other: return zh ? "其他" : "Other"
        }
    }

    private func detail(_ item: PerfProcessUsage) -> String {
        let pid = "PID \(item.pid)"
        guard model.sites[item.pid] != nil else { return pid }
        let shown = model.visible.contains(item.pid)
        return (shown ? (zh ? "可见" : "Visible") : (zh ? "后台" : "Background")) + " · " + pid
    }
}
