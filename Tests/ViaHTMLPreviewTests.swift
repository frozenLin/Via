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
        func preview(_ html: String, chinese: Bool = false) async throws -> ViaHTMLPreview {
            let web = ViaHTMLPreview(text: html, chinese: chinese)
            for _ in 0..<150 {
                try await Task.sleep(for: .milliseconds(50))
                if try await web.evaluateJavaScript("document.body?.dataset.ready === '1'") as? Bool == true { return web }
            }
            fatalError("HTML preview timed out")
        }
        let web = try await preview(markup)
        precondition(!web.configuration.websiteDataStore.isPersistent)
        precondition(!web.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        try await Task.sleep(for: .milliseconds(400))
        let result = try await web.evaluateJavaScript("""
            document.querySelector('strong')?.click();
            document.body.dataset.ready === '1' && document.querySelector('h1')?.textContent === '合计' &&
            getComputedStyle(document.querySelector('h1')).color === 'rgb(12, 34, 56)' &&
            document.querySelector('td')?.colSpan === 2 && document.body.innerText.includes('Reference') &&
            !window.pageRan && !document.querySelector('[href],[src],[onclick],script,iframe,link,form,input,button')
            """)
        precondition(result as? Bool == true && web.url?.absoluteString == "about:blank")
        for chinese in [false, true] {
            let dynamic = try await preview("<style>body{display:none}</style> <script>window.pageRan = true</script>", chinese: chinese)
            let fallback = try await dynamic.evaluateJavaScript("!window.pageRan && document.body.innerText")
            precondition((fallback as? String)?.contains(chinese ? "源码" : "Source") == true)
        }
        print("PASS local HTML layout, inline CSS and table rendering, inert links, scripts, forms and network")
    }
}
