@_spi(HybridWebUnsafe) import HybridWebRuntime
import HybridWebCore
import HybridWebTestSupport
import XCTest

/// How a popup's navigations are judged: refused first navigations, and a hybrid opener's trusted origins.
final class HybridWebPopupNavigationTests: PopupTestCase {
    /// A hybrid opener that trusts the local server, with `behavior` for untrusted main-frame navigations.
    private func hybridOpenerConfiguration(
        _ behavior: HybridWebUntrustedNavigationBehavior,
        sink: RecordingObservabilitySink
    ) throws -> HybridWebSessionConfiguration {
        let trustedOrigin = try XCTUnwrap(HybridWebOrigin(url: server.url("/")))
        let bridge = HybridWebBridgeConfiguration(accessRules: [HybridWebBridgeAccessRule(origin: .exact(trustedOrigin))])
        var configuration = HybridWebSessionConfiguration.hybrid(server.url("/opener"), bridge: bridge)
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        configuration.navigation.newWindowBehavior = .popup
        configuration.navigation.untrustedNavigationInHybridMode = behavior
        configuration.observability = sink
        return configuration
    }

    /// A second server: same host, another port, so another origin that the hybrid opener does not trust.
    private func startUntrustedServer() async throws -> LocalHTTPServer {
        let untrusted = LocalHTTPServer()
        untrusted.route("/page", response: .html("<title>other</title>"))
        try await untrusted.start()
        return untrusted
    }

    /// Opens an empty popup from the opener's page and sends it to `url`, the pattern for windows whose
    /// address is known only after an asynchronous step.
    private func openBlankPopup(from opener: HybridWebSession, navigatingTo url: URL) async throws {
        _ = try await opener.evaluateJavaScript("var w = window.open(); w.location = '\(url.absoluteString)'; true")
    }

    /// Polls `condition` every 20 ms until it holds, failing after `timeout` seconds (scaled).
    private func waitUntil(
        _ description: String,
        timeout: TimeInterval = 10,
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout * TestTimeouts.scale)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out waiting until \(description)")
                throw CancellationError()
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func containsUntrustedOriginDecision(
        _ sink: RecordingObservabilitySink,
        _ decision: HybridWebNavigationDecisionKind
    ) -> Bool {
        sink.events.contains { event in
            if case .navigationDecided(_, true, decision, .untrustedOrigin) = event { return true }
            return false
        }
    }

    // MARK: - Refused requests

    func testRefusedFirstNavigationClosesPopup() async throws {
        let sink = RecordingObservabilitySink()
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(popupConfiguration {
            $0.observability = sink
            $0.navigation.hostPolicies = [HybridWebNavigationPolicyClosure { $0.url?.path == "/child" ? .cancel : nil }]
        }, presenter: presenter)

        // `window.open` runs inside the click script, so the window decision is made before it returns.
        try await click("open", in: opener)

        // A synchronous rule refuses the window before any child exists.
        XCTAssertTrue(presenter.presented.isEmpty)
        XCTAssertTrue(presenter.dismissed.isEmpty)
        XCTAssertTrue(opener.popups.isEmpty)
        XCTAssertFalse(requestedPaths().contains("/child"))
        XCTAssertTrue(sink.events.contains { event in
            if case .navigationDecided(_, _, .cancel, .hostPolicy(index: 0)) = event { return true }
            return false
        })
        XCTAssertEqual(opener.state.url?.path, "/opener")
    }

    func testAsyncRefusedFirstNavigationClosesPopup() async throws {
        let sink = RecordingObservabilitySink()
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(popupConfiguration {
            $0.observability = sink
            $0.navigation.asyncHostPolicy = RefuseChildPolicy()
        }, presenter: presenter)

        try await click("open", in: opener)

        // An asynchronous rule cannot be awaited before WebKit needs the window, so the child opens and
        // is ended when its first navigation is refused, without showing a failure page.
        let popup = try await presenter.didPresent.value()
        let dismissed = try await presenter.didDismiss.value()
        XCTAssertTrue(dismissed === popup)
        XCTAssertEqual(presenter.dismissed.count, 1)
        XCTAssertEqual(popup.state.phase, .closed)
        XCTAssertTrue(opener.popups.isEmpty)
        XCTAssertFalse(requestedPaths().contains("/child"))
        XCTAssertTrue(sink.events.contains(.popup(.closedBeforeFirstNavigation)))
        XCTAssertEqual(opener.state.url?.path, "/opener")
    }

