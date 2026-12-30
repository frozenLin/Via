import AppKit
import AVKit
import PDFKit
import Quartz
import WebKit

@MainActor
final class MiaFileView: NSView {
    let file: URL?
    private let header = NSStackView()
    private let name = NSTextField(labelWithString:"")
    private let detail = NSTextField(labelWithString:"")
    private static var preview: String { L10n.via("Preview", "预览") }
    private static var source: String { L10n.via("Source", "源码") }
    private let mode = NSSegmentedControl(labels:[MiaFileView.preview, MiaFileView.source], trackingMode:.selectOne, target:nil, action:nil)
    private let outline = NSPopUpButton(frame:.zero, pullsDown:true)
    private let bytes = NSButton(title:"HEX", target:nil, action:nil)
    private(set) var content: NSView?
    private var job: Task<Void,Never>?
    private var conversion: MiaMediaConversion?
    private var document: MiaDocument?
    private var ros: [[ViaROSInterface.Field]]?
    private var savedScale: CGFloat = 1
    private var navigationObservers: [NSKeyValueObservation] = []
    var historyChanged: (() -> Void)?
    var html: ViaHTMLPreview? { content as? ViaHTMLPreview }
    private(set) var status = "loading" {
        didSet {
            if ProcessInfo.processInfo.environment["CRA_COMMAND_FILE"] != nil { CraLog.note("mia preview " + status) }
        }
    }
    var zoom = 0.0 {
        didSet {
            let scale = min(5,max(0.25,pow(1.2,zoom)))
            (content as? WKWebView)?.pageZoom = scale
            (content as? ViaGeometryView)?.setScale(scale)
            if let pdf = content as? PDFView { pdf.scaleFactor = savedScale * scale }
        }
    }

