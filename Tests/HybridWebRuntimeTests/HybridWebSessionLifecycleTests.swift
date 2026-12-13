@_spi(HybridWebUnsafe) import HybridWebRuntime
import HybridWebCore
import HybridWebTestSupport
import UIKit
import WebKit
import XCTest

final class HybridWebSessionLifecycleTests: RuntimeTestCase {
    func testContentProcessTerminationReloadsIdempotentPages() async throws {
        server.route("/page", response: .html("<p>page</p>"))
        let sink = RecordingObservabilitySink()
        var configuration = browserConfiguration("/page")
        configuration.observability = sink
        let session = try makeSession(configuration)
        session.load()
        try await session.waitForFinish()

        session.contentProcessDidTerminate()
        try await session.waitForState { _ in self.requestedPaths().count == 2 }
        try await session.waitForFinish()
        XCTAssertEqual(session.state.phase, .finished)
        XCTAssertTrue(sink.events.contains { event in
            if case .contentProcessTerminated(_, willReload: true) = event { return true }
            return false
        })
    }

    func testContentProcessTerminationNeverReplaysPost() async throws {
        server.route("/form", response: .html("<p>posted</p>"))
        var request = URLRequest(url: server.url("/form"))
        request.httpMethod = "POST"
        request.httpBody = Data("a=1".utf8)
        var configuration = browserConfiguration("/form")
        configuration.content = .request(request)
        let session = try makeSession(configuration)
        session.load()
        try await session.waitForFinish()
        XCTAssertEqual(server.receivedRequests.first?.method, "POST")

        session.contentProcessDidTerminate()
        XCTAssertEqual(session.state.phase, .terminated)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(requestedPaths(), ["/form"])
    }

    func testAutomaticReloadsAreLimited() async throws {
        server.route("/page", response: .html("<p>page</p>"))
        var configuration = browserConfiguration("/page")
        configuration.recovery = HybridWebRecoveryPolicy(maxAutomaticReloads: 1)
        let session = try makeSession(configuration)
        session.load()
        try await session.waitForFinish()
        session.contentProcessDidTerminate()
        try await session.waitForState { _ in self.requestedPaths().count == 2 }
        try await session.waitForFinish()
        session.contentProcessDidTerminate()
        XCTAssertEqual(session.state.phase, .terminated)
    }

    func testRecoveryTargetPrefersLastCommittedURL() throws {
        let page = try XCTUnwrap(URL(string: "https://app.test/page"))
        let next = try XCTUnwrap(URL(string: "https://app.test/next"))
        typealias Session = HybridWebSession
        XCTAssertEqual(Session.recoveryTarget(webViewURL: page, lastCommittedURL: page, isShowingContentSource: true), .contentSource)
        XCTAssertEqual(Session.recoveryTarget(webViewURL: next, lastCommittedURL: next, isShowingContentSource: false), .reload)
        XCTAssertEqual(Session.recoveryTarget(webViewURL: nil, lastCommittedURL: next, isShowingContentSource: false), .load(next))
        XCTAssertEqual(Session.recoveryTarget(webViewURL: nil, lastCommittedURL: nil, isShowingContentSource: false), .contentSource)
    }

    func testProbeRecognizesOnlyProcessTermination() {
        let terminated = NSError(domain: WKError.errorDomain, code: WKError.Code.webContentProcessTerminated.rawValue)
        XCTAssertTrue(HybridWebSession.probeIndicatesTermination(terminated))
        XCTAssertFalse(HybridWebSession.probeIndicatesTermination(nil))
        let exception = NSError(domain: WKError.errorDomain, code: WKError.Code.javaScriptExceptionOccurred.rawValue)
        XCTAssertFalse(HybridWebSession.probeIndicatesTermination(exception))
        XCTAssertFalse(HybridWebSession.probeIndicatesTermination(URLError(.timedOut)))
    }

    func testForegroundCheckLeavesHealthyPagesAlone() async throws {
        server.route("/page", response: .html("<p>page</p>"))
        let sink = RecordingObservabilitySink()
        var configuration = browserConfiguration("/page")
        configuration.observability = sink
        let session = try makeSession(configuration)
        session.load()
        try await session.waitForFinish()

        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await session.checkContentAfterForeground()
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(requestedPaths(), ["/page"])
        XCTAssertEqual(session.state.phase, .finished)
        XCTAssertFalse(sink.events.contains { event in
            if case .contentProcessTerminated = event { true } else { false }
        })
    }

