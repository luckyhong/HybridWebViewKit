import HybridWebBridgeTesting
import HybridWebCore
import HybridWebRuntime
import HybridWebTestSupport
import XCTest

/// Calls, handshakes and replies through the public harness, as a plugin author would write them.
@MainActor
final class HybridWebBridgeTestHarnessCallTests: XCTestCase {
    private let app = HybridWebOrigin(scheme: "https", host: "app.test")!
    private let other = HybridWebOrigin(scheme: "https", host: "other.test")!
    private var greeting: GreetingPlugin!
    private var vault: VaultPlugin!
    private var harnesses: [HybridWebBridgeTestHarness] = []

    override func setUp() async throws {
        try await super.setUp()
        greeting = GreetingPlugin()
        vault = VaultPlugin()
    }

    override func tearDown() async throws {
        harnesses.forEach { $0.close() }
        harnesses.removeAll()
        try await super.tearDown()
    }

    /// A harness whose rules grant `https://app.test`'s main frame the `greeting` namespace only.
    private func makeHarness(limits: HybridWebBridgeLimits = .default) throws -> HybridWebBridgeTestHarness {
        let harness = try HybridWebBridgeTestHarness(
            accessRules: [HybridWebBridgeAccessRule(origin: .exact(app), methods: .namespaces(["greeting"]))],
            limits: limits,
            plugins: [greeting, vault]
        )
        harnesses.append(harness)
        return harness
    }

    // MARK: - Session

    func testHarnessOwnsAnUnloadedHybridSession() throws {
        let harness = try makeHarness()
        XCTAssertTrue(greeting.attachedSession === harness.session)
        XCTAssertEqual(harness.session.state.phase, .idle)
        XCTAssertNil(harness.session.webView.window)
        XCTAssertNil(harness.session.webView.url)
        XCTAssertEqual(harness.session.configuration.mode.kind, .hybrid)
        XCTAssertTrue(harness.handshakesAutomatically)
    }

    func testConfigurationErrorsSurface() throws {
        XCTAssertThrowsError(try HybridWebBridgeTestHarness(accessRules: [], plugins: [])) { error in
            XCTAssertEqual(error as? HybridWebConfigurationError, .bridgeWithoutAccessRules)
        }
        // The full initializer runs the session's own validation, including the trusted initial origin.
        let bridge = HybridWebBridgeConfiguration(accessRules: [HybridWebBridgeAccessRule(origin: .exact(app))])
        let untrusted = HybridWebSessionConfiguration.hybrid(URL(string: "https://other.test/")!, bridge: bridge)
        XCTAssertThrowsError(try HybridWebBridgeTestHarness(configuration: untrusted, plugins: [])) { error in
            XCTAssertEqual(error as? HybridWebConfigurationError, .initialOriginNotTrusted("https://other.test"))
        }
        let trusted = HybridWebSessionConfiguration.hybrid(URL(string: "https://app.test/")!, bridge: bridge)
        let harness = try HybridWebBridgeTestHarness(configuration: trusted, plugins: [greeting])
        harnesses.append(harness)
        XCTAssertEqual(harness.session.state.phase, .idle)
    }

    // MARK: - Authorization

    func testAuthorizationByOriginFrameAndMethod() async throws {
        let harness = try makeHarness()
        let hello = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(app))
        XCTAssertEqual(hello.result, ["text": "Hello, Ada"])
        XCTAssertNil(hello.error)
        let reply = try await harness.callResult(
            "greeting.hello",
            params: ["name": "Grace"],
            from: .main(app),
            as: GreetingPlugin.Reply.self
        )
        XCTAssertEqual(reply, GreetingPlugin.Reply(text: "Hello, Grace"))

        let refused: [HybridWebBridgeTestFrame] = [.main(other), .subframe(app), .opaque(), .opaque(isMainFrame: true)]
        for frame in refused {
            let response = await harness.call("greeting.hello", params: ["name": "Eve"], from: frame)
            XCTAssertEqual(response.errorCode, .notAuthorized, "\(frame)")
            XCTAssertNil(response.result)
        }
        let ungranted = await harness.call("vault.read", from: .main(app))
        XCTAssertEqual(ungranted.errorCode, .notAuthorized)
        XCTAssertEqual(greeting.calledMethods, ["hello", "hello"])
        XCTAssertEqual(vault.readCount, 0)

