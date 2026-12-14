@testable import HybridWebCapabilities
import HybridWebCore
@_spi(HybridWebUnsafe) import HybridWebRuntime
import HybridWebTestSupport
import XCTest

@MainActor
final class HybridWebExternalAuthenticationTests: XCTestCase {
    private var server: LocalHTTPServer!
    private var host: VisibleWebViewHost!
    private var sessions: [HybridWebSession] = []
    private var events: RecordingObservabilitySink!
    private var launcher: FakeAuthenticationLauncher!
    private var retainedAuthenticators: [HybridWebExternalAuthenticator] = []

    override func setUp() async throws {
        try await super.setUp()
        host = VisibleWebViewHost()
        events = RecordingObservabilitySink()
        launcher = FakeAuthenticationLauncher()
        server = LocalHTTPServer()
        try await server.start()
        server.route("/app", response: .html("<title>app</title><a id=\"login\" href=\"/idp/authorize\">sign in</a>"))
        server.route("/done", response: .html("<title>done</title>"))
        server.route("/idp/authorize", response: .html("<title>provider</title>"))
        server.route("/opener", response: .html("""
        <title>opener</title>
        <button id="blank" onclick="var w = window.open(); w.location = '/idp/authorize'">blank</button>
        """))
    }

    override func tearDown() async throws {
        sessions.forEach { $0.close() }
        sessions.removeAll()
        host.removeAll()
        host = nil
        server.stop()
        server = nil
        events = nil
        launcher = nil
        retainedAuthenticators.removeAll()
        try await super.tearDown()
    }

    private func url(_ string: String) -> URL {
        URL(string: string)!
    }

    // MARK: - Hand-off

    /// Matches the local server's `/idp` pages, standing in for an identity provider.
    private func idpRule() throws -> HybridWebExternalAuthenticationRule {
        try HybridWebExternalAuthenticationRule(callback: .customScheme("app-callback")) { url in
            url.path.hasPrefix("/idp")
        }
    }

    private func makeAuthenticator(
        fallback: (any HybridWebRouteHandling)? = nil,
        completion: (@MainActor (HybridWebExternalAuthenticationResult, HybridWebSession) -> Void)? = nil
    ) throws -> HybridWebExternalAuthenticator {
        HybridWebExternalAuthenticator(
            rules: [try idpRule()],
            fallbackRouteHandler: fallback,
            completion: completion,
            launcher: launcher.launcher
        )
    }

    /// A hybrid session on the local server, which it trusts, with the authenticator as router and rule.
    private func makeSession(
        _ path: String = "/app",
        authenticator: HybridWebExternalAuthenticator,
        configure: (inout HybridWebSessionConfiguration) -> Void = { _ in }
    ) throws -> HybridWebSession {
        let origin = try XCTUnwrap(HybridWebOrigin(url: server.url("/")))
        let bridge = HybridWebBridgeConfiguration(accessRules: [HybridWebBridgeAccessRule(origin: .exact(origin))])
        var configuration = HybridWebSessionConfiguration.hybrid(server.url(path), bridge: bridge)
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        configuration.navigation.hostPolicies = [authenticator.navigationPolicy]
        configuration.observability = events
        configure(&configuration)
        let session = try HybridWebSession(configuration: configuration)
        session.routeHandler = authenticator
        sessions.append(session)
        host.show(session.webView)
        return session
    }

    private func loadedSession(
        _ path: String = "/app",
        authenticator: HybridWebExternalAuthenticator,
        configure: (inout HybridWebSessionConfiguration) -> Void = { _ in }
    ) async throws -> HybridWebSession {
        let session = try makeSession(path, authenticator: authenticator, configure: configure)
        session.load()
        try await session.waitForState { $0.phase == .finished && $0.url?.path == path }
        return session
    }

    private var authenticationEvents: [HybridWebExternalAuthenticationEvent] {
        events.events.compactMap { event in
            if case .externalAuthentication(let authenticationEvent) = event { return authenticationEvent }
            return nil
        }
    }

    func testNonMatchingURLGoesToFallback() throws {
        let fallback = RecordingRouteHandler()
        fallback.result = false
        let authenticator = try makeAuthenticator(fallback: fallback)
        let session = try makeSession(authenticator: authenticator)
        let other = server.url("/elsewhere")

        XCTAssertFalse(authenticator.route(other, from: session))
        fallback.result = true
        XCTAssertTrue(authenticator.route(other, from: session))

        XCTAssertEqual(fallback.urls, [other, other])
        XCTAssertTrue(fallback.sessions.allSatisfy { $0 === session })
        XCTAssertTrue(launcher.calls.isEmpty)
        XCTAssertFalse(try makeAuthenticator().route(other, from: session), "no fallback")
    }

