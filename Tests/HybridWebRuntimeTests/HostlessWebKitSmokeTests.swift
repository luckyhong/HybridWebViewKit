import HybridWebTestSupport
import WebKit
import XCTest

/// Proves that WKWebView works inside a host-less simulator test process.
///
/// Every runtime integration test depends on this: if WebKit could not load pages here,
/// package tests would need an application host instead. The web view is shown in a window like the
/// other integration tests' (see ``VisibleWebViewHost``).
@MainActor
final class HostlessWebKitSmokeTests: XCTestCase {
    func testWebViewLoadsPageFromLocalServer() async throws {
        let server = LocalHTTPServer()
        server.route("/index.html", response: .html("<html><head><title>Smoke</title></head><body>ok</body></html>"))
        try await server.start()
        defer { server.stop() }

        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let host = VisibleWebViewHost()
        host.show(webView)
        defer { host.removeAll() }
        let delegate = NavigationRecorder()
        webView.navigationDelegate = delegate

        webView.load(URLRequest(url: server.url("/index.html")))
        try await delegate.waitForFinish(timeout: 15)

        // `WKWebView.title` may still be empty when `didFinish` fires (observed on iOS 27), so the runtime
        // must observe the title via KVO. Here the document itself is the source of truth.
        let title = try await webView.evaluateJavaScript("document.title") as? String
        XCTAssertEqual(title, "Smoke")
        let text = try await webView.evaluateJavaScript("document.body.innerText") as? String
        XCTAssertEqual(text, "ok")
        XCTAssertEqual(server.receivedRequests.map(\.path), ["/index.html"])
    }
}

/// Records navigation completion for the smoke test.
@MainActor
private final class NavigationRecorder: NSObject, WKNavigationDelegate {
    private let finished = TestSignal<Void>()

    func waitForFinish(timeout: TimeInterval) async throws {
        try await finished.value(timeout: timeout)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finished.send()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finished.fail(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finished.fail(error)
    }
}
