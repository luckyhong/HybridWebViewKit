@_spi(HybridWebUnsafe) import HybridWebRuntime
import HybridWebCore
import HybridWebTestSupport
import XCTest

/// The bridge in a real web view. The test server's origin is trusted; a second server on another
/// port is a different, untrusted origin.
@MainActor
final class HybridWebBridgeIntegrationTests: RuntimeTestCase {
    private var untrusted: LocalHTTPServer!
    private var plugin: TestBridgePlugin!

    override func setUp() async throws {
        try await super.setUp()
        untrusted = LocalHTTPServer()
        try await untrusted.start()
        plugin = TestBridgePlugin()
        server.route("/app", response: .html("<title>App</title><p>app</p>"))
        untrusted.route("/page", response: .html("<title>Other</title><p>other</p>"))
    }

    override func tearDown() async throws {
        untrusted.stop()
        untrusted = nil
        plugin = nil
        try await super.tearDown()
    }

    private var trustedOrigin: HybridWebOrigin {
        HybridWebOrigin(url: server.url("/"))!
    }

    private func hybridConfiguration(
        _ path: String,
        frames: HybridWebBridgeFrameScope = .mainFrameOnly
    ) -> HybridWebSessionConfiguration {
        let bridge = HybridWebBridgeConfiguration(accessRules: [
            HybridWebBridgeAccessRule(origin: .exact(trustedOrigin), frames: frames),
        ])
        var configuration = HybridWebSessionConfiguration.hybrid(server.url(path), bridge: bridge)
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        return configuration
    }

    private func loadedSession(_ path: String = "/app", frames: HybridWebBridgeFrameScope = .mainFrameOnly) async throws -> HybridWebSession {
        let session = try makeSession(hybridConfiguration(path, frames: frames), plugins: [plugin])
        session.load()
        try await session.waitForFinish()
        return session
    }

    private func js(_ body: String, in session: HybridWebSession) async throws -> HybridWebJSONValue {
        try await session.callAsyncJavaScriptForTesting(body)
    }

    // MARK: - Trusted pages

    func testTrustedPageGetsTheSDKAndCallsPlugins() async throws {
        let session = try await loadedSession()
        XCTAssertTrue(session.state.isTrusted)
        let ready = try await js(
            "const info = await HybridWeb.ready(); return [info.version, info.methods.includes('test.echo'), info.events];",
            in: session
        )
        XCTAssertEqual(ready, ["1.0", true, ["test.changed"]])
        let result1 = try await js("return await HybridWeb.call('test.echo', {a: [1, 'b']});", in: session)
        XCTAssertEqual(result1, ["a": [1, "b"]])
        let result2 = try await js("return await HybridWeb.call('test.sum', {a: 2, b: 40});", in: session)
        XCTAssertEqual(result2, 42)
        let failure = try await js(
            "try { await HybridWeb.call('test.fail'); return 'resolved'; } catch (e) { return [e.code, e instanceof HybridWeb.HybridWebError]; }",
            in: session
        )
        XCTAssertEqual(failure, ["test.custom", true])
    }

    // MARK: - Untrusted pages

    func testUntrustedMainFrameHasNoSDKAndIsRefused() async throws {
        let session = try await loadedSession()
        session.webView.load(URLRequest(url: untrusted.url("/page")))
        try await session.waitForState { $0.phase == .finished && $0.pageTitle == "Other" }
        XCTAssertFalse(session.state.isTrusted)
        let result3 = try await js("return typeof window.HybridWeb;", in: session)
        XCTAssertEqual(result3, "undefined")
        // Posting directly, even claiming the trusted origin, is refused.
        let code = try await js(
            """
            const reply = await window.webkit.messageHandlers.hybridWebBridge.postMessage(JSON.stringify(
              {type: 'handshake', id: 'h1', versions: ['1.0'], origin: '\(trustedOrigin)'}));
            return JSON.parse(reply).error.code;
            """,
            in: session
        )
        XCTAssertEqual(code, "not_authorized")
    }

    func testRedirectToUntrustedOriginLeavesTheSDKOut() async throws {
        server.route("/redirect", response: .redirect(to: untrusted.url("/page").absoluteString))
        let session = try await loadedSession("/redirect")
        // `<title>` may arrive after the load finished.
        try await session.waitForState { $0.pageTitle == "Other" }
        let result4 = try await js("return typeof window.HybridWeb;", in: session)
        XCTAssertEqual(result4, "undefined")

        // Coming back to the trusted origin injects it again.
        session.webView.load(URLRequest(url: server.url("/app")))
        try await session.waitForState { $0.phase == .finished && $0.pageTitle == "App" }
        let result5 = try await js("return await HybridWeb.call('test.echo', 'back');", in: session)
        XCTAssertEqual(result5, "back")
    }

    // MARK: - Frames

