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
    <a id="big" href="/big.txt">big</a>
    <a id="unsized" href="/unsized.txt">unsized</a>
    <a id="streaming" href="/streaming.txt">streaming</a>
    """

    override func setUp() async throws {
        try await super.setUp()
        server.route("/start", response: .html(links))
        server.route("/next", response: .html("<title>Next</title>"))
        server.route("/pay", response: .html("<title>Pay</title>"))
        server.route("/file.txt", response: .attachment(Data("hello".utf8), fileName: "file.txt", mimeType: "text/plain"))
        // Plain text keeps the size tests fast: `application/octet-stream` still goes through a
        // QuickLook check on the iOS 27.0 simulator that takes seconds, `nosniff` or not.
        let twoKiB = Data(repeating: 0x61, count: 2_048)
        server.route("/big.txt", response: .attachment(twoKiB, fileName: "big.txt", mimeType: "text/plain"))
        var unsized = LocalHTTPResponse.attachment(twoKiB, fileName: "unsized.txt", mimeType: "text/plain")
        unsized.omitsContentLength = true
        server.route("/unsized.txt", response: unsized)
        // The body is sent but the connection stays open, so the download is still in progress when
        // it is cancelled for size, and WebKit never finishes it.
        var streaming = unsized
        streaming.headers["Content-Disposition"] = "attachment; filename=\"streaming.txt\""
        streaming.closeDelay = 60
        server.route("/streaming.txt", response: streaming)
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
        try await session.waitForState { $0.phase == .finished && $0.url?.path == "/start" }
        let path = try await session.evaluateJavaScript("location.pathname")
        XCTAssertEqual(path, "/start")
    }

    func testAttachmentDownloadsToHandler() async throws {
        let handler = FakeDownloadHandler()
        let session = try await loadStart { $0.downloads = HybridWebDownloadPolicy(isEnabled: true) }
        session.downloadHandler = handler
        try await click("file", in: session)
        // `.attachment` responses are `nosniff`; see `LocalHTTPResponse.attachment` for the iOS 27
        // simulator stall they would otherwise hit before the delegate is called.
        let fileURL = try await handler.finished.value()
        XCTAssertEqual(fileURL.lastPathComponent, "file.txt")
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "hello")
        try await session.waitForState { $0.phase == .finished }
        let path = try await session.evaluateJavaScript("location.pathname")
        XCTAssertEqual(path, "/start")
    }

    func testDownloadWithLengthOverLimitFails() async throws {
        try await assertDownloadIsRefusedAsTooLarge(link: "big", fileName: "big.txt")
    }

    func testDownloadWithoutLengthIsCancelledOverLimit() async throws {
        try await assertDownloadIsRefusedAsTooLarge(link: "unsized", fileName: "unsized.txt")
    }

    func testDownloadStillReceivingIsCancelledOverLimit() async throws {
        try await assertDownloadIsRefusedAsTooLarge(link: "streaming", fileName: "streaming.txt")
    }

    func testCloseCancelsDownloadInProgress() async throws {
        let handler = FakeDownloadHandler()
        let session = try await loadStart { $0.downloads = HybridWebDownloadPolicy(isEnabled: true, maxBytes: nil) }
        session.downloadHandler = handler
        let partial = handler.directory.appendingPathComponent("streaming.txt")
        try await click("streaming", in: session)
        try await waitUntil("the partial file exists") { FileManager.default.fileExists(atPath: partial.path) }
        session.close()
        XCTAssertEqual(handler.failures.map(\.category), [.cancelled], "close reports the download as cancelled")
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path), "partial files are removed")
    }

    func testCloseWhileDestinationIsPendingCancelsDownload() async throws {
        let handler = GatedDownloadHandler()
        let session = try await loadStart { $0.downloads = HybridWebDownloadPolicy(isEnabled: true, maxBytes: nil) }
        session.downloadHandler = handler
        try await click("streaming", in: session)
        try await handler.asked.value()
        session.close()
        XCTAssertEqual(handler.failures.map(\.category), [.cancelled], "close reports the download as cancelled")
        handler.gate.send()
        try await handler.answered.value()
        await Task.yield()
        XCTAssertEqual(handler.failures.count, 1, "the download is reported once")
        let file = handler.directory.appendingPathComponent("streaming.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "a destination decided after close is not used")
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
                throw ConditionTimeout(description: "timed out waiting until \(description)")
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func assertDownloadIsRefusedAsTooLarge(link: String, fileName: String) async throws {
        let handler = FakeDownloadHandler()
        let session = try await loadStart { $0.downloads = HybridWebDownloadPolicy(isEnabled: true, maxBytes: 1_024) }
        session.downloadHandler = handler
        try await click(link, in: session)
        do {
            let url = try await handler.finished.value()
            XCTFail("a download over the limit must not finish: \(url)")
        } catch let error as HybridWebError {
            XCTAssertEqual(error.domain, "HybridWebDownload")
            XCTAssertEqual(error.code, 1)
        }
        let leftover = handler.directory.appendingPathComponent(fileName)
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path), "partial files are removed")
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

private struct ConditionTimeout: Error, CustomStringConvertible {
    let description: String
}

/// Saves downloads like ``FakeDownloadHandler`` but only answers `destination` once `gate` is sent.
@MainActor
private final class GatedDownloadHandler: HybridWebDownloadHandling {
    let directory: URL
    let asked = TestSignal<Void>()
    let gate = TestSignal<Void>()
    let answered = TestSignal<Void>()
    private(set) var failures: [HybridWebError] = []

    init() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func destination(forSuggestedFilename filename: String, response: URLResponse, session: HybridWebSession) async -> URL? {
        asked.send()
        _ = try? await gate.value(timeout: 30)
        answered.send()
        return directory.appendingPathComponent(filename)
    }

    func downloadDidFinish(at fileURL: URL, session: HybridWebSession) {}

    func downloadDidFail(_ error: HybridWebError, session: HybridWebSession) {
        failures.append(error)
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
