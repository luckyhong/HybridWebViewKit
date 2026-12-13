@_spi(HybridWebUnsafe) import HybridWebRuntime
import HybridWebCore
import HybridWebTestSupport
import XCTest

final class HybridWebPopupTests: RuntimeTestCase {
    private let openerPage = """
    <title>opener</title>
    <button id="open" onclick="window.open('/child')">open</button>
    <button id="blank" onclick="var w = window.open(); w.location = '/child'">blank</button>
    <a id="link" href="/child" target="_blank">link</a>
    <script>window.addEventListener('message', function (event) { document.title = event.data; });</script>
    """

    private let childPage = """
    <title>child</title>
    <script>window.opener && window.opener.postMessage('hi', '*')</script>
    <button id="close" onclick="window.close()">close</button>
    """

    override func setUp() async throws {
        try await super.setUp()
        server.route("/opener", response: .html(openerPage))
        server.route("/child", response: .html(childPage))
    }

    private func popupConfiguration(
        _ configure: (inout HybridWebSessionConfiguration) -> Void = { _ in }
    ) -> HybridWebSessionConfiguration {
        var configuration = browserConfiguration("/opener")
        configuration.navigation.newWindowBehavior = .popup
        configure(&configuration)
        return configuration
    }

    private func loadOpener(
        _ configuration: HybridWebSessionConfiguration,
        presenter: TestPopupPresenter?
    ) async throws -> HybridWebSession {
        let session = try makeSession(configuration)
        session.popupPresenter = presenter
        session.load()
        try await session.waitForState { $0.phase == .finished && $0.url?.path == "/opener" }
        return session
    }

    /// Opens a popup from the opener page and waits until it shows `/child`.
    private func openPopup(
        from opener: HybridWebSession,
        presenter: TestPopupPresenter,
        button: String = "open"
    ) async throws -> HybridWebSession {
        try await click(button, in: opener)
        let popup = try await presenter.didPresent.value()
        try await popup.waitForState { $0.phase == .finished && $0.url?.path == "/child" }
        return popup
    }

    // MARK: - Opening

    func testPopupOpensChildSession() async throws {
        let sink = RecordingObservabilitySink()
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(popupConfiguration { $0.observability = sink }, presenter: presenter)

        let popup = try await openPopup(from: opener, presenter: presenter)

        XCTAssertEqual(presenter.presented.count, 1)
        XCTAssertEqual(presenter.openerIDs, [opener.id])
        XCTAssertTrue(popup.isPopup)
        XCTAssertTrue(popup.opener === opener)
        XCTAssertFalse(opener.isPopup)
        XCTAssertNil(opener.opener)
        XCTAssertEqual(opener.popups.count, 1)
        XCTAssertTrue(opener.popups.first === popup)
        XCTAssertEqual(popup.configuration.mode.kind, .browser)
        XCTAssertEqual(popup.configuration.navigation.newWindowBehavior, .loadInCurrentView)
        XCTAssertEqual(popup.state.url?.path, "/child")
        XCTAssertEqual(opener.state.url?.path, "/opener", "the opener keeps its page")
        // `window.opener.postMessage` reaches the opener's page.
        try await opener.waitForState { $0.pageTitle == "hi" }
        XCTAssertTrue(sink.events.contains(.popup(.opened)))
    }

    func testPopupInheritsHostServices() async throws {
        let presenter = TestPopupPresenter()
        let dialogs = FakeDialogPresenter()
        let downloads = FakeDownloadHandler()
        let router = PopupTestRouter()
        let urlOpener = FakeURLOpener()
        let authentication = PopupTestAuthenticationHandler()
        let opener = try await loadOpener(popupConfiguration(), presenter: presenter)
        opener.dialogPresenter = dialogs
        opener.downloadHandler = downloads
        opener.routeHandler = router
        opener.externalURLOpener = urlOpener
        opener.authenticationHandler = authentication

        let popup = try await openPopup(from: opener, presenter: presenter)

        XCTAssertTrue(popup.dialogPresenter === dialogs)
        XCTAssertTrue(popup.downloadHandler === downloads)
        XCTAssertTrue(popup.routeHandler === router)
        XCTAssertTrue(popup.externalURLOpener === urlOpener)
        XCTAssertTrue(popup.authenticationHandler === authentication)
        XCTAssertNil(popup.popupPresenter, "a popup opens further windows in itself")
    }