    func testFallbackIsHeldWeakly() throws {
        var fallback: RecordingRouteHandler? = RecordingRouteHandler()
        let authenticator = try makeAuthenticator(fallback: fallback)
        let session = try makeSession(authenticator: authenticator)
        weak var released: RecordingRouteHandler?
        released = fallback
        fallback = nil

        XCTAssertNil(released)
        XCTAssertFalse(authenticator.route(server.url("/elsewhere"), from: session))
    }

    func testSecondHandoffWhileBusyIsRefused() throws {
        let authenticator = try makeAuthenticator()
        let session = try makeSession(authenticator: authenticator)
        let idp = server.url("/idp/authorize")

        XCTAssertTrue(authenticator.route(idp, from: session))
        XCTAssertFalse(authenticator.route(idp, from: session))

        XCTAssertEqual(launcher.calls.count, 1)
        XCTAssertEqual(launcher.calls.first?.url, idp)
        XCTAssertTrue(launcher.calls.first?.session === session)
        XCTAssertEqual(authenticationEvents, [.started, .busy])

        launcher.calls[0].finish(.cancelled)
        XCTAssertTrue(authenticator.route(idp, from: session), "a finished hand-off frees the authenticator")
        XCTAssertEqual(launcher.calls.count, 2)
    }

    func testDefaultHandlingLoadsTrustedCallback() async throws {
        let authenticator = try makeAuthenticator()
        let session = try await loadedSession(authenticator: authenticator)

        _ = try await session.evaluateJavaScript("document.getElementById('login').click(); true")
        try await launcher.launched.value()
        XCTAssertEqual(launcher.calls.first?.url.path, "/idp/authorize")
        XCTAssertTrue(launcher.calls.first?.session === session)

        launcher.calls[0].finish(.callback(server.url("/done?code=x")))
        try await session.waitForState { $0.phase == .finished && $0.url?.path == "/done" }
        XCTAssertEqual(authenticationEvents, [.started, .callbackReceived])
    }

    func testDefaultHandlingDropsCustomSchemeCallback() async throws {
        let authenticator = try makeAuthenticator()
        let session = try await loadedSession(authenticator: authenticator)

        XCTAssertTrue(authenticator.route(server.url("/idp/authorize"), from: session))
        launcher.calls[0].finish(.callback(url("app://cb?code=x")))
        XCTAssertFalse(session.webView.isLoading)
        XCTAssertEqual(session.state.url?.path, "/app")
        XCTAssertEqual(authenticationEvents, [.started, .callbackReceived, .callbackDropped])

        // An https callback outside the trusted origins is dropped as well.
        XCTAssertTrue(authenticator.route(server.url("/idp/authorize"), from: session))
        launcher.calls[1].finish(.callback(url("https://untrusted.example/done")))
        XCTAssertFalse(session.webView.isLoading)
        XCTAssertEqual(session.state.url?.path, "/app")
        XCTAssertEqual(
            authenticationEvents,
            [.started, .callbackReceived, .callbackDropped, .started, .callbackReceived, .callbackDropped]
        )
    }

    func testDefaultHandlingRecordsCancellationAndFailure() async throws {
        let authenticator = try makeAuthenticator()
        let session = try await loadedSession(authenticator: authenticator)

        XCTAssertTrue(authenticator.route(server.url("/idp/authorize"), from: session))
        launcher.calls[0].finish(.cancelled)
        XCTAssertTrue(authenticator.route(server.url("/idp/authorize"), from: session))
        launcher.calls[1].finish(.failed("boom"))

        XCTAssertFalse(session.webView.isLoading)
        XCTAssertEqual(authenticationEvents, [.started, .cancelled, .started, .failed])
    }

    func testCompletionOverridesDefault() async throws {
        var results: [HybridWebExternalAuthenticationResult] = []
        var sessionsSeen: [HybridWebSession] = []
        let authenticator = try makeAuthenticator { result, session in
            results.append(result)
            sessionsSeen.append(session)
        }
        let session = try await loadedSession(authenticator: authenticator)
        let callback = server.url("/done?code=x")

        XCTAssertTrue(authenticator.route(server.url("/idp/authorize"), from: session))
        launcher.calls[0].finish(.callback(callback))
        XCTAssertTrue(authenticator.route(server.url("/idp/authorize"), from: session))
        launcher.calls[1].finish(.cancelled)

        XCTAssertEqual(results, [.callback(callback), .cancelled])
        XCTAssertTrue(sessionsSeen.allSatisfy { $0 === session })
        XCTAssertEqual(sessionsSeen.count, 2)
        XCTAssertFalse(session.webView.isLoading, "the completion replaces the default load")
        XCTAssertEqual(session.state.url?.path, "/app")
        XCTAssertEqual(authenticationEvents, [.started, .callbackReceived, .started, .cancelled])
    }

