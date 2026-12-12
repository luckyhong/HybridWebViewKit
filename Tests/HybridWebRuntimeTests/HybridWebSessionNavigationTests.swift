@_spi(HybridWebUnsafe) import HybridWebRuntime
import HybridWebCore
import HybridWebTestSupport
import XCTest

final class HybridWebSessionNavigationTests: RuntimeTestCase {
    private let links = """
    <a id="blank" target="_blank" href="/next">blank</a>
    <a id="tel" href="tel:10086">tel</a>
    <a id="pay" href="/pay?order=1">pay</a>
    <a id="store" href="itms-apps://apps.apple.com/app/id1">store</a>
    <a id="file" href="/file.txt">file</a>
    <a id="route" href="/route-me">route</a>
    """

    override func setUp() async throws {
        try await super.setUp()
        server.route("/start", response: .html(links))
        server.route("/next", response: .html("<title>Next</title>"))
        server.route("/pay", response: .html("<title>Pay</title>"))
        server.route("/file.txt", response: .attachment(Data("hello".utf8), fileName: "file.txt", mimeType: "text/plain"))
    }

    private func loadStart(_ configure: (inout HybridWebSessionConfiguration) -> Void = { _ in }) async throws -> HybridWebSession {
        var configuration = browserConfiguration("/start")
        configure(&configuration)
        let session = try makeSession(configuration)
        session.load()
        try await session.waitForFinish()
        return session
    }

    func testTargetBlankLoadsInCurrentView() async throws {
        let session = try await loadStart()
        try await click("blank", in: session)
        let state = try await session.waitForState { $0.phase == .finished && $0.url?.path == "/next" }
        XCTAssertTrue(state.canGoBack)
    }

    func testTargetBlankCanBeIgnored() async throws {
        let session = try await loadStart { $0.navigation.newWindowBehavior = .ignore }
        try await click("blank", in: session)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(session.state.url?.path, "/start")
        XCTAssertFalse(requestedPaths().contains("/next"))
    }

    func testWindowOpenRunsThePolicyChain() async throws {
        let session = try await loadStart {
            $0.navigation.hostPolicies = [HybridWebNavigationPolicyClosure { $0.url?.path == "/pay" ? .cancel : nil }]
        }
        session.webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        _ = try await session.evaluateJavaScript("window.open('/pay'); true")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(requestedPaths().contains("/pay"))
        _ = try await session.evaluateJavaScript("window.open('/next'); true")
        try await session.waitForState { $0.phase == .finished && $0.url?.path == "/next" }
    }

    func testExternalSchemeIsHandedToOpener() async throws {
        let opener = FakeURLOpener()
        let session = try await loadStart { $0.navigation.allowedExternalSchemes = ["tel"] }
        session.externalURLOpener = opener
        try await click("tel", in: session)
        let url = try await opener.opened.value()
        XCTAssertEqual(url.absoluteString, "tel:10086")
        XCTAssertEqual(session.state.url?.path, "/start")
    }

    func testUnknownSchemeIsCancelledWithoutOpening() async throws {
        let opener = FakeURLOpener()
        let session = try await loadStart()
        session.externalURLOpener = opener
        try await click("store", in: session)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(opener.openedURLs.isEmpty)
        XCTAssertEqual(session.state.phase, .finished)
    }

    func testHostPolicyCancelsPaymentLinks() async throws {
        let sink = RecordingObservabilitySink()
        let session = try await loadStart {
            $0.observability = sink
            $0.navigation.hostPolicies = [HybridWebNavigationPolicyClosure { $0.url?.path == "/pay" ? .cancel : nil }]
        }
        try await click("pay", in: session)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(requestedPaths().contains("/pay"))
        XCTAssertEqual(session.state.phase, .finished)
        XCTAssertEqual(session.state.url?.path, "/start")

        let decision = sink.events.compactMap { event -> (String, HybridWebNavigationRule)? in
            if case .navigationDecided(let url, _, .cancel, let rule) = event { return (url.description, rule) }
            return nil
        }.first
        // The query (`order=1`) never reaches diagnostics.
        XCTAssertEqual(decision?.0, server.url("/pay").absoluteString)
        XCTAssertEqual(decision?.1, .hostPolicy(index: 0))
    }

    func testAsyncHostPolicyRoutesToHost() async throws {
        let router = FakeRouter()
        let session = try await loadStart { $0.navigation.asyncHostPolicy = RouteMePolicy() }
        session.routeHandler = router
        try await click("route", in: session)
        let url = try await router.routed.value()
        XCTAssertEqual(url.path, "/route-me")
        XCTAssertEqual(session.state.url?.path, "/start")
    }

    func testAttachmentIsCancelledWhenDownloadsAreDisabled() async throws {
        let session = try await loadStart()
        try await click("file", in: session)
        // See `testAttachmentDownloadsToHandler` for the iOS 27 simulator delay.
        try await session.waitForState(timeout: 40) { $0.phase == .finished && $0.url?.path == "/start" }
        let path = try await session.evaluateJavaScript("location.pathname")
        XCTAssertEqual(path, "/start")
    }

    func testAttachmentDownloadsToHandler() async throws {
        let handler = FakeDownloadHandler()
        let session = try await loadStart { $0.downloads = HybridWebDownloadPolicy(isEnabled: true) }
        session.downloadHandler = handler
        try await click("file", in: session)
        // On the iOS 27 simulator WebKit hands attachment responses to the delegate only after about
        // 15 seconds, independently of body size, MIME type and fraud warnings; iOS 18 and 26 take
        // well under a second. Allow for it here; real devices are checked in manual QA.
        let fileURL = try await handler.finished.value(timeout: 40)
        XCTAssertEqual(fileURL.lastPathComponent, "file.txt")
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "hello")
        try await session.waitForState { $0.phase == .finished }
        let path = try await session.evaluateJavaScript("location.pathname")
        XCTAssertEqual(path, "/start")
    }

    func testBackAndForward() async throws {
        let session = try await loadStart()
        try await click("blank", in: session)
        try await session.waitForState { $0.phase == .finished && $0.url?.path == "/next" }
        session.goBack()
        let back = try await session.waitForState { $0.phase == .finished && $0.url?.path == "/start" }
        XCTAssertTrue(back.canGoForward)
        session.goForward()
        try await session.waitForState { $0.phase == .finished && $0.url?.path == "/next" }
    }
}

@MainActor
private final class FakeRouter: HybridWebRouteHandling {
    let routed = TestSignal<URL>()

    func route(_ url: URL, from session: HybridWebSession) -> Bool {
        routed.send(url)
        return true
    }
}

private struct RouteMePolicy: HybridWebAsyncNavigationPolicy {
    @MainActor
    func decision(for request: HybridWebNavigationRequest) async -> HybridWebNavigationDecision? {
        try? await Task.sleep(nanoseconds: 50_000_000)
        guard let url = request.url, url.path == "/route-me" else { return nil }
        return .route(url)
    }
}