    func testPopupHasNoBridge() async throws {
        let trustedOrigin = try XCTUnwrap(HybridWebOrigin(url: server.url("/")))
        let bridge = HybridWebBridgeConfiguration(accessRules: [HybridWebBridgeAccessRule(origin: .exact(trustedOrigin))])
        var configuration = HybridWebSessionConfiguration.hybrid(server.url("/opener"), bridge: bridge)
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        configuration.navigation.newWindowBehavior = .popup
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(configuration, presenter: presenter)
        let handlerProbe = "typeof (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.hybridWebBridge)"
        // The probes would pass vacuously if the opener had no bridge either.
        let openerSDK = try await opener.evaluateJavaScript("typeof window.HybridWeb")
        XCTAssertEqual(openerSDK, "object")
        let openerHandler = try await opener.evaluateJavaScript(handlerProbe)
        XCTAssertEqual(openerHandler, "object")

        let popup = try await openPopup(from: opener, presenter: presenter)

        let popupSDK = try await popup.evaluateJavaScript("typeof window.HybridWeb")
        XCTAssertEqual(popupSDK, "undefined")
        let popupHandler = try await popup.evaluateJavaScript(handlerProbe)
        XCTAssertEqual(popupHandler, "undefined")

        // Closing the popup clears its own scripts and handlers, never the opener's.
        popup.close()
        let handlerAfterClose = try await opener.evaluateJavaScript(handlerProbe)
        XCTAssertEqual(handlerAfterClose, "object")
    }

    func testBlankPopupFollowsLocation() async throws {
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(popupConfiguration(), presenter: presenter)

        let popup = try await openPopup(from: opener, presenter: presenter, button: "blank")

        XCTAssertTrue(popup.opener === opener)
        XCTAssertEqual(popup.state.url?.path, "/child")
        XCTAssertEqual(opener.state.url?.path, "/opener")
        XCTAssertEqual(server.receivedRequests.filter { $0.path == "/child" }.count, 1)
    }

    func testTargetBlankLinkOpensPopup() async throws {
        let sink = RecordingObservabilitySink()
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(popupConfiguration { $0.observability = sink }, presenter: presenter)

        // WebKit decides a link's new-window action on the opener before it asks for the window.
        let popup = try await openPopup(from: opener, presenter: presenter, button: "link")

        XCTAssertTrue(popup.isPopup)
        XCTAssertEqual(popup.state.url?.path, "/child")
        XCTAssertEqual(opener.state.url?.path, "/opener", "the opener keeps its page")
        XCTAssertEqual(server.receivedRequests.filter { $0.path == "/child" }.count, 1)
        XCTAssertTrue(sink.events.contains(.popup(.opened)))
        XCTAssertFalse(sink.events.contains(.popup(.fellBackToCurrentView)))
    }

    func testTargetBlankLinkWithoutPresenterFallsBack() async throws {
        let sink = RecordingObservabilitySink()
        let opener = try await loadOpener(popupConfiguration { $0.observability = sink }, presenter: nil)

        try await click("link", in: opener)

        try await opener.waitForState { $0.phase == .finished && $0.url?.path == "/child" }
        XCTAssertTrue(opener.popups.isEmpty)
        XCTAssertTrue(sink.events.contains(.popup(.fellBackToCurrentView)))
    }

    func testPopupSharesOpenersPinnedDataStore() async throws {
        guard #available(iOS 17, *) else { throw XCTSkip("Identified data stores need iOS 17") }
        let store = UUID()
        let hash = Data(repeating: 9, count: 32).base64EncodedString()
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(popupConfiguration {
            $0.dataStore = .identified(store)
            $0.navigation.publicKeyPins = [HybridWebPublicKeyPin(host: "api.example.com", sha256Base64: [hash])]
        }, presenter: presenter)

        // The popup registers the opener's store with the opener's pins, which never conflicts.
        let popup = try await openPopup(from: opener, presenter: presenter)

        XCTAssertEqual(popup.configuration.dataStore, .identified(store))
        XCTAssertEqual(popup.configuration.navigation.publicKeyPins, opener.configuration.navigation.publicKeyPins)
        XCTAssertTrue(popup.webView.configuration.websiteDataStore === opener.webView.configuration.websiteDataStore)
    }