    /// A frame that posts a handshake and a request claiming the trusted origin, then reports the
    /// outcome codes to its parent.
    private func frameProbe() -> String {
        """
        <script>
        const post = (message) => window.webkit.messageHandlers.hybridWebBridge
          .postMessage(JSON.stringify(message)).then(JSON.parse);
        Promise.all([
          post({type: 'handshake', id: 'h1', versions: ['1.0'], origin: '\(trustedOrigin)'}),
          post({type: 'request', id: 'r1', method: 'test.echo', params: 1, origin: '\(trustedOrigin)'})
        ]).then((replies) => parent.postMessage(
          JSON.stringify(replies.map((reply) => reply.ok ? 'ok' : reply.error.code)), '*'));
        </script>
        """
    }

    private func frameResult(frameURL: URL, frames: HybridWebBridgeFrameScope) async throws -> HybridWebJSONValue {
        server.route("/parent", response: .html("""
        <title>Parent</title>
        <script>window.frameResult = new Promise((resolve) => addEventListener('message', (e) => resolve(e.data)));</script>
        <iframe src="\(frameURL.absoluteString)"></iframe>
        """))
        let session = try await loadedSession("/parent", frames: frames)
        return try await js("return await window.frameResult;", in: session)
    }

    func testSameOriginFrameNeedsAnAllFramesRule() async throws {
        server.route("/frame", response: .html(frameProbe()))
        let result6 = try await frameResult(frameURL: server.url("/frame"), frames: .mainFrameOnly)
        XCTAssertEqual(result6, #"["not_authorized","not_authorized"]"#)
    }

    func testSameOriginFrameWithAllFramesRuleIsServed() async throws {
        server.route("/frame", response: .html(frameProbe()))
        let result7 = try await frameResult(frameURL: server.url("/frame"), frames: .allFrames)
        XCTAssertEqual(result7, #"["ok","ok"]"#)
    }

    func testUntrustedFrameCannotClaimTheTrustedOrigin() async throws {
        untrusted.route("/frame", response: .html(frameProbe()))
        let result8 = try await frameResult(frameURL: untrusted.url("/frame"), frames: .allFrames)
        XCTAssertEqual(result8, #"["not_authorized","not_authorized"]"#)
    }

    // MARK: - Lifecycle

    func testPendingCallsAreCancelledWhenThePageNavigates() async throws {
        server.route("/next", response: .html("<title>Next</title>"))
        let session = try await loadedSession()
        _ = try await js("window.pending = HybridWeb.call('test.slow'); return true;", in: session)
        try await plugin.slowStarted.value()
        session.webView.load(URLRequest(url: server.url("/next")))
        try await plugin.slowCancelled.value()
        try await session.waitForState { $0.phase == .finished && $0.pageTitle == "Next" }
        // The new document shakes hands again and works.
        let result9 = try await js("return await HybridWeb.call('test.echo', 1);", in: session)
        XCTAssertEqual(result9, 1)
    }

    func testClosingTheSessionCancelsCallsAndReleasesIt() async throws {
        weak var weakSession: HybridWebSession?
        do {
            let session = try HybridWebSession(configuration: hybridConfiguration("/app"), plugins: [plugin])
            weakSession = session
            session.load()
            try await session.waitForFinish()
            _ = try await js("HybridWeb.call('test.slow'); return true;", in: session)
            try await plugin.slowStarted.value()
            session.close()
            try await plugin.slowCancelled.value()
        }
        for _ in 0..<40 where weakSession != nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertNil(weakSession)
    }

    // MARK: - Events

    func testEventsArriveVerbatimAndOnlyWhenDeclared() async throws {
        let session = try await loadedSession()
        _ = try await js(
            "await HybridWeb.ready(); window.received = []; HybridWeb.on('test.changed', (d) => window.received.push(d)); return true;",
            in: session
        )
        let payload = #"'); alert(1); //</script>"#
        XCTAssertTrue(session.emit(HybridWebBridgeEvent(namespace: "test", name: "changed", data: ["text": .string(payload)])))
        XCTAssertFalse(session.emit(HybridWebBridgeEvent(namespace: "test", name: "undeclared")))
        let received = try await js(
            """
            for (let i = 0; i < 100 && window.received.length === 0; i++) {
              await new Promise((resolve) => setTimeout(resolve, 20));
            }
            return window.received;
            """,
            in: session
        )
        XCTAssertEqual(received, [["text": .string(payload)]])
    }

    func testEventsAreNotSentToUntrustedPages() async throws {
        let session = try await loadedSession()
        session.webView.load(URLRequest(url: untrusted.url("/page")))
        try await session.waitForState { $0.phase == .finished && $0.pageTitle == "Other" }
        XCTAssertFalse(session.emit(HybridWebBridgeEvent(namespace: "test", name: "changed")))
    }
}