    func testResultIsDeliveredOnce() throws {
        var results: [HybridWebExternalAuthenticationResult] = []
        let authenticator = try makeAuthenticator { result, _ in results.append(result) }
        let session = try makeSession(authenticator: authenticator)

        XCTAssertTrue(authenticator.route(server.url("/idp/authorize"), from: session))
        launcher.calls[0].finish(.cancelled)
        launcher.calls[0].finish(.callback(url("app://cb")))

        XCTAssertEqual(results, [.cancelled])
    }

    func testClosingSessionCancelsHandoff() throws {
        var results: [HybridWebExternalAuthenticationResult] = []
        let authenticator = try makeAuthenticator { result, _ in results.append(result) }
        let session = try makeSession(authenticator: authenticator)

        XCTAssertTrue(authenticator.route(server.url("/idp/authorize"), from: session))
        XCTAssertEqual(launcher.cancelCount, 0)
        session.close()
        XCTAssertEqual(launcher.cancelCount, 1)

        // The system session may still report its end; nothing is delivered for a closed session.
        launcher.calls[0].finish(.cancelled)
        XCTAssertTrue(results.isEmpty)
        XCTAssertEqual(launcher.cancelCount, 1)

        let other = try makeSession(authenticator: authenticator)
        XCTAssertTrue(authenticator.route(server.url("/idp/authorize"), from: other), "the closed hand-off is gone")
    }

    func testLauncherThatCannotStartFails() throws {
        var results: [HybridWebExternalAuthenticationResult] = []
        let authenticator = try makeAuthenticator { result, _ in results.append(result) }
        let session = try makeSession(authenticator: authenticator)
        launcher.startsSessions = false

        XCTAssertFalse(authenticator.route(server.url("/idp/authorize"), from: session))
        XCTAssertEqual(results.count, 1)
        if case .failed = results.first {} else { XCTFail("expected .failed, got \(results)") }
        XCTAssertEqual(authenticationEvents, [.failed])

        launcher.startsSessions = true
        XCTAssertTrue(authenticator.route(server.url("/idp/authorize"), from: session))
        XCTAssertEqual(launcher.calls.count, 2)
    }

    func testDefaultHandlingDropsCallbackThatMatchesARule() async throws {
        let authenticator = try makeAuthenticator()
        let session = try await loadedSession(authenticator: authenticator)

        XCTAssertTrue(authenticator.route(server.url("/idp/authorize"), from: session))
        // A trusted callback on the provider's own path would be handed off again by the rule when loaded.
        launcher.calls[0].finish(.callback(server.url("/idp/callback?code=x")))

        XCTAssertFalse(session.webView.isLoading)
        XCTAssertEqual(session.state.url?.path, "/app")
        XCTAssertEqual(launcher.calls.count, 1)
        XCTAssertEqual(authenticationEvents, [.started, .callbackReceived, .callbackDropped])
    }

    func testFormPostToProviderIsNotHandedOff() async throws {
        server.route("/form", response: .html("""
        <title>form</title>
        <form id="form" method="post" action="/idp/authorize"><input name="SAMLRequest" value="x"></form>
        """))
        let authenticator = try makeAuthenticator()
        let session = try await loadedSession("/form", authenticator: authenticator)

        _ = try await session.evaluateJavaScript("document.getElementById('form').submit(); true")
        try await session.waitForState { $0.phase == .finished && $0.url?.path == "/idp/authorize" }

        XCTAssertTrue(launcher.calls.isEmpty, "a POST cannot be handed off as a URL")
        XCTAssertEqual(server.receivedRequests.last { $0.path == "/idp/authorize" }?.method, "POST")
    }