    func testAlertWithoutPresenterCompletesImmediately() async throws {
        let session = try makeSession(.localDocument(html: "<p>dialogs</p>", options: HybridWebLocalDocumentOptions(allowsContentJavaScript: true)))
        session.load()
        try await session.waitForFinish()
        let confirm = try await session.evaluateJavaScript("alert('a'); confirm('b')")
        let prompt = try await session.evaluateJavaScript("prompt('c', 'd')")
        XCTAssertEqual(confirm, false)
        XCTAssertEqual(prompt, nil)
    }

    func testDialogsUsePresenter() async throws {
        let presenter = FakeDialogPresenter()
        let session = try makeSession(.localDocument(html: "<p>dialogs</p>", options: HybridWebLocalDocumentOptions(allowsContentJavaScript: true)))
        session.dialogPresenter = presenter
        session.load()
        try await session.waitForFinish()
        let confirm = try await session.evaluateJavaScript("confirm('sure?')")
        let prompt = try await session.evaluateJavaScript("prompt('name?')")
        XCTAssertEqual(confirm, true)
        XCTAssertEqual(prompt, "answer")
        XCTAssertEqual(presenter.messages, ["sure?", "name?"])
    }

    func testClosingAnswersPendingDialogs() async throws {
        let presenter = FakeDialogPresenter()
        presenter.gate = TestSignal<Void>()
        let session = try makeSession(.localDocument(html: "<p>dialogs</p>", options: HybridWebLocalDocumentOptions(allowsContentJavaScript: true)))
        session.dialogPresenter = presenter
        session.load()
        try await session.waitForFinish()
        // The page blocks on `confirm`; record its answer for after the session closes.
        session.webView.evaluateJavaScript("window.answer = confirm('pending'); true", completionHandler: nil)
        try await presenter.presented.value()
        session.close()
        let answer = try await session.evaluateJavaScript("window.answer")
        XCTAssertEqual(answer, false)
    }

    func testCloseIsTerminalAndIdempotent() async throws {
        server.route("/page", response: .html("<p>page</p>"))
        let sink = RecordingObservabilitySink()
        var configuration = browserConfiguration("/page")
        configuration.observability = sink
        let session = try makeSession(configuration)
        var completed = false
        let subscription = session.statePublisher.sink(receiveCompletion: { _ in completed = true }, receiveValue: { _ in })
        defer { subscription.cancel() }
        session.close()
        session.close()
        session.load()
        XCTAssertEqual(session.state.phase, .closed)
        XCTAssertTrue(completed)
        XCTAssertTrue(requestedPaths().isEmpty)
        XCTAssertEqual(sink.events.filter { $0 == .sessionClosed }.count, 1)
    }

