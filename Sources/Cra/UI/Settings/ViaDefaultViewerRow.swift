import SwiftUI

/// A document association is independent of the browser for HTTP and HTTPS links.
struct ViaDefaultViewerRow: View {
    private let system = SystemIntegration.shared
    private let documents = SystemIntegration.documents

    var body: some View {
        SettingsPlainRow("Default file viewer", detail: system.documentNotice ?? L10n.via(
            "Open web pages, PDFs, Markdown, CSV, Office documents, images and videos. Code files keep their current editor.",
            "可选择网页、PDF、Markdown、CSV、Office、图片和视频。代码文件保留原编辑器。")) {
            Menu(L10n.via("Choose file types…", "选择类型…")) {
                ForEach(documents.groups, id: \.name) { group in
                    let title = L10n.via(group.name, ["Images": "图片", "Videos": "视频"][group.name] ?? group.name)
                    let count = system.assignedDocuments.intersection(group.identifiers).count
                    Button("\(title)    \(count)/\(group.identifiers.count)") {
                        Task { await system.makeDefaultViewer(group: group.name) }
                    }.disabled(count == group.identifiers.count)
                }
                Divider()
                Button(L10n.via("Open all listed types in Via…", "将以上全部类型设为由 Via 打开…")) {
                    Task { await system.makeDefaultViewer() }
                }.disabled(system.assignedDocuments.count == documents.identifiers.count)
            }
            .fixedSize()
            .disabled(system.isPromptingDefault)
        }
    }
}
