import HybridWebCore
import HybridWebRuntime
import HybridWebTestSupport
@testable import HybridWebUI
import XCTest

@MainActor
final class HybridWebViewTests: XCTestCase {
    private var window: UIWindow!

    override func setUp() async throws {
        try await super.setUp()
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
        try await super.tearDown()
    }

    private func document(height: Int) -> String {
        "<!doctype html><style>html,body{margin:0;padding:0}</style><div style=\"height:\(height)px\">content</div>"
    }

    private func embed(_ view: HybridWebView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        let container = window.rootViewController!.view!
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        container.layoutIfNeeded()
    }

    private func waitForHeight(_ view: HybridWebView, _ expected: CGFloat) async throws {
        let signal = TestSignal<CGFloat>()
        view.onContentHeightChange = { height in
            if height == expected { signal.send(height) }
        }
        if view.contentHeight == expected { return }
        _ = try await signal.value(timeout: 15)
    }

    func testSelfSizingWithResizeObserverTracksDocumentHeight() async throws {
        let session = try HybridWebSession(configuration: .localDocument(html: document(height: 1234)))
        let view = HybridWebView(session: session, layoutMode: .selfSizing(.resizeObserver))
        embed(view)
        session.load()
        try await waitForHeight(view, 1234)
        XCTAssertEqual(view.intrinsicContentSize.height, 1234)
        XCTAssertFalse(session.webView.scrollView.isScrollEnabled)
        session.close()
    }

    func testResizeObserverReportsLaterChanges() async throws {
        var configuration = HybridWebSessionConfiguration.localDocument(html: document(height: 300))
        configuration.mode = .localDocument(HybridWebLocalDocumentOptions(allowsContentJavaScript: true))
        let session = try HybridWebSession(configuration: configuration)
        let view = HybridWebView(session: session, layoutMode: .selfSizing(.resizeObserver))
        embed(view)
        session.load()
        try await waitForHeight(view, 300)
        _ = try await session.webView.evaluateJavaScript("document.querySelector('div').style.height = '500px'")
        try await waitForHeight(view, 500)
        // Shrinking below the current viewport must be reported too.
        _ = try await session.webView.evaluateJavaScript("document.querySelector('div').style.height = '120px'")
        try await waitForHeight(view, 120)
        session.close()
    }

    func testSelfSizingAfterLoad() async throws {
        let session = try HybridWebSession(configuration: .localDocument(html: document(height: 777)))
        let view = HybridWebView(session: session, layoutMode: .selfSizing(.documentHeightAfterLoad))
        embed(view)
        session.load()
        try await waitForHeight(view, 777)
        session.close()
    }

    func testFillModeHasNoIntrinsicHeightAndScrolls() throws {
        let session = try HybridWebSession(configuration: .localDocument(html: "<p>x</p>"))
        let view = HybridWebView(session: session)
        XCTAssertEqual(view.intrinsicContentSize.height, UIView.noIntrinsicMetric)
        XCTAssertTrue(session.webView.scrollView.isScrollEnabled)
        view.scrollBehavior = .scrollable(bounces: false)
        XCTAssertFalse(session.webView.scrollView.bounces)
        view.scrollBehavior = .disabled
        XCTAssertFalse(session.webView.scrollView.isScrollEnabled)
        view.isTransparent = true
        XCTAssertFalse(session.webView.isOpaque)
        view.isRefreshControlEnabled = true
        XCTAssertNotNil(session.webView.scrollView.refreshControl)
        session.close()
    }

    func testReplacingSessionForCellReuse() async throws {
        let first = try HybridWebSession(configuration: .localDocument(html: document(height: 100)))
        let second = try HybridWebSession(configuration: .localDocument(html: document(height: 200)))
        let view = HybridWebView(session: first, layoutMode: .selfSizing(.resizeObserver))
        embed(view)
        first.load()
        try await waitForHeight(view, 100)

        view.session = second
        XCTAssertEqual(first.state.phase, .closed)
        XCTAssertNil(first.webView.superview)
        XCTAssertTrue(second.webView.superview === view)
        second.load()
        try await waitForHeight(view, 200)

        let third = try HybridWebSession(configuration: .localDocument(html: document(height: 300)))
        view.closesReplacedSession = false
        view.session = third
        XCTAssertNotEqual(second.state.phase, .closed)
        // The replaced session stays alive; its height reports must not reach the view any more.
        var reported: [CGFloat] = []
        view.onContentHeightChange = { reported.append($0) }
        _ = try await second.webView.evaluateJavaScript("document.querySelector('div').style.height = '640px'")
        third.load()
        try await waitForHeight(view, 300)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(reported.contains(640))
        XCTAssertEqual(view.contentHeight, 300)
        second.close()
        third.close()
    }

    func testTransparentViewIsClearWithoutSession() throws {
        let view = HybridWebView(layoutMode: .selfSizing(.contentSize))
        XCTAssertEqual(view.backgroundColor, .systemBackground)
        view.isTransparent = true
        XCTAssertEqual(view.backgroundColor, .clear, "Before any session is attached")
        let session = try HybridWebSession(configuration: .localDocument(html: "<p>x</p>"))
        view.session = session
        XCTAssertFalse(session.webView.isOpaque)
        view.session = nil
        XCTAssertEqual(view.backgroundColor, .clear, "After the session is removed")
    }

    /// Below a page shorter than the view, for example over the home indicator in a sheet, the web view
    /// shows the color behind the page. WebKit derives it from the page's background, so an opaque view
    /// must not paint its own color there.
    func testAreaBehindAShortPageTakesThePageBackground() async throws {
        let html = "<!doctype html><style>html{background:rgb(255,0,0)}</style><p>short</p>"
        let session = try HybridWebSession(configuration: .localDocument(html: html))
        let view = HybridWebView(session: session)
        embed(view)
        view.heightAnchor.constraint(equalToConstant: 600).isActive = true
        window.rootViewController!.view.layoutIfNeeded()
        session.load()
        try await session.waitForFinish()
        let scrollView = session.webView.scrollView
        try await waitUntil("the area behind the page is the page's red") { isRed(scrollView.backgroundColor) }

        view.isTransparent = true
        XCTAssertEqual(scrollView.backgroundColor, .clear)
        view.isTransparent = false
        try await waitUntil("the page's red is back after transparency ends") { isRed(scrollView.backgroundColor) }
        session.close()
    }

    private func isRed(_ color: UIColor?) -> Bool {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard let color, color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return false }
        return red > 0.99 && green < 0.01 && blue < 0.01 && alpha > 0.99
    }

    /// Polls `condition` until it holds, failing after `timeout` seconds times the timeout scale.
    private func waitUntil(_ description: String, timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout * TestTimeouts.scale)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out waiting until \(description)")
                throw CancellationError()
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testUnloadAndRestoreContent() async throws {
        let session = try HybridWebSession(configuration: .localDocument(html: "<title>Doc</title><p>x</p>"))
        let view = HybridWebView(session: session)
        embed(view)
        session.load()
        try await session.waitForFinish()
        view.unloadContentKeepingSource()
        XCTAssertTrue(session.isContentUnloaded)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(session.state.phase, .idle)
        view.restoreContentIfNeeded()
        try await session.waitForState { $0.phase == .finished && $0.pageTitle == "Doc" }
        XCTAssertFalse(session.isContentUnloaded)
        session.close()
    }
}