    /// The provider is served on `localhost`, which the hybrid session does not trust; the session's page
    /// on `127.0.0.1` reaches it through a server redirect.
    private func clickRedirectToUntrustedProvider(
        untrustedNavigation: HybridWebUntrustedNavigationBehavior
    ) async throws -> HybridWebSession {
        let port = try XCTUnwrap(server.url("/").port)
        let provider = "http://localhost:\(port)/idp/authorize"
        server.route("/start", response: .redirect(to: provider))
        server.route("/entry", response: .html("<title>entry</title><a id=\"start\" href=\"/start\">start</a>"))
        let authenticator = try makeAuthenticator()
        let session = try await loadedSession("/entry", authenticator: authenticator) { configuration in
            configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1", "localhost"])
            configuration.navigation.untrustedNavigationInHybridMode = untrustedNavigation
        }
        retainedAuthenticators.append(authenticator) // The session holds its route handler weakly.
        _ = try await session.evaluateJavaScript("document.getElementById('start').click(); true")
        try await waitForEvent { event in
            if case .navigationDecided(let url, true, _, _) = event { return url.description.contains("localhost") }
            return false
        }
        return session
    }

    private func waitForEvent(timeout: TimeInterval = 10, _ predicate: (HybridWebEvent) -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout * TestTimeouts.scale)
        while !events.events.contains(where: predicate) {
            guard Date() < deadline else { throw EventWaitTimeout(events: events.events) }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testRedirectToUntrustedProviderIsHandedOffWhenAllowedWithoutBridge() async throws {
        let session = try await clickRedirectToUntrustedProvider(untrustedNavigation: .allowWithoutBridge)

        try await launcher.launched.value()
        XCTAssertEqual(launcher.calls.first?.url.host, "localhost")
        XCTAssertTrue(launcher.calls.first?.session === session)
    }

    func testRedirectToUntrustedProviderIsCancelledFirstWithCancelBehavior() async throws {
        _ = try await clickRedirectToUntrustedProvider(untrustedNavigation: .cancel)

        // The untrusted-origin rule runs before host policies (documented limitation).
        XCTAssertTrue(launcher.calls.isEmpty)
        let decision = events.events.lazy.compactMap { event -> HybridWebNavigationDecisionKind? in
            if case .navigationDecided(let url, true, let decision, _) = event, url.description.contains("localhost") {
                return decision
            }
            return nil
        }.first
        XCTAssertEqual(decision, .cancel)
    }

    func testPopupHandoffBelongsToOpener() async throws {
        let authenticator = try makeAuthenticator()
        let presenter = TestPopupPresenter()
        let opener = try await loadedSession("/opener", authenticator: authenticator) { configuration in
            configuration.navigation.newWindowBehavior = .popup
        }
        opener.popupPresenter = presenter

        _ = try await opener.evaluateJavaScript("document.getElementById('blank').click(); true")
        try await launcher.launched.value()
        XCTAssertTrue(launcher.calls.first?.session === opener, "the opener owns a hand-off routed from its popup")

        // The popup's first navigation was routed, so the session ends the popup.
        let popup = try await presenter.didDismiss.value()
        XCTAssertTrue(popup.isPopup)
        // `dismiss(popup:)` returned before the awaiting test resumed, and the session closes the popup then.
        XCTAssertEqual(popup.state.phase, .closed)
        XCTAssertEqual(launcher.cancelCount, 0, "closing the popup does not cancel the opener's hand-off")

        launcher.calls[0].finish(.callback(server.url("/done")))
        try await opener.waitForState { $0.phase == .finished && $0.url?.path == "/done" }
    }
}

private struct EventWaitTimeout: Error, CustomStringConvertible {
    let events: [HybridWebEvent]
    var description: String { "the expected event was not recorded; events: \(events)" }
}

/// Records hand-offs instead of showing the system's authentication session.
@MainActor
private final class FakeAuthenticationLauncher {
    struct Call {
        let url: URL
        let session: HybridWebSession
        let finish: @MainActor (HybridWebExternalAuthenticationResult) -> Void
    }

    private(set) var calls: [Call] = []
    private(set) var cancelCount = 0
    /// Whether the launcher reports that it started; `false` simulates a missing presentation anchor.
    var startsSessions = true
    /// Sent with the first hand-off.
    let launched = TestSignal<Void>()

    var launcher: HybridWebExternalAuthenticator.Launcher {
        { [weak self] url, _, session, finish in
            guard let self else { return nil }
            calls.append(Call(url: url, session: session, finish: finish))
            launched.send()
            guard startsSessions else { return nil }
            return { [weak self] in self?.cancelCount += 1 }
        }
    }
}

@MainActor
private final class RecordingRouteHandler: HybridWebRouteHandling {
    var result = true
    private(set) var urls: [URL] = []
    private(set) var sessions: [HybridWebSession] = []

    func route(_ url: URL, from session: HybridWebSession) -> Bool {
        urls.append(url)
        sessions.append(session)
        return result
    }
}
