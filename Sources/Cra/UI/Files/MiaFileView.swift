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
    private let mode = NSSegmentedControl(labels:["预览","源码"], trackingMode:.selectOne, target:nil, action:nil)
    private let outline = NSPopUpButton(frame:.zero, pullsDown:true)
    private let bytes = NSButton(title:"HEX", target:nil, action:nil)
    private(set) var content: NSView?
    private var job: Task<Void,Never>?
    private var conversion: MiaMediaConversion?
    private var document: MiaDocument?
    private var ros: [[ViaROSInterface.Field]]?
    private var savedScale: CGFloat = 1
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
        name.stringValue = file?.lastPathComponent ?? "文件不可用"
        name.lineBreakMode = .byTruncatingMiddle
        name.font = .systemFont(ofSize:13,weight:.medium)
        name.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        detail.font = .systemFont(ofSize:11)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        detail.setContentCompressionResistancePriority(.init(220),for:.horizontal)
        let reveal = NSButton(image: NSImage(systemSymbolName:"folder",accessibilityDescription:"在访达中显示")!,
                              target:self, action:#selector(revealFile))
        reveal.isBordered = false
        reveal.toolTip = "在访达中显示"
        bytes.bezelStyle = .rounded
        bytes.controlSize = .small
        bytes.toolTip = "切换字节预览"
        bytes.target = self
        bytes.action = #selector(toggleBytes)
        mode.controlSize = .small
        mode.target = self
        mode.action = #selector(switchFileMode)
        mode.isHidden = true
        outline.isHidden = true
        outline.controlSize = .small
        outline.menu?.autoenablesItems = false
        outline.setAccessibilityLabel("Markdown 大纲")
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1),for:.horizontal)
        for v in [name, detail, gap, outline, mode, bytes, reveal] as [NSView] { header.addArrangedSubview(v) }
        addSubview(header)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        header.frame = NSRect(x:14,y:bounds.height-39,width:max(0,bounds.width-28),height:36)
        content?.frame = NSRect(x:0,y:0,width:bounds.width,height:max(0,bounds.height-42))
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
        (content as? QLPreviewView)?.close()
        (content as? AVPlayerView)?.player?.pause()
        (content as? WKWebView)?.stopLoading()
        content?.removeFromSuperview()
        content = view
        if let view { addSubview(view) }
        needsLayout = true
    }
    func stop() {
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
        menu.addItem(withTitle:"大纲", action:nil, keyEquivalent:"")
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
    func load(asBytes: Bool = false) {
        stop()
        status = "loading"
        mode.isHidden = true
        bytes.title = asBytes ? "返回" : "HEX"
        guard let file else { fail("引用已失效或不属于当前身份，请重新按 ⌘O 选择。"); return }
        detail.stringValue = "正在读取…"
        job = Task { [weak self] in
            do {
                let (result, sections) = try await Task.detached(priority:.userInitiated) {
                    let doc = try MiaDocument.inspect(file,asBytes:asBytes)
                    let ros = doc.kind == .code ? ViaROSInterface.sections(file.pathExtension, doc.text) : nil
                    return (doc, ros)
                }.value
                guard !Task.isCancelled, let self else { return }
                self.detail.stringValue = result.note
                switch result.kind {
                case .pdf:
                    guard let doc = PDFDocument(url:file), doc.isLocked || doc.pageCount > 0 else {
                        self.fail("无法读取此 PDF。可用 HEX 检查文件内容。"); return
                    }
                    let view = PDFView()
                    view.document = doc
                    view.displayMode = .singlePageContinuous
                    self.replace(view)
                    self.layoutSubtreeIfNeeded()
                    view.autoScales = true
                    self.savedScale = max(view.scaleFactor,0.1)
                    self.detail.stringValue = doc.isLocked ? "需要密码" : "\(doc.pageCount) 页"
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
                        self.fail("系统预览不可用，请使用 HEX。"); return
                    }
                    self.replace(preview)
                    preview.autostarts = false
                    preview.previewItem = file as NSURL
                    self.detail.stringValue = "快速查看"
                    self.status = "quicklook"
                case .media: try await self.showMedia(file)
                default:
                    self.document = result
                    self.ros = sections
                    let scene = result.geometry != nil
                    self.mode.setLabel(scene ? "3D" : "预览", forSegment:0)
                    self.mode.setLabel(result.kind == .summary ? "摘要" : "源码", forSegment:1)
                    self.mode.isHidden = !scene && sections == nil && ![.markdown, .html, .sheet].contains(result.kind)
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
        detail.stringValue = "无法预览"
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
                let size = mesh.isCloud ? "\(mesh.vertices.count) 点" : "\(mesh.indices.count/3) 个三角形"
                detail.stringValue = size + " · 拖动旋转 · 滚动缩放 · 双击还原"
                detail.toolTip = String(format:"XYZ 跨度   %.4g × %.4g × %.4g",mesh.extent.x,mesh.extent.y,mesh.extent.z)
                status = "scene vertices=\(mesh.vertices.count) triangles=\(mesh.indices.count/3)"
                return
            }
            detail.stringValue = doc.kind == .summary ? "结构摘要" : doc.note
        }
        if doc.kind == .html {
            detail.stringValue = source ? doc.note : "静态预览 · 已停用脚本与外部资源 · " + doc.note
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
            detail.stringValue = "本地转码中…"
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
        detail.stringValue = conversion == nil ? "本地媒体" : "本地转码预览，最多 10 分钟或 512 MiB"
        status = conversion == nil ? "media native" : "media converted"
    }
    func inspectForTest() {
        guard ProcessInfo.processInfo.environment["CRA_COMMAND_FILE"] != nil else { return }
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
