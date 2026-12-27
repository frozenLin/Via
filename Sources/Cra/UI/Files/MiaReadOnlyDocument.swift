import WebKit
import UniformTypeIdentifiers

/// All executable code comes from the bundle. The document is passed as a JSON string in a user script.
@MainActor
enum MiaReadOnlyDocument {
    private static func asset(_ name:String) -> String {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("mia/"+name) else { return "" }
        return (try? String(contentsOf:url, encoding:.utf8)) ?? ""
    }
    private static let dependencies = asset("markdown-it.min.js") + "\n;" + asset("highlight.min.js")
    private static let math = asset("katex.min.js") + "\n;" + asset("math.js")
    private static let fonts = asset("katex.min.css")
    private static let diagrams = "window.viaDiagramWorker = function() {\n" + asset("mermaid.min.js")
        + "\n};\n" + asset("diagrams.js")
    private static let script = asset("document.js")
    private static let css = asset("document.css")

    private struct Payload: Encodable {
        let text, language, mode, uiLanguage: String
        let ros: [[ViaROSInterface.Field]]?
    }

    static func view(_ doc:MiaDocument, source:Bool, file:URL,
                     ros: [[ViaROSInterface.Field]]?,
                     outline: @escaping (WKWebView, [[String]]) -> Void) -> WKWebView {
        if !source && doc.kind == .html { return ViaHTMLPreview(text: doc.text, chinese: L10n.language.hasPrefix("zh")) }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let images = LocalImageProvider(directory:file.deletingLastPathComponent())
        if !source && doc.kind == .markdown { images.outline = outline }
        config.setURLSchemeHandler(images, forURLScheme:"mia-image")
        let payload = Payload(text: doc.text, language: doc.language, mode: source ? "code" : String(describing: doc.kind),
                              uiLanguage: L10n.language, ros: source ? nil : ros)
        let encoded = (try? JSONEncoder().encode(payload)) ?? Data()
        let markdown = !source && doc.kind == .markdown
        func inject(_ code: String) {
            config.userContentController.addUserScript(WKUserScript(source: code, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        inject(dependencies)
        if markdown {
            inject(math)
            if doc.text.range(of: #"(?im)(?:\x60{3,}|~{3,})[ \t]*merm[ae]id\b"#, options: .regularExpression) != nil {
                inject(diagrams)
            }
        }
        let js = "\n;window.localDocument=" + String(decoding:encoded,as:UTF8.self) + ";\n" + script
        inject(js)
        let web = WKWebView(frame:.zero,configuration:config)
        web.navigationDelegate = images
        web.allowsLinkPreview = false
        web.loadHTMLString("""
        <!doctype html><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src mia-image: blob:; worker-src blob:; font-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <style>\(markdown ? fonts : "")\n\(css)</style><body><main></main></body>
        """,baseURL:nil)
        return web
    }
}

/// Only inline raster images within the document folder are readable. No HTTP, file scheme, SVG or directory escapes.
private final class LocalImageProvider: NSObject, WKURLSchemeHandler, WKNavigationDelegate {
    let directory: URL
    var outline: ((WKWebView, [[String]]) -> Void)?
    private var budget = 32 * 1024 * 1024
    init(directory: URL) { self.directory = directory.resolvingSymlinksInPath() }
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        do {
            guard let url = task.request.url, url.host == "local" else { throw URLError(.badURL) }
            guard let file = ViaDocumentLink.resolve(String(url.path.dropFirst()),under:directory),
                  ["png","jpg","jpeg","gif","webp","bmp","avif","heic"].contains(file.pathExtension.lowercased()),
                  let type = UTType(filenameExtension:file.pathExtension)?.preferredMIMEType else { throw URLError(.noPermissionsToReadFile) }
            let info = try file.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
            guard info.isRegularFile == true, let size = info.fileSize, size <= min(budget,8*1024*1024) else { throw URLError(.dataLengthExceedsMaximum) }
            let handle = try FileHandle(forReadingFrom:file)
            defer { try? handle.close() }
            let data = try handle.read(upToCount:size) ?? Data()
            budget -= data.count
            task.didReceive(URLResponse(url:url,mimeType:type,expectedContentLength:data.count,textEncodingName:nil))
            task.didReceive(data)
            task.didFinish()
        } catch { task.didFailWithError(error) }
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let outline else { return }
        let headings = """
        Array.from(document.querySelectorAll('main :is(h1,h2,h3,h4,h5,h6)')).slice(0,256)
          .map(h=>[h.tagName[1],(h.dataset.outline ?? h.textContent).trim().slice(0,96)])
        """
        webView.evaluateJavaScript(headings) { [weak webView] result, _ in
            if let webView, let rows = result as? [[String]] { outline(webView,rows) }
        }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.request.url?.scheme == "about" { decisionHandler(.allow); return }
        decisionHandler(.cancel)
        guard action.navigationType == .linkActivated, action.sourceFrame.isMainFrame,
              let url = action.request.url, url.scheme == "via-document", url.host == "local",
              let path = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{$0.name == "path"})?.value,
              let window = webView.window, window.attachedSheet == nil,
              let controller = window.windowController as? MainWindowController else { return }
        let space = controller.focusedSpaceID
        let prompt = NSAlert()
        guard let file = ViaDocumentLink.resolve(path,under:directory) else {
            prompt.messageText = L10n.via("Can’t open local link", "无法打开本地链接")
            prompt.informativeText = L10n.via("Only files in the current document’s folder can open here. Press ⌘O to choose another file.", "只支持当前文档目录内的普通文件。请用 ⌘O 手动选择其他文件。")
            prompt.beginSheetModal(for:window)
            return
        }
        prompt.messageText = L10n.via("Preview the linked file in a new tab?", "在新标签中预览关联文件？")
        prompt.informativeText = file.path
        prompt.addButton(withTitle:L10n.via("Open", "打开"))
        prompt.addButton(withTitle:L10n.via("Cancel", "取消"))
        prompt.beginSheetModal(for:window) { [weak webView, weak controller, weak self] response in
            guard response == .alertFirstButtonReturn, let self, let webView, let controller,
                  webView.window === window, controller.focusedSpaceID == space,
                  ViaDocumentLink.resolve(path,under:self.directory) == file else { return }
            controller.openLocalFiles([file])
        }
    }
}
