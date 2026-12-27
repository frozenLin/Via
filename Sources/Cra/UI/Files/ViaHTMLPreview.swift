import WebKit

/// Never give WebKit a file URL, a directory grant, a scheme handler or the original page to navigate to.
/// Only the app's isolated script runs. The document is a string argument, never part of the script.
@MainActor
final class ViaHTMLPreview: WKWebView, WKNavigationDelegate {
    private var input: String?

    init(text: String, chinese: Bool = false) {
        input = text
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        super.init(frame: .zero, configuration: config)
        navigationDelegate = self
        allowsLinkPreview = false
        let fallback = chinese ? "没有可静态预览的内容，请切换到源码。" : "No static content to preview. Select Source to view the HTML."
        loadHTMLString("""
            <!doctype html><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'">
            <body>\(fallback)</body>
            """, baseURL: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let initial = input != nil && action.targetFrame?.isMainFrame == true && action.request.url?.absoluteString == "about:blank"
        decisionHandler(initial ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let input else { return }
        self.input = nil
        callAsyncJavaScript(Self.render, arguments: ["markup": input], in: nil, in: .defaultClient, completionHandler: nil)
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
        if (visible) document.body.replaceChildren(page);
        document.body.dataset.ready = '1';
        """
}