    func testSynchronousRuleRefusingBlankPopupsFirstPageClosesPopup() async throws {
        let sink = RecordingObservabilitySink()
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(popupConfiguration {
            $0.observability = sink
            $0.navigation.hostPolicies = [HybridWebNavigationPolicyClosure { $0.url?.path == "/child" ? .cancel : nil }]
        }, presenter: presenter)

        // The empty window is allowed; its first real page is refused by the popup's own rules.
        try await click("blank", in: opener)

        let popup = try await presenter.didPresent.value()
        let dismissed = try await presenter.didDismiss.value()
        XCTAssertTrue(dismissed === popup)
        XCTAssertEqual(popup.state.phase, .closed)
        XCTAssertTrue(opener.popups.isEmpty)
        XCTAssertFalse(requestedPaths().contains("/child"))
        XCTAssertTrue(sink.events.contains(.popup(.closedBeforeFirstNavigation)))
    }

    func testRefusedRedirectOfFirstNavigationClosesPopup() async throws {
        server.route("/redirect", response: .redirect(to: "/blocked"))
        server.route("/blocked", response: .html("<title>blocked</title>"))
        server.route("/redirect-opener", response: .html(#"""
        <button id="open" onclick="window.open('/redirect')">open</button>
        """#))
        let sink = RecordingObservabilitySink()
        let presenter = TestPopupPresenter()
        var configuration = popupConfiguration {
            $0.observability = sink
            $0.navigation.hostPolicies = [HybridWebNavigationPolicyClosure { $0.url?.path == "/blocked" ? .cancel : nil }]
        }
        configuration.content = .url(server.url("/redirect-opener"))
        let opener = try makeSession(configuration)
        opener.popupPresenter = presenter
        opener.load()
        try await opener.waitForState { $0.phase == .finished }

        // The first navigation is allowed, but its redirect is refused before anything committed.
        try await click("open", in: opener)

        let popup = try await presenter.didPresent.value()
        let dismissed = try await presenter.didDismiss.value()
        XCTAssertTrue(dismissed === popup)
        XCTAssertEqual(popup.state.phase, .closed)
        XCTAssertTrue(opener.popups.isEmpty)
        XCTAssertTrue(requestedPaths().contains("/redirect"))
        XCTAssertFalse(requestedPaths().contains("/blocked"))
        XCTAssertTrue(sink.events.contains(.popup(.closedBeforeFirstNavigation)))
    }

    func testRoutedFirstNavigationRoutesThenDismissesThenCloses() async throws {
        let presenter = TestPopupPresenter()
        let router = RecordingPopupRouter()
        router.onRoute = { [unowned router] session in
            // Captured when the route handler runs: nothing has been dismissed or closed yet.
            router.stateAtRoute = (presenter.dismissed.count, session.state.phase)
        }
        let opener = try await loadOpener(popupConfiguration {
            $0.navigation.hostPolicies = [HybridWebNavigationPolicyClosure { request in
                guard let url = request.url, url.path == "/child" else { return nil }
                return .route(url)
            }]
        }, presenter: presenter)
        opener.routeHandler = router

        try await click("blank", in: opener)

        let popup = try await presenter.didPresent.value()
        _ = try await presenter.didDismiss.value()
        XCTAssertEqual(router.routedURLs.map(\.path), ["/child"])
        XCTAssertTrue(router.routedFrom.first === popup, "the popup routes with the opener's handler")
        XCTAssertEqual(router.stateAtRoute?.dismissed, 0, "the route runs before the dismissal")
        XCTAssertNotEqual(router.stateAtRoute?.phase, .closed, "the route runs before the popup closes")
        XCTAssertEqual(presenter.phasesAtDismiss.count, 1)
        XCTAssertNotEqual(presenter.phasesAtDismiss.first, .closed, "the dismissal comes before the close")
        XCTAssertEqual(popup.state.phase, .closed)
        XCTAssertFalse(requestedPaths().contains("/child"))
    }

    // MARK: - Hybrid openers

    func testHybridOpenersUntrustedRuleEndsBlankPopupLeavingTrustedOrigins() async throws {
        let untrusted = try await startUntrustedServer()
        defer { untrusted.stop() }
        let sink = RecordingObservabilitySink()
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(try hybridOpenerConfiguration(.cancel, sink: sink), presenter: presenter)

        try await openBlankPopup(from: opener, navigatingTo: untrusted.url("/page"))

        let popup = try await presenter.didPresent.value()
        let dismissed = try await presenter.didDismiss.value()
        XCTAssertTrue(dismissed === popup)
        XCTAssertEqual(popup.configuration.mode.kind, .browser, "the popup still has no bridge")
        XCTAssertEqual(popup.state.phase, .closed)
        XCTAssertTrue(opener.popups.isEmpty)
        XCTAssertTrue(untrusted.receivedRequests.isEmpty, "nothing loads from the untrusted origin")
        XCTAssertTrue(containsUntrustedOriginDecision(sink, .cancel))
        XCTAssertTrue(sink.events.contains(.popup(.closedBeforeFirstNavigation)))
        XCTAssertEqual(opener.state.url?.path, "/opener")
    }

    func testHybridOpenersUntrustedRuleHandsOffBlankPopupLeavingTrustedOrigins() async throws {
        let untrusted = try await startUntrustedServer()
        defer { untrusted.stop() }
        let sink = RecordingObservabilitySink()
        let presenter = TestPopupPresenter()
        let urlOpener = FakeURLOpener()
        let opener = try await loadOpener(try hybridOpenerConfiguration(.openExternally, sink: sink), presenter: presenter)
        opener.externalURLOpener = urlOpener

        try await openBlankPopup(from: opener, navigatingTo: untrusted.url("/page"))

        let popup = try await presenter.didPresent.value()
        let openedURL = try await urlOpener.opened.value()
        _ = try await presenter.didDismiss.value()
        XCTAssertEqual(openedURL, untrusted.url("/page"))
        XCTAssertEqual(popup.state.phase, .closed)
        XCTAssertTrue(untrusted.receivedRequests.isEmpty)
        XCTAssertTrue(sink.events.contains(.popup(.closedBeforeFirstNavigation)))
    }

    func testHybridOpenersDefaultLetsBlankPopupLeaveTrustedOrigins() async throws {
        let untrusted = try await startUntrustedServer()
        defer { untrusted.stop() }
        let sink = RecordingObservabilitySink()
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(try hybridOpenerConfiguration(.allowWithoutBridge, sink: sink), presenter: presenter)

        try await openBlankPopup(from: opener, navigatingTo: untrusted.url("/page"))

        let popup = try await presenter.didPresent.value()
        try await popup.waitForState { $0.phase == .finished && $0.url?.port == untrusted.url("/").port }
        XCTAssertEqual(popup.state.url?.path, "/page")
        XCTAssertTrue(presenter.dismissed.isEmpty)
        XCTAssertFalse(containsUntrustedOriginDecision(sink, .cancel))
    }

    func testHybridOpenersUntrustedRuleKeepsPopupOnItsTrustedPage() async throws {
        let untrusted = try await startUntrustedServer()
        defer { untrusted.stop() }
        let sink = RecordingObservabilitySink()
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(try hybridOpenerConfiguration(.cancel, sink: sink), presenter: presenter)
        let popup = try await openPopup(from: opener, presenter: presenter)

        _ = try await popup.evaluateJavaScript("location.href = '\(untrusted.url("/page").absoluteString)'; true")

        try await waitUntil("the popup's navigation is refused") { self.containsUntrustedOriginDecision(sink, .cancel) }
        // Once the popup shows a page, a refusal leaves it open on that page.
        try await popup.waitForState { $0.phase == .finished }
        XCTAssertEqual(popup.state.url?.path, "/child")
        XCTAssertTrue(presenter.dismissed.isEmpty)
        XCTAssertTrue(opener.popups.first === popup)
        XCTAssertTrue(untrusted.receivedRequests.isEmpty)
    }
}

private struct RefuseChildPolicy: HybridWebAsyncNavigationPolicy {
    @MainActor
    func decision(for request: HybridWebNavigationRequest) async -> HybridWebNavigationDecision? {
        try? await Task.sleep(nanoseconds: 20_000_000)
        return request.url?.path == "/child" ? .cancel : nil
    }
}

@MainActor
private final class RecordingPopupRouter: HybridWebRouteHandling {
    private(set) var routedURLs: [URL] = []
    private(set) var routedFrom: [HybridWebSession] = []
    var onRoute: ((HybridWebSession) -> Void)?
    var stateAtRoute: (dismissed: Int, phase: HybridWebPhase)?

    func route(_ url: URL, from session: HybridWebSession) -> Bool {
        routedURLs.append(url)
        routedFrom.append(session)
        onRoute?(session)
        return true
    }
}