        do {
            _ = try await harness.callResult("vault.read", from: .main(app), as: String.self)
            XCTFail("vault.read must be refused")
        } catch let error as HybridWebBridgeError {
            XCTAssertEqual(error.code, .notAuthorized)
        }
    }

    // MARK: - Handshake

    func testAutomaticHandshake() async throws {
        let harness = try makeHarness()
        let first = await harness.call("greeting.echo", params: ["n": 1], from: .main(app))
        XCTAssertEqual(first.id, "t1")
        XCTAssertEqual(first.result, ["n": 1])
        let second = await harness.call("greeting.echo", from: .main(app))
        XCTAssertEqual(second.id, "t2")
        XCTAssertEqual(second.result, .null)
        let named = await harness.call("greeting.echo", params: "hi", from: .main(app), id: "mine")
        XCTAssertEqual(named.id, "mine")
        XCTAssertEqual(named.result, "hi")
        XCTAssertEqual(
            HybridWebBridgeResponse.decode(wireText: named.wireText),
            .success(id: "mine", "hi")
        )
        // An explicit handshake lists what the frame may use, like the SDK sees it.
        let handshake = try await harness.handshake(from: .main(app))
        XCTAssertEqual(handshake.version, .current)
        XCTAssertEqual(handshake.methods, ["greeting.big", "greeting.echo", "greeting.hello", "greeting.stall"])
        XCTAssertEqual(handshake.events, [])
    }

    func testManualHandshakeRequired() async throws {
        let harness = try makeHarness()
        harness.handshakesAutomatically = false
        let before = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(app))
        XCTAssertEqual(before.errorCode, .handshakeRequired)
        XCTAssertTrue(greeting.calledMethods.isEmpty)

        do {
            _ = try await harness.handshake(from: .main(other))
            XCTFail("other.test must not complete the handshake")
        } catch {
            XCTAssertEqual(error.code, .notAuthorized)
        }
        do {
            _ = try await harness.handshake(from: .main(app), versions: [HybridWebBridgeProtocolVersion(major: 2, minor: 0)])
            XCTFail("2.0 must not be negotiated")
        } catch {
            XCTAssertEqual(error.code, .versionMismatch)
        }

        let handshake = try await harness.handshake(from: .main(app))
        XCTAssertEqual(handshake.version, .current)
        let after = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(app))
        XCTAssertEqual(after.result, ["text": "Hello, Ada"])
    }

    // MARK: - Parameters

    func testInvalidParamsNamesParameterOnly() async throws {
        let harness = try makeHarness()
        let response = await harness.call("greeting.hello", params: ["name": 42], from: .main(app))
        XCTAssertEqual(response.errorCode, .invalidParams)
        let message = try XCTUnwrap(response.error?.message)
        XCTAssertTrue(message.contains("name"), message)
        XCTAssertFalse(message.contains("42"), message)
        XCTAssertFalse(response.wireText.contains("42"), response.wireText)
    }

    func testUnencodableParamsAreInvalidParams() async throws {
        struct Measurement: Encodable {
            var value: Double
        }
        let harness = try makeHarness()
        let response = await harness.call("greeting.echo", params: Measurement(value: .nan), from: .main(app))
        XCTAssertEqual(response.errorCode, .invalidParams)
        XCTAssertEqual(response.id, "t1")
        let message = try XCTUnwrap(response.error?.message)
        XCTAssertTrue(message.contains("params"), message)
        XCTAssertFalse(message.lowercased().contains("nan"), message)
        XCTAssertFalse(response.wireText.lowercased().contains("nan"), response.wireText)
        XCTAssertEqual(HybridWebBridgeResponse.decode(wireText: response.wireText)?.outcome, response.outcome)
        XCTAssertTrue(greeting.calledMethods.isEmpty)
        XCTAssertEqual(harness.pendingRequestCount, 0)

        let encodable = await harness.call("greeting.echo", params: Measurement(value: 1.5), from: .main(app))
        XCTAssertEqual(encodable.result, ["value": 1.5])
    }

    // MARK: - Host authorization, limits and lifecycle

    func testHostAuthorizerRejects() async throws {
        let harness = try makeHarness()
        harness.session.bridgeAuthorizer = FixedAuthorizer(allows: false)
        let response = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(app))
        XCTAssertEqual(response.errorCode, .rejectedByHost)
        XCTAssertTrue(greeting.calledMethods.isEmpty)

        harness.session.bridgeAuthorizer = FixedAuthorizer(allows: true)
        let allowed = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(app))
        XCTAssertEqual(allowed.result, ["text": "Hello, Ada"])
    }

    func testTimeoutWithShortRequestTimeout() async throws {
        let harness = try makeHarness(limits: HybridWebBridgeLimits(requestTimeout: 0.1))
        let response = await harness.call("greeting.stall", from: .main(app))
        XCTAssertEqual(response.errorCode, .timeout)
        XCTAssertEqual(harness.pendingRequestCount, 0)
    }

    func testDuplicateIdIsRejected() async throws {
        let harness = try makeHarness()
        let first = harness.start("greeting.stall", from: .main(app), id: "dup")
        XCTAssertFalse(first.isAnswered)
        XCTAssertEqual(harness.pendingRequestCount, 1)

        let second = harness.start("greeting.stall", from: .main(app), id: "dup")
        XCTAssertTrue(second.isAnswered)
        let duplicate = await second.response
        XCTAssertEqual(duplicate.id, "dup")
        XCTAssertEqual(duplicate.errorCode, .invalidMessage)
        XCTAssertEqual(duplicate.error?.message, "Duplicate id")
        XCTAssertFalse(first.isAnswered)
        XCTAssertEqual(harness.pendingRequestCount, 1)

        harness.close()
        let cancelled = await first.response
        XCTAssertTrue(first.isAnswered)
        XCTAssertEqual(cancelled.id, "dup")
        XCTAssertEqual(cancelled.errorCode, .cancelled)
        XCTAssertEqual(harness.pendingRequestCount, 0)
    }

    func testOversizedResultBecomesPayloadTooLarge() async throws {
        let harness = try makeHarness(limits: HybridWebBridgeLimits(maxMessageBytes: 1024))
        let response = await harness.call("greeting.big", from: .main(app))
        XCTAssertEqual(greeting.calledMethods, ["big"])
        XCTAssertEqual(response.errorCode, .payloadTooLarge)
        XCTAssertLessThanOrEqual(response.wireText.utf8.count, 1024)
    }

    func testCallAfterCloseIsCancelled() async throws {
        let harness = try makeHarness()
        harness.close()
        XCTAssertEqual(harness.session.state.phase, .closed)
        XCTAssertEqual(greeting.detachCount, 1)
        let response = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(app))
        XCTAssertEqual(response.errorCode, .cancelled)
        harness.handshakesAutomatically = false
        let withoutHandshake = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(app))
        XCTAssertEqual(withoutHandshake.errorCode, .cancelled)
        XCTAssertTrue(greeting.calledMethods.isEmpty)
        harness.close()
        XCTAssertEqual(greeting.detachCount, 1)
    }

    func testSendRawMalformedJSON() async throws {
        let harness = try makeHarness()
        let text = await harness.sendRaw("{", from: .main(app))
        let response = try XCTUnwrap(HybridWebBridgeResponse.decode(wireText: text))
        guard case .failure(let error) = response.outcome else {
            return XCTFail("Malformed JSON must be refused: \(text)")
        }
        XCTAssertEqual(error.code, .invalidMessage)
        // Raw messages are not handshaken for the caller.
        let call = await harness.sendRaw(#"{"type":"request","id":"r1","method":"greeting.echo"}"#, from: .main(app))
        XCTAssertEqual(HybridWebBridgeResponse.decode(wireText: call)?.outcome, .failure(HybridWebBridgeError(.handshakeRequired)))
    }

    func testReleasingHarnessClosesSession() async throws {
        let session: HybridWebSession
        weak var released: HybridWebBridgeTestHarness?
        do {
            let harness = try HybridWebBridgeTestHarness(
                accessRules: [HybridWebBridgeAccessRule(origin: .exact(app))],
                plugins: [greeting]
            )
            session = harness.session
            released = harness
        }
        XCTAssertNil(released)

        try await session.waitForState(timeout: 5) { $0.phase == .closed }
        XCTAssertEqual(greeting.detachCount, 1)
    }
}