    init(frame: NSRect, file: URL?) {
        self.file = file
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        header.orientation = .horizontal
        header.spacing = 10
        name.stringValue = file?.lastPathComponent ?? L10n.via("File unavailable", "文件不可用")
        name.lineBreakMode = .byTruncatingMiddle
        name.font = .systemFont(ofSize:13,weight:.medium)
        name.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        detail.font = .systemFont(ofSize:11)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        detail.setContentCompressionResistancePriority(.init(220),for:.horizontal)
        let revealLabel = L10n.via("Show in Finder", "在访达中显示")
        let reveal = NSButton(image: NSImage(systemSymbolName:"folder",accessibilityDescription:revealLabel)!,
                              target:self, action:#selector(revealFile))
        reveal.isBordered = false
        reveal.toolTip = revealLabel
        bytes.bezelStyle = .rounded
        bytes.controlSize = .small
        bytes.toolTip = L10n.via("Toggle hex view", "切换字节预览")
        bytes.target = self
        bytes.action = #selector(toggleBytes)
        mode.controlSize = .small
        mode.target = self
        mode.action = #selector(switchFileMode)
        mode.isHidden = true
        outline.isHidden = true
        outline.controlSize = .small
        outline.menu?.autoenablesItems = false
        outline.setAccessibilityLabel(L10n.via("Markdown outline", "Markdown 大纲"))
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1),for:.horizontal)
        for v in [name, detail, gap, outline, mode, bytes, reveal] as [NSView] { header.addArrangedSubview(v) }
        addSubview(header)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        header.frame = NSRect(x:14,y:bounds.height-39,width:max(0,bounds.width-28),height:36)
        content?.frame = header.isHidden ? bounds : NSRect(x:0,y:0,width:bounds.width,height:max(0,bounds.height-42))
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { (content as? AVPlayerView)?.player?.pause() }
    }
    func focus() { if let content, content.acceptsFirstResponder { window?.makeFirstResponder(content) } }
    func printContent() {
        if let pdf = (content as? PDFView)?.document {
            pdf.printOperation(for:.shared,scalingMode:.pageScaleDownToFit,autoRotate:true)?.run()
        } else if let web = content as? WKWebView { web.printOperation(with:.shared).run() }
    }
    private func replace(_ view: NSView?) {
        outline.isHidden = true
        outline.removeAllItems()
        let previous = content
        content = nil
        navigationObservers.removeAll()
        (previous as? AVPlayerView)?.player?.pause()
        (previous as? WKWebView)?.stopLoading()
        previous?.removeFromSuperview()
        (previous as? QLPreviewView)?.close()
        content = view
        if let view { addSubview(view) }
        if let html {
            navigationObservers = [\ViaHTMLPreview.canGoBack, \ViaHTMLPreview.canGoForward].map { key in
                html.observe(key, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.historyChanged?() }
                }
            }
        }
        if previous is ViaHTMLPreview { historyChanged?() }
        needsLayout = true
    }
    #if DEBUG
    private weak var lastSuspendedView: ViaHTMLPreview?
    #endif
    private var readingPosition: Double?
    func suspendHTML(ifHidden: @escaping () -> Bool) {
        guard let web = html, !web.isLoading else { return }
        web.callAsyncJavaScript("return globalThis.viaEdited === true ? null : window.scrollY",
                                arguments: [:], in: nil, in: .defaultClient) { [weak self, weak web] result in
            guard let self, let web, web === self.html, let y = try? result.get() as? Double,
                  y.isFinite, ifHidden() else { return }
            #if DEBUG
            self.lastSuspendedView = web
            #endif
            self.stop()
            self.readingPosition = y
            self.status = "html suspended"
        }
    }

    func resumeHTML() {
        if let readingPosition { load(resumeAt: readingPosition) }
    }

    func stop() {
        readingPosition = nil
        job?.cancel()
        job = nil
        replace(nil)
        conversion?.cancel()
        conversion = nil
        document = nil
        ros = nil
    }
    @objc private func revealFile() { if let file { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
    @objc private func toggleBytes() { load(asBytes:bytes.title == "HEX") }
    @objc private func switchFileMode() {
        if let document { render(document,source:mode.selectedSegment == 1) }
    }
    private func showOutline(_ web: WKWebView, rows: [[String]]) {
        guard web === content, !rows.isEmpty, let menu = outline.menu else { return }
        menu.addItem(withTitle:L10n.via("Outline", "大纲"), action:nil, keyEquivalent:"")
        for (index, row) in rows.enumerated() where row.count == 2 {
            let item = NSMenuItem(title:row[1],action:#selector(jumpToHeading),keyEquivalent:"")
            item.tag = index
            item.indentationLevel = min(5,max(0,(Int(row[0]) ?? 1)-1))
            item.target = self
            menu.addItem(item)
        }
        outline.isHidden = menu.items.count <= 1
    }
    @objc private func jumpToHeading(_ sender: NSMenuItem) {
        (content as? WKWebView)?.evaluateJavaScript("document.querySelectorAll('main :is(h1,h2,h3,h4,h5,h6)')[\(sender.tag)]?.scrollIntoView()")
    }
    func load(asBytes: Bool = false, resumeAt: Double? = nil) {
        stop()
        status = "loading"
        mode.isHidden = true
        bytes.title = asBytes ? L10n.via("Back", "返回") : "HEX"
        guard let file else { fail(L10n.via("The file is unavailable in this profile. Press ⌘O to select it again.", "引用已失效或不属于当前身份，请重新按 ⌘O 选择。")); return }
        header.isHidden = !asBytes && MiaDocument.htmlExtensions.contains(file.pathExtension.lowercased())
        detail.toolTip = nil
        detail.stringValue = L10n.via("Reading…", "正在读取…")
        job = Task { [weak self] in
            do {
                let (result, sections) = try await Task.detached(priority:.userInitiated) {
                    let doc = try MiaDocument.inspect(file, asBytes: asBytes, uiLanguage: L10n.language)
                    let ros = doc.kind == .code ? ViaROSInterface.sections(file.pathExtension, doc.text) : nil
                    return (doc, ros)
                }.value
                guard !Task.isCancelled, let self else { return }
                self.detail.stringValue = result.note
                switch result.kind {
                case .pdf:
                    guard let doc = PDFDocument(url:file), doc.isLocked || doc.pageCount > 0 else {
                        self.fail(L10n.via("Couldn’t read this PDF. Select HEX to inspect its contents.", "无法读取此 PDF。可用 HEX 检查文件内容。")); return
                    }
                    let view = PDFView()
                    view.document = doc
                    view.displayMode = .singlePageContinuous
                    self.replace(view)
                    self.layoutSubtreeIfNeeded()
                    view.autoScales = true
                    self.savedScale = max(view.scaleFactor,0.1)
                    self.detail.stringValue = doc.isLocked ? L10n.via("Password required", "需要密码")
                        : L10n.via(doc.pageCount == 1 ? "1 page" : "\(doc.pageCount) pages", "\(doc.pageCount) 页")
                    self.status = "pdf pages=\(doc.pageCount)"
                case let .raster(width,height,pixels):
                    guard let provider = CGDataProvider(data:pixels as CFData),
                          let image = CGImage(width:width, height:height, bitsPerComponent:8, bitsPerPixel:8,
                                              bytesPerRow:width, space:CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo:[], provider:provider, decode:nil, shouldInterpolate:false,
                                              intent:.defaultIntent) else { throw CocoaError(.fileReadCorruptFile) }
                    let view = NSImageView(image:NSImage(cgImage:image, size:.zero))
                    view.imageScaling = .scaleProportionallyUpOrDown
                    self.replace(view)
                    self.status = "raster " + result.note
                case .system:
                    guard let preview = QLPreviewView(frame:self.bounds,style:.normal) else {
                        self.fail(L10n.via("Quick Look is unavailable. Select HEX to inspect this file.", "系统预览不可用，请使用 HEX。")); return
                    }
                    // The tab owns this preview across window moves. Quick Look
                    // must not also close it when the host window goes away.
                    preview.shouldCloseWithWindow = false
                    preview.autostarts = false
                    self.replace(preview)
                    preview.previewItem = file as NSURL
                    self.detail.stringValue = L10n.via("Quick Look", "快速查看")
                    self.status = "quicklook"
                case .media: try await self.showMedia(file)
                case .html:
                    // Full-bleed document. Don't retain the source string after handing it to WebKit.
                    let web = ViaHTMLPreview(text: result.text, chinese: L10n.language.hasPrefix("zh"),
                                             interactive: result.canRunHTML, scrollPosition: resumeAt)
                    self.replace(web)
                    web.pageZoom = min(5, max(0.25, pow(1.2, self.zoom)))
                    self.status = "html"
                default:
                    self.document = result
                    self.ros = sections
                    let scene = result.geometry != nil
                    self.mode.setLabel(scene ? "3D" : Self.preview, forSegment:0)
                    self.mode.setLabel(result.kind == .summary ? L10n.via("Summary", "摘要") : Self.source, forSegment:1)
                    self.mode.isHidden = !scene && sections == nil && ![.markdown, .sheet].contains(result.kind)
                    self.mode.selectedSegment = 0
                    self.render(result,source:false)
                }
            } catch {
                if !Task.isCancelled { self?.fail(error.localizedDescription) }
            }
        }
    }
    private func fail(_ message: String) {
        status = "unavailable"
        detail.stringValue = L10n.via("Preview unavailable", "无法预览")
        let text = NSTextField(wrappingLabelWithString:message)
        text.alignment = .center
        text.textColor = .secondaryLabelColor
        let box = NSView()
        box.addSubview(text)
        text.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([text.centerXAnchor.constraint(equalTo:box.centerXAnchor),
                                     text.centerYAnchor.constraint(equalTo:box.centerYAnchor),
                                     text.widthAnchor.constraint(lessThanOrEqualTo:box.widthAnchor,multiplier:0.85)])
        replace(box)
    }
    private func render(_ doc: MiaDocument, source: Bool) {
        guard let file else { return }
        if let mesh = doc.geometry {
            if !source {
                let view = ViaGeometryView(geometry:mesh)
                replace(view)
                view.setScale(pow(1.2,zoom))
                let size = mesh.isCloud
                    ? L10n.via("Points \(mesh.vertices.count)", "\(mesh.vertices.count) 点")
                    : L10n.via("Triangles \(mesh.indices.count / 3)", "\(mesh.indices.count / 3) 个三角形")
                detail.stringValue = size + L10n.via(" · Drag to rotate · Scroll to zoom · Double-click to reset", " · 拖动旋转 · 滚动缩放 · 双击还原")
                detail.toolTip = String(format:L10n.via("XYZ extent   %.4g × %.4g × %.4g", "XYZ 跨度   %.4g × %.4g × %.4g"),mesh.extent.x,mesh.extent.y,mesh.extent.z)
                status = "scene vertices=\(mesh.vertices.count) triangles=\(mesh.indices.count/3)"
                return
            }
            detail.stringValue = doc.kind == .summary ? L10n.via("Structure summary", "结构摘要") : doc.note
        }
        let web = MiaReadOnlyDocument.view(doc, source:source && doc.geometry == nil, file:file, ros:ros) { [weak self] web, rows in
            self?.showOutline(web,rows:rows)
        }
        replace(web)
        web.pageZoom = min(5,max(0.25,pow(1.2,zoom)))
        status = source ? "source" : String(describing:doc.kind)
    }
    private func showMedia(_ url: URL) async throws {
        var asset = AVURLAsset(url:url)
        if (try? await asset.load(.isPlayable)) != true {
            try Task.checkCancellation()
            detail.stringValue = L10n.via("Converting on this Mac…", "本地转码中…")
            let worker = try MiaMediaConversion()
            conversion = worker
            let result = try await worker.convert(url)
            try Task.checkCancellation()
            asset = AVURLAsset(url:result)
            guard try await asset.load(.isPlayable) else { throw CocoaError(.fileReadCorruptFile) }
        }
        try Task.checkCancellation()
        let player = AVPlayer(playerItem:AVPlayerItem(asset:asset))
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = player
        view.showsFullScreenToggleButton = true
        replace(view)
        detail.stringValue = conversion == nil ? L10n.via("Local media", "本地媒体")
            : L10n.via("Local conversion preview · Up to 10 minutes or 512 MiB", "本地转码预览，最多 10 分钟或 512 MiB")
        status = conversion == nil ? "media native" : "media converted"
    }
    func inspectForTest() {
        guard ProcessInfo.processInfo.environment["CRA_COMMAND_FILE"] != nil else { return }
        #if DEBUG
        if let html {
            let full = header.isHidden && html.frame == bounds && !bounds.isEmpty
            let released = lastSuspendedView == nil
            let state = """
            const n = selector => document.querySelectorAll(selector).length;
            return 'ready=' + Number(document.readyState === 'complete') + ' links=' + n('a[href^="#"]') +
                ' buttons=' + n('button') + ' canvas=' + n('canvas') + ' y=' + Math.round(scrollY) +
                ' hash=' + Number(!!location.hash);
            """
            html.callAsyncJavaScript(state, arguments: [:], in: nil, in: .defaultClient) { result in
                let summary = (try? result.get() as? String) ?? "pending"
                CraLog.note("mia verification html full=\(full) released=\(released) " + summary)
            }
            return
        }
        #endif
        if let web = content as? WKWebView {
            let check = """
            (()=>{const n=s=>document.querySelectorAll(s).length;
            return 'ready='+document.body.dataset.ready+' chars='+document.body.innerText.length+' headings='+n('h1,h2')+
                ' cells='+n('td')+' blocks='+n('pre')+' syntax='+n('pre span')+' tasks='+n('input[type=checkbox]')+
                ' rosFields='+n('tr[data-field]')+' sheetRows='+n('.sheet tbody tr:not([hidden])')+
                ' alerts='+n('.alert')+' folds='+n('.markdown details[open]')+
                ' images='+Array.from(document.images).filter(i=>i.naturalWidth>0).length+' injected='+!!window.miaInjected+
                ' math='+n('.katex')+' display='+n('.katex-display')+' diagrams='+n('img.via-diagram')+
                ' mathFont='+Array.from(document.fonts).some(f=>f.family.includes('KaTeX') && f.status==='loaded')+
                ' graphLinks='+n('a[href]:not([data-document]):not([href^="#"])')+
                ' outline='+n('main :is(h1,h2,h3,h4,h5,h6)[id]')+' localLinks='+n('a[data-document]')})()
            """
            web.evaluateJavaScript(check) { value,_ in CraLog.note("mia verification " + (value as? String ?? "pending")) }
        } else if let player = (content as? AVPlayerView)?.player {
            let ready = player.currentItem?.status == .readyToPlay
            player.isMuted = true
            if ready && player.currentTime().seconds < 0.05 { player.play() }
            CraLog.note("mia verification media ready=\(ready && player.currentTime().seconds > 0.04)")
        } else { CraLog.note("mia verification " + status) }
    }
}