    func testNoPresenterFallsBack() async throws {
        let sink = RecordingObservabilitySink()
        let opener = try await loadOpener(popupConfiguration { $0.observability = sink }, presenter: nil)

        try await click("open", in: opener)

        try await opener.waitForState { $0.phase == .finished && $0.url?.path == "/child" }
        XCTAssertTrue(opener.popups.isEmpty)
        XCTAssertTrue(sink.events.contains(.popup(.fellBackToCurrentView)))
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

    // MARK: - Closing

    func testWindowCloseDismissesOnce() async throws {
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(popupConfiguration(), presenter: presenter)
        let popup = try await openPopup(from: opener, presenter: presenter)

        try await click("close", in: popup)

        let dismissed = try await presenter.didDismiss.value()
        XCTAssertTrue(dismissed === popup)
        // The popup closes right after `dismiss(popup:)` returns, before this test resumes.
        XCTAssertEqual(popup.state.phase, .closed)
        XCTAssertEqual(presenter.dismissed.count, 1)
        XCTAssertTrue(opener.popups.isEmpty)
        XCTAssertEqual(opener.state.phase, .finished, "the opener stays open")
    }

    func testWindowCloseWithClosingPresenterDismissesOnce() async throws {
        let presenter = TestPopupPresenter()
        presenter.closesPopupOnDismiss = true
        let opener = try await loadOpener(popupConfiguration(), presenter: presenter)
        let popup = try await openPopup(from: opener, presenter: presenter)

        try await click("close", in: popup)

        _ = try await presenter.didDismiss.value()
        XCTAssertEqual(presenter.dismissed.count, 1)
        XCTAssertEqual(popup.state.phase, .closed)
        XCTAssertTrue(opener.popups.isEmpty)
    }

    func testUserCloseDoesNotCallDismiss() async throws {
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(popupConfiguration(), presenter: presenter)
        let popup = try await openPopup(from: opener, presenter: presenter)

        popup.close()

        XCTAssertTrue(presenter.dismissed.isEmpty)
        XCTAssertEqual(popup.state.phase, .closed)
        XCTAssertTrue(opener.popups.isEmpty)
        // A closed popup no longer reacts to the page.
        try await click("close", in: popup)
        XCTAssertTrue(presenter.dismissed.isEmpty)
    }

    func testOpenerCloseClosesPopups() async throws {
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(popupConfiguration(), presenter: presenter)
        let popup = try await openPopup(from: opener, presenter: presenter)

        opener.close()

        XCTAssertEqual(presenter.dismissed.count, 1)
        XCTAssertTrue(presenter.dismissed.first === popup)
        XCTAssertEqual(popup.state.phase, .closed)
        XCTAssertTrue(opener.popups.isEmpty)
        XCTAssertEqual(opener.state.phase, .closed)
    }

    func testWindowCloseAfterOpenerClosed() async throws {
        let presenter = TestPopupPresenter()
        let opener = try await loadOpener(popupConfiguration(), presenter: presenter)
        let popup = try await openPopup(from: opener, presenter: presenter)

        opener.close()
        try await click("close", in: popup)

        XCTAssertEqual(presenter.dismissed.count, 1)
        XCTAssertEqual(popup.state.phase, .closed)
    }

    func testWindowCloseAfterOpenerReleased() async throws {
        let presenter = TestPopupPresenter()
        let host = VisibleWebViewHost()
        defer { host.removeAll() }
        var opener: HybridWebSession? = try HybridWebSession(configuration: popupConfiguration())
        weak let weakOpener = opener
        host.show(try XCTUnwrap(opener).webView)
        opener?.popupPresenter = presenter
        opener?.load()
        try await opener?.waitForState { $0.phase == .finished && $0.url?.path == "/opener" }
        let popup = try await openPopup(from: try XCTUnwrap(opener), presenter: presenter)

        // The host drops the opener without closing it; the popup lives on with its presenter.
        host.removeAll()
        opener = nil
        XCTAssertNil(weakOpener)
        XCTAssertNil(popup.opener)
        XCTAssertTrue(popup.isPopup)

        try await click("close", in: popup)

        let dismissed = try await presenter.didDismiss.value()
        XCTAssertTrue(dismissed === popup)
        XCTAssertEqual(presenter.dismissed.count, 1)
        XCTAssertEqual(popup.state.phase, .closed)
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
private final class PopupTestRouter: HybridWebRouteHandling {
    func route(_ url: URL, from session: HybridWebSession) -> Bool {
        false
    }
}

@MainActor
private final class PopupTestAuthenticationHandler: HybridWebAuthenticationChallengeHandling {
    func session(
        _ session: HybridWebSession,
        respondTo challenge: URLAuthenticationChallenge
    ) async -> HybridWebAuthenticationResponse? {
        nil
    }
}
