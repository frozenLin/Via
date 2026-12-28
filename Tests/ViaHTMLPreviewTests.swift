import Network
import WebKit

/// Standalone, windowless WebKit check. Compile with UI/Files/ViaHTMLPreview.swift.
@main
enum ViaHTMLPreviewTests {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let tcp = NWParameters.tcp
        tcp.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: tcp)
        listener.newConnectionHandler = { _ in fatalError("A local HTML preview tried to connect") }
        listener.start(queue: .main)
        defer { listener.cancel() }
        for _ in 0..<100 where listener.port == nil { try await Task.sleep(for: .milliseconds(20)) }
        guard let port = listener.port else { fatalError("Missing test listener") }
        let local = "http://127.0.0.1:\(port)"
        let markup = """
        <!doctype html><html><head><title>Report</title>
        <meta http-equiv="refresh" content="0;url=\(local)/redirect">
        <link rel="stylesheet" href="\(local)/theme">
        <style>@import "\(local)/sheet"; .total { color: rgb(12, 34, 56); background-image: url(\(local)/bg) }</style>
        </head><body><h1 class="total">合计</h1>
        <table><tr><td colspan="2">31</td></tr></table><a href="\(local)">Reference</a>
        <img src="\(local)/photo"><img src="file:///sample.png">
        <form><input type="file"><button>Submit</button></form>
        <iframe src="\(local)/frame"></iframe><script>window.pageRan = true</script>
        <strong onclick="window.pageRan = true">OK</strong>
        </body></html>
        """
        func wait(_ web: WKWebView, until condition: String) async throws {
            for _ in 0..<150 {
                try await Task.sleep(for: .milliseconds(50))
                if try await web.evaluateJavaScript(condition) as? Bool == true { return }
            }
            fatalError("HTML preview timed out waiting for \(condition)")
        }
        func preview(_ html: String, chinese: Bool = false, interactive: Bool = false,
                     scrollPosition: Double? = nil) async throws -> ViaHTMLPreview {
            let web = ViaHTMLPreview(text: html, chinese: chinese, interactive: interactive, scrollPosition: scrollPosition)
            web.frame = NSRect(x: 0, y: 0, width: 800, height: 500)
            try await wait(web, until: "document.body?.dataset.ready === '1'")
            guard let url = web.url, !url.isFileURL, let scheme = url.scheme,
                  web.configuration.urlSchemeHandler(forURLScheme: scheme) != nil else {
                fatalError("Expected an in-memory document")
            }
            precondition(!web.configuration.websiteDataStore.isPersistent)
            return web
        }
        let web = try await preview(markup)
        let initialURL = web.url
        precondition(!web.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        try await Task.sleep(for: .milliseconds(400))
        let result = try await web.evaluateJavaScript("""
            document.querySelector('strong')?.click();
            document.body.dataset.ready === '1' && document.querySelector('h1')?.textContent === '合计' &&
            getComputedStyle(document.querySelector('h1')).color === 'rgb(12, 34, 56)' &&
            document.querySelector('td')?.colSpan === 2 && document.body.innerText.includes('Reference') &&
            document.body.innerText.includes('2 MiB') &&
            !window.pageRan && !document.querySelector('[href],[src],[onclick],script,iframe,link,form,input,button')
            """)
        precondition(result as? Bool == true && web.url == initialURL)
        var messages = Set<String>()
        for chinese in [false, true] {
            let dynamic = try await preview("<style>body{display:none}</style> <script>window.pageRan = true</script>", chinese: chinese)
            let fallback = try await dynamic.evaluateJavaScript("!window.pageRan && document.body.innerText")
            guard let message = fallback as? String, !message.isEmpty else { fatalError("Missing static fallback") }
            messages.insert(message)
        }
        precondition(messages.count == 2)
        print("PASS static layout, inline styles, tables, localized fallback and inert external content")

        let sections = """
        <nav><a href="#chart">Figure</a><a href="#%E5%9B%BE%202">Next</a></nav>
        <div style="height:1200px"></div><section id="chart">One</section>
        <div style="height:1200px"></div><section id="图 2">Two</section>
        """
        func checkLinks(_ view: ViaHTMLPreview) async throws {
            try await view.evaluateJavaScript("document.links[0].click()")
            try await wait(view, until: "location.hash === '#chart' && scrollY > 0")
            try await view.evaluateJavaScript("document.links[1].click()")
            try await wait(view, until: "decodeURIComponent(location.hash) === '#图 2' && scrollY > 1500")
            precondition(view.canGoBack)
            view.goBack()
            try await wait(view, until: "location.hash === '#chart'")
            precondition(view.canGoForward)
            view.goForward()
            try await wait(view, until: "decodeURIComponent(location.hash) === '#图 2'")
        }
        let restored = try await preview(sections, scrollPosition: 600)
        try await wait(restored, until: "scrollY === 600")
        try await checkLinks(restored)
        let page = try await preview("""
        <!doctype html><html lang="en"><body class="diagram">
        <button id="draw" onclick="paint()">Draw</button><input type="range" value="7">
        <canvas width="2" height="2"></canvas><svg><circle r="1"/></svg>
        \(sections)
        <form action="\(local)/submit"><button>Send</button></form>
        <img src="\(local)/image"><script src="\(local)/script"></script>
        <iframe src="\(local)/frame"></iframe><a id="away" href="\(local)/outside">Link</a>
        <script>
        const ctx = document.querySelector('canvas').getContext('2d');
        function paint() {
            ctx.fillStyle = 'red';
            ctx.fillRect(0, 0, 2, 2);
            document.querySelector('circle').setAttribute('r', document.querySelector('input').value);
        }
        window.denied = 0;
        for (const url of ['\(local)/fetch', 'file:///sample.png']) fetch(url).catch(() => denied++);
        document.body.dataset.ready = '1';
        </script></body></html>
        """, interactive: true)
        precondition(!page.configuration.preferences.javaScriptCanOpenWindowsAutomatically)
        try await wait(page, until: "window.denied === 2")
        let drawn = try await page.evaluateJavaScript("""
            document.getElementById('draw').click();
            document.documentElement.lang === 'en' && document.body.className === 'diagram' &&
            document.querySelector('circle').r.baseVal.value === 7 &&
            document.querySelector('canvas').getContext('2d').getImageData(0, 0, 1, 1).data.join() === '255,0,0,255'
            """)
        precondition(drawn as? Bool == true)
        print("PASS inline script, button handler, slider, SVG and Canvas pixels")

        try await checkLinks(page)
        print("PASS static and interactive fragment scroll, percent-encoded Unicode, back and forward")

        let before = page.url
        let blocked = try await page.evaluateJavaScript("""
            document.forms[0].requestSubmit();
            document.getElementById('away').click();
            window.open('\(local)/popup') === null && self.origin === 'null' &&
            !window.RTCPeerConnection && !window.webkitRTCPeerConnection
            """)
        try await Task.sleep(for: .milliseconds(400))
        precondition(blocked as? Bool == true && page.url == before)
        print("PASS isolated origin, blocked external resources, requests, links, form submission and popup")
    }
}
