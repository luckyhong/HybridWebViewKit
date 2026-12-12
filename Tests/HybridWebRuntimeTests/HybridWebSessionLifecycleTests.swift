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
        XCTAssertFalse(HybridWebSession.probeIndicatesTermination(NSError(domain: WKError.errorDomain, code: WKError.Code.javaScriptExceptionOccurred.rawValue)))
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

    func testInvalidConfigurationThrows() {
        XCTAssertThrowsError(try HybridWebSession(configuration: .hybrid(
            URL(string: "https://example.com")!,
            bridge: HybridWebBridgeConfiguration(accessRules: [])
        )))
    }
}

private typealias WKWebViewReference = WKWebView