    func testClosedSessionRefusesLoadsStartedOnItsWebView() async throws {
        server.route("/after", response: .html("<p>after</p>"))
        let session = try makeSession(browserConfiguration("/after"))
        session.close()

        session.webView.load(URLRequest(url: server.url("/after")))
        for _ in 0..<100 where session.webView.isLoading {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(requestedPaths().isEmpty)
        XCTAssertEqual(session.state.phase, .closed)
    }

    func testSessionIsReleasedAfterClose() async throws {
        server.route("/page", response: .html("<p>page</p>"))
        weak var weakSession: HybridWebSession?
        weak var weakWebView: WKWebViewReference?
        do {
            let session = try HybridWebSession(configuration: browserConfiguration("/page"))
            weakSession = session
            weakWebView = session.webView
            session.load()
            try await session.waitForFinish()
            session.close()
        }
        // WebKit may release the web view on the next run-loop turn.
        for _ in 0..<20 where weakSession != nil || weakWebView != nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertNil(weakSession)
        XCTAssertNil(weakWebView)
    }

    func testSessionGroupPassesPlugins() throws {
        let group = HybridWebSessionGroup()
        let app = try XCTUnwrap(HybridWebOrigin(scheme: "https", host: "app.test"))
        let bridge = HybridWebBridgeConfiguration(accessRules: [HybridWebBridgeAccessRule(origin: .exact(app))])
        let hybrid = try XCTUnwrap(URL(string: "https://app.test/"))
        let session = try group.makeSession(configuration: .hybrid(hybrid, bridge: bridge), plugins: [TestBridgePlugin()])
        defer { session.close() }
        XCTAssertEqual(group.liveSessions.map(\.id), [session.id])
        XCTAssertThrowsError(try group.makeSession(configuration: .localDocument(html: "<p>x</p>"), plugins: [TestBridgePlugin()])) { error in
            XCTAssertEqual(error as? HybridWebConfigurationError, .bridgePluginsRequireHybridMode)
        }
    }

    func testInteractionPolicyIsApplied() throws {
        let plain = try makeSession(.localDocument(html: "<p>x</p>"))
        var configuration = HybridWebSessionConfiguration.localDocument(html: "<p>x</p>")
        configuration.interaction = HybridWebInteractionPolicy(
            allowsFindInteraction: true,
            allowsElementFullscreen: true,
            writingTools: .none
        )
        let tuned = try makeSession(configuration)
        if #available(iOS 16, *) {
            XCTAssertFalse(plain.webView.isFindInteractionEnabled)
            XCTAssertTrue(tuned.webView.isFindInteractionEnabled)
        }
        if #available(iOS 15.4, *) {
            XCTAssertFalse(plain.webView.configuration.preferences.isElementFullscreenEnabled)
            XCTAssertTrue(tuned.webView.configuration.preferences.isElementFullscreenEnabled)
        }
        if #available(iOS 18, *) {
            XCTAssertEqual(tuned.webView.configuration.writingToolsBehavior, .none)
            XCTAssertEqual(plain.webView.configuration.writingToolsBehavior, WKWebViewConfiguration().writingToolsBehavior)
        }
    }

    func testSessionGroupClosesAllSessions() async throws {
        let group = HybridWebSessionGroup()
        let first = try group.makeSession(configuration: .localDocument(html: "<p>1</p>"))
        let second = try group.makeSession(configuration: .localDocument(html: "<p>2</p>"))
        XCTAssertEqual(group.liveSessions.count, 2)
        first.close()
        XCTAssertEqual(group.liveSessions.map(\.id), [second.id])
        await group.invalidateAll(removing: [])
        XCTAssertEqual(second.state.phase, .closed)
        XCTAssertTrue(group.liveSessions.isEmpty)
    }

    func testConflictingPinsOnSharedStoreAreRejected() throws {
        guard #available(iOS 17, *) else { throw XCTSkip("Identified data stores need iOS 17") }
        let store = UUID()
        let hash = Data(repeating: 7, count: 32).base64EncodedString()
        var pinned = HybridWebSessionConfiguration.localDocument(html: "<p>pinned</p>")
        pinned.dataStore = .identified(store)
        pinned.navigation.publicKeyPins = [HybridWebPublicKeyPin(host: "api.example.com", sha256Base64: [hash])]
        var unpinned = HybridWebSessionConfiguration.localDocument(html: "<p>unpinned</p>")
        unpinned.dataStore = .identified(store)

        let first = try HybridWebSession(configuration: pinned)
        // The same pins, spelled with another host case, share the store.
        var samePins = pinned
        samePins.navigation.publicKeyPins = [HybridWebPublicKeyPin(host: "API.example.com", sha256Base64: [hash])]
        let second = try HybridWebSession(configuration: samePins)
        assertConflict(unpinned)

        first.close()
        first.close()
        second.close()
        // The store's connections and cache outlive its sessions, so its pins stay fixed.
        assertConflict(unpinned)
        try HybridWebSession(configuration: samePins).close()
    }

    func testStoreFirstUsedWithoutPinsNeverAcceptsPins() throws {
        guard #available(iOS 17, *) else { throw XCTSkip("Identified data stores need iOS 17") }
        let store = UUID()
        var unpinned = HybridWebSessionConfiguration.localDocument(html: "<p>unpinned</p>")
        unpinned.dataStore = .identified(store)
        var pinned = unpinned
        pinned.navigation.publicKeyPins = [
            HybridWebPublicKeyPin(host: "api.example.com", sha256Base64: [Data(repeating: 8, count: 32).base64EncodedString()]),
        ]

        try HybridWebSession(configuration: unpinned).close()
        assertConflict(pinned)
        try HybridWebSession(configuration: unpinned).close()
    }

    private func assertConflict(
        _ configuration: HybridWebSessionConfiguration,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try HybridWebSession(configuration: configuration), file: file, line: line) { error in
            XCTAssertEqual(error as? HybridWebConfigurationError, .conflictingPublicKeyPins, file: file, line: line)
        }
    }

    func testInvalidConfigurationThrows() {
        XCTAssertThrowsError(try HybridWebSession(configuration: .hybrid(
            URL(string: "https://example.com")!,
            bridge: HybridWebBridgeConfiguration(accessRules: [])
        )))
    }
}

private typealias WKWebViewReference = WKWebView
