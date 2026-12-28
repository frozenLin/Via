import WebKit

/// Serves a single in-memory response. There is no mapping from a URL to the filesystem.
@MainActor
private final class HTMLResponse: NSObject, WKURLSchemeHandler {
    static let url = URL(string: "via-html://preview/")!
    private var bytes: Data?
    private let interactive: Bool

    init(_ text: String, interactive: Bool) {
        bytes = Data(text.utf8)
        self.interactive = interactive
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        // A response header enforces the sandbox before the parser sees even the first script.
        let permissions = interactive ? "sandbox allow-scripts; script-src 'unsafe-inline'" : "sandbox allow-scripts; script-src 'none'"
        let headers = [
            "Content-Type": "text/html; charset=utf-8",
            "Cache-Control": "no-store",
            "X-DNS-Prefetch-Control": "off",
            "Content-Security-Policy": permissions + "; default-src 'none'; base-uri 'none'; form-action 'none'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:"
        ]
        guard let data = bytes, task.request.url == Self.url, task.request.httpMethod == "GET",
              let response = HTTPURLResponse(url: Self.url, statusCode: 200, httpVersion: nil, headerFields: headers) else {
            task.didFailWithError(URLError(.unsupportedURL))
            return
        }
        bytes = nil
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

/// Each preview has its own ephemeral store. No file URL, profile, directory grant or native bridge.
@MainActor
final class ViaHTMLPreview: WKWebView, WKNavigationDelegate, WKUIDelegate {
    private let documentURL = HTMLResponse.url
    private var input: String?
    private var starting = true
    private var scrollPosition: Double?

    init(text: String, chinese: Bool = false, interactive: Bool = false, scrollPosition: Double? = nil) {
        self.scrollPosition = scrollPosition
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = interactive
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.allowsAirPlayForMediaPlayback = false
        if interactive {
            // WebRTC transports are not governed by connect-src. A local preview needs no peers.
            let script = """
                for (const key of ['RTCPeerConnection', 'webkitRTCPeerConnection'])
                    Object.defineProperty(globalThis, key, { value: undefined, configurable: false, writable: false });
                """
            config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            // Only a dirty flag crosses the sleep check. No text or form values are copied.
            let changes = """
                document.addEventListener('input', event => {
                    const el = event.target;
                    if (event.isTrusted && (el.isContentEditable || el.matches('textarea') ||
                        (el.matches('input') && !['range', 'radio', 'checkbox', 'button'].includes(el.type))))
                        globalThis.viaEdited = true;
                }, true);
                """
            config.userContentController.addUserScript(WKUserScript(source: changes, injectionTime: .atDocumentStart,
                                                                     forMainFrameOnly: true, in: .defaultClient))
        } else {
            input = text
        }
        // A partial document is only ever passed to the inert layout renderer.
        let fallback = chinese ? "仅显示前 2 MiB 的静态内容，已停用脚本。" : "Static preview of the first 2 MiB. Scripts are disabled."
        let shell = "<!doctype html><meta charset=utf-8><body>" + fallback + "</body>"
        config.setURLSchemeHandler(HTMLResponse(interactive ? text : shell, interactive: interactive),
                                   forURLScheme: documentURL.scheme!)
        super.init(frame: .zero, configuration: config)
        navigationDelegate = self
        uiDelegate = self
        allowsLinkPreview = false
        load(URLRequest(url: documentURL))
    }

    required init?(coder: NSCoder) { fatalError() }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame == true, !action.shouldPerformDownload,
              let url = action.request.url else { return decisionHandler(.cancel) }
        let original = url == documentURL && (starting || action.navigationType == .backForward)
        let fragment = url.absoluteString.hasPrefix(documentURL.absoluteString + "#")
        if original { starting = false }
        decisionHandler(original || fragment ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor ([URL]?) -> Void) { completionHandler(nil) }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) { decisionHandler(.deny) }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let input {
            self.input = nil
            callAsyncJavaScript(Self.render, arguments: ["markup": input], in: nil, in: .defaultClient, completionHandler: nil)
        }
        if let y = scrollPosition {
            scrollPosition = nil
            callAsyncJavaScript("window.scrollTo({top:y,behavior:'instant'})", arguments: ["y":y],
                                in: nil, in: .defaultClient, completionHandler: nil)
        }
    }

    /// Template content stays inert. Build new layout nodes without adopting any of the original elements.
    /// Inline styling is preserved, with the host document's CSP blocking CSS imports and external resources.
    private static let render = """
        const template = document.createElement('template');
        template.innerHTML = markup;
        const tags = new Set(('a abbr address article aside b bdi bdo blockquote br caption cite code col colgroup ' +
            'dd del details dfn div dl dt em figcaption figure footer h1 h2 h3 h4 h5 h6 header hgroup hr i img ins ' +
            'kbd li main mark nav ol p pre q rp rt ruby s samp section small span strong style sub summary sup ' +
            'table tbody td tfoot th thead time tr u ul var wbr').split(' '));
        const omit = new Set('button embed frame iframe input link meta object script select template textarea title'.split(' '));
        const attrs = ['alt','class','colspan','dir','height','hidden','id','lang','open','rowspan','start','style','title','width'];
        let budget = 50000, visible = false;
        function copy(from, into, depth) {
            if (depth > 96) return;
            for (const node of from.childNodes) {
                if (--budget < 0) break;
                if (node.nodeType === Node.TEXT_NODE) {
                    if (into.localName !== 'style' && node.data.trim()) visible = true;
                    into.append(node.data);
                    continue;
                }
                const tag = node.localName;
                if (node.namespaceURI !== 'http://www.w3.org/1999/xhtml' || omit.has(tag)) continue;
                if (!tags.has(tag)) { copy(node, into, depth + 1); continue; }
                const el = document.createElement(tag);
                for (const name of attrs) if (node.hasAttribute(name)) el.setAttribute(name, node.getAttribute(name));
                if (tag === 'a') {
                    const href = (node.getAttribute('href') || '').trim();
                    if (href.startsWith('#')) el.setAttribute('href', href);
                    if (!el.id && node.name) el.id = node.name;
                }
                if (tag === 'img') {
                    const src = node.getAttribute('src') || '';
                    if (/^data:image[/](?:png|jpeg|gif|webp|avif);base64,/i.test(src)) el.src = src;
                    if (el.hasAttribute('src') || el.alt) visible = true;
                } else {
                    copy(node, el, depth + 1);
                }
                into.append(el);
            }
        }
        const page = document.createDocumentFragment();
        copy(template.content, page, 0);
        if (visible) document.body.append(page);
        document.body.dataset.ready = '1';
        """
}
