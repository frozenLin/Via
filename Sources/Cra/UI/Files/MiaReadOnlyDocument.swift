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
    private static let script = asset("document.js")
    private static let css = asset("document.css")

    static func view(_ doc:MiaDocument, source:Bool, file:URL) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let images = LocalImageProvider(directory:file.deletingLastPathComponent())
        config.setURLSchemeHandler(images, forURLScheme:"mia-image")
        let payload = ["text":doc.text, "language":doc.language, "mode":source ? "code" : String(describing:doc.kind)]
        let encoded = (try? JSONEncoder().encode(payload)) ?? Data()
        let js = dependencies + "\n;window.localDocument=" + String(decoding:encoded,as:UTF8.self) + ";\n" + script
        config.userContentController.addUserScript(WKUserScript(source:js,injectionTime:.atDocumentEnd,forMainFrameOnly:true))
        let web = WKWebView(frame:.zero,configuration:config)
        web.navigationDelegate = images
        web.allowsLinkPreview = false
        web.loadHTMLString("""
        <!doctype html><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src mia-image:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <style>\(css)</style><body><main></main></body>
        """,baseURL:nil)
        return web
    }
}

/// Only inline raster images within the document folder are readable. No HTTP, file scheme, SVG or directory escapes.
private final class LocalImageProvider: NSObject, WKURLSchemeHandler, WKNavigationDelegate {
    let directory: URL
    private var budget = 32 * 1024 * 1024
    init(directory: URL) { self.directory = directory.resolvingSymlinksInPath() }
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        do {
            guard let url = task.request.url, url.host == "local" else { throw URLError(.badURL) }
            let file = directory.appendingPathComponent(url.path).standardizedFileURL.resolvingSymlinksInPath()
            guard file.path.hasPrefix(directory.path+"/"), ["png","jpg","jpeg","gif","webp","bmp","avif","heic"].contains(file.pathExtension.lowercased()),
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
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.request.url?.scheme == "about" { decisionHandler(.allow); return }
        decisionHandler(.cancel)
    }
}
