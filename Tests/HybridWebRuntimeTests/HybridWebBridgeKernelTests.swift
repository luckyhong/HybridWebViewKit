import HybridWebCore
@testable import HybridWebRuntime
import HybridWebTestSupport
import XCTest

/// The bridge kernel without WebKit: every message gets exactly one reply with the right code.
@MainActor
final class HybridWebBridgeKernelTests: XCTestCase {
    private let app = HybridWebOrigin(scheme: "https", host: "app.test")!
    private let widget = HybridWebOrigin(scheme: "https", host: "widget.test")!
    private let other = HybridWebOrigin(scheme: "https", host: "other.test")!
    private var plugin: TestBridgePlugin!
    private var events: [HybridWebEvent] = []

    override func setUp() async throws {
        try await super.setUp()
        plugin = TestBridgePlugin()
        events = []
    }

    private func makeKernel(limits: HybridWebBridgeLimits = .default) throws -> HybridWebBridgeKernel {
        let configuration = HybridWebBridgeConfiguration(
            accessRules: [
                HybridWebBridgeAccessRule(origin: .exact(app), frames: .mainFrameOnly, methods: .all),
                HybridWebBridgeAccessRule(origin: .exact(widget), frames: .allFrames, methods: .methods(["test.echo"])),
            ],
            limits: limits
        )
        let kernel = HybridWebBridgeKernel(configuration: configuration, registry: try HybridWebBridgeRegistry(plugins: [plugin]))
        kernel.record = { [weak self] in self?.events.append($0) }
        return kernel
    }

    private func frame(_ origin: HybridWebOrigin?, main: Bool = true) -> HybridWebBridgeFrame {
        HybridWebBridgeFrame(origin: origin, isMainFrame: main)
    }

    /// Sends a message and waits for its single reply.
    @discardableResult
    private func send(
        _ message: HybridWebJSONValue,
        to kernel: HybridWebBridgeKernel,
        from frame: HybridWebBridgeFrame? = nil
    ) async throws -> HybridWebJSONValue {
        try await send(body: message.jsonString(), to: kernel, from: frame)
    }

    private func send(body: Any, to kernel: HybridWebBridgeKernel, from frame: HybridWebBridgeFrame? = nil) async throws -> HybridWebJSONValue {
        let reply = TestSignal<String>()
        var replies = 0
        kernel.receive(body, from: frame ?? self.frame(app)) { text in
            replies += 1
            reply.send(text)
        }
        let text = try await reply.value(timeout: 5)
        XCTAssertEqual(replies, 1)
        return try HybridWebJSONValue.parse(text, maxBytes: 1 << 20, maxDepth: 64)
    }

    private func handshake(_ kernel: HybridWebBridgeKernel, from frame: HybridWebBridgeFrame? = nil) async throws -> HybridWebJSONValue {
        try await send(["type": "handshake", "id": "h1", "versions": ["1.0"]], to: kernel, from: frame)
    }

    private func request(_ method: String, id: String = "r1", params: HybridWebJSONValue? = nil) -> HybridWebJSONValue {
        var message: HybridWebJSONValue = ["type": "request", "id": .string(id), "method": .string(method)]
        if let params, case .object(var members) = message {
            members["params"] = params
            message = .object(members)
        }
        return message
    }

    private func errorCode(_ reply: HybridWebJSONValue) -> String? {
        reply["error"]?["code"]?.stringValue
    }

    // MARK: - Handshake and authorization

    func testHandshakeListsWhatTheFrameMayUse() async throws {
        let kernel = try makeKernel()
        let main = try await handshake(kernel)
        XCTAssertEqual(main["ok"], true)
        XCTAssertEqual(main["result"]?["version"], "1.0")
        let methods = main["result"]?["methods"]?.arrayValue?.compactMap(\.stringValue)
        XCTAssertEqual(methods, ["test.big", "test.crash", "test.echo", "test.fail", "test.origin", "test.slow", "test.sum"])
        XCTAssertEqual(main["result"]?["events"], ["test.changed"])
        XCTAssertEqual(kernel.mainFrameProtocolVersion, .current)

        let widgetFrame = try await handshake(kernel, from: frame(widget, main: false))
        XCTAssertEqual(widgetFrame["result"]?["methods"], ["test.echo"])
        XCTAssertEqual(widgetFrame["result"]?["events"], ["test.changed"])
    }

    func testUntrustedOpaqueAndDisallowedFramesAreRefused() async throws {
        let kernel = try makeKernel()
        for refused in [frame(other), frame(nil), frame(app, main: false)] {
            let reply = try await handshake(kernel, from: refused)
            XCTAssertEqual(errorCode(reply), "not_authorized", "\(refused)")
            let call = try await send(request("test.echo"), to: kernel, from: refused)
            XCTAssertEqual(errorCode(call), "not_authorized", "\(refused)")
        }
        // A widget frame may use only the methods its rule grants.
        try await handshake(kernel, from: frame(widget, main: false))
        let sum = try await send(request("test.sum", params: ["a": 1, "b": 2]), to: kernel, from: frame(widget, main: false))
        XCTAssertEqual(errorCode(sum), "not_authorized")
        XCTAssertTrue(events.contains(.bridgeMessageRejected(origin: "https://other.test", method: nil, errorCode: .notAuthorized)))
    }

    func testOriginReportedByThePageIsIgnored() async throws {
        let kernel = try makeKernel()
        let spoofed: HybridWebJSONValue = ["type": "handshake", "id": "h1", "versions": ["1.0"], "origin": "https://app.test"]
        let reply1 = try await send(spoofed, to: kernel, from: frame(other))
        XCTAssertEqual(errorCode(reply1), "not_authorized")
        try await handshake(kernel)
        let reply = try await send(request("test.origin"), to: kernel)
        XCTAssertEqual(reply["result"], "https://app.test")
    }

    func testRequestsNeedAHandshakeWithACommonVersion() async throws {
        let kernel = try makeKernel()
        let reply2 = try await send(request("test.echo"), to: kernel)
        XCTAssertEqual(errorCode(reply2), "handshake_required")
        let mismatch = try await send(["type": "handshake", "id": "h1", "versions": ["2.0"]], to: kernel)
        XCTAssertEqual(errorCode(mismatch), "version_mismatch")
        XCTAssertNil(kernel.mainFrameProtocolVersion)
    }

    func testInvalidMessagesAreAnswered() async throws {
        let kernel = try makeKernel()
        let notText = try await send(body: ["type": "handshake"], to: kernel)
        XCTAssertEqual(errorCode(notText), "invalid_message")
        let malformed = try await send(body: "{", to: kernel)
        XCTAssertEqual(errorCode(malformed), "invalid_message")
        let badID = try await send(body: #"{"type":"request","id":"r 1","method":"test.echo"}"#, to: kernel)
        XCTAssertEqual(errorCode(badID), "invalid_message")
    }

    // MARK: - Dispatch

    func testMethodsResultsAndErrors() async throws {
        let kernel = try makeKernel()
        kernel.tracesRequests = true
        try await handshake(kernel)
        let reply3 = try await send(request("test.echo", params: ["a": [1, true]]), to: kernel)["result"]
        XCTAssertEqual(reply3, ["a": [1, true]])
        let reply4 = try await send(request("test.sum", params: ["a": 2, "b": 3]), to: kernel)["result"]
        XCTAssertEqual(reply4, 5)

        let badParams = try await send(request("test.sum", params: ["a": "x", "b": 3]), to: kernel)
        XCTAssertEqual(errorCode(badParams), "invalid_params")
        XCTAssertEqual(badParams["error"]?["message"], "Parameter 'a' has the wrong type")
        let reply5 = try await send(request("test.sum"), to: kernel)
        XCTAssertEqual(errorCode(reply5), "invalid_params")

        let custom = try await send(request("test.fail"), to: kernel)
        XCTAssertEqual(errorCode(custom), "test.custom")
        XCTAssertEqual(custom["error"]?["message"], "custom failure")

        let crash = try await send(request("test.crash"), to: kernel)
        XCTAssertEqual(errorCode(crash), "internal_error")
        XCTAssertFalse(crash.jsonString().contains("internal-detail"), "internal errors must not leak details")

        let reply6 = try await send(request("test.missing"), to: kernel)
        XCTAssertEqual(errorCode(reply6), "method_not_found")
        let failure = events.contains { event in
            if case .bridgeRequestCompleted("test.fail", _, "test.custom") = event { true } else { false }
        }
        XCTAssertTrue(failure, "completed requests are recorded with their error code")
    }

    func testCompletedRequestsAreTracedOnlyWhenEnabled() async throws {
        let kernel = try makeKernel()
        try await handshake(kernel)
        try await send(request("test.echo", params: ["x": 1]), to: kernel)
        XCTAssertFalse(events.contains { event in
            if case .bridgeRequestCompleted = event { true } else { false }
        }, "requests are not traced unless the debug option asks for it")

        kernel.tracesRequests = true
        try await send(request("test.echo", id: "r2", params: ["x": 1]), to: kernel)
        XCTAssertTrue(events.contains { event in
            if case .bridgeRequestCompleted("test.echo", _, nil) = event { true } else { false }
        })
    }

    func testRejectionsAreReportedWithoutTracing() async throws {
        let kernel = try makeKernel()
        XCTAssertFalse(kernel.tracesRequests)
        try await send(request("test.echo"), to: kernel, from: frame(other))
        XCTAssertTrue(events.contains { event in
            if case .bridgeMessageRejected("https://other.test", _, .notAuthorized) = event { true } else { false }
        }, "rejections are security signals and are always reported")
    }

    func testHostAuthorizerRunsAfterAccessRules() async throws {
        let kernel = try makeKernel()
        let authorizer = TestBridgeAuthorizer(allows: false)
        kernel.hostAuthorizer = authorizer
        try await handshake(kernel)
        let reply7 = try await send(request("test.echo"), to: kernel)
        XCTAssertEqual(errorCode(reply7), "rejected_by_host")
        let reply8 = try await send(request("test.echo"), to: kernel, from: frame(other))
        XCTAssertEqual(errorCode(reply8), "not_authorized")
        XCTAssertEqual(authorizer.checkedMethods, ["test.echo"])
        authorizer.allows = true
        let reply9 = try await send(request("test.echo", id: "r2", params: 1), to: kernel)["result"]
        XCTAssertEqual(reply9, 1)
    }

    // MARK: - Limits

    func testDuplicateIDsPendingLimitAndRate() async throws {
        var clock: TimeInterval = 100
        let kernel = try makeKernel(limits: HybridWebBridgeLimits(maxPendingRequests: 2, maxRequestsPerSecond: 3))
        kernel.now = { clock }
        try await handshake(kernel)

        kernel.receive(request("test.slow", id: "s1").jsonString(), from: frame(app)) { _ in }
        try await plugin.slowStarted.value()
        let reply10 = try await send(request("test.echo", id: "s1"), to: kernel)
        XCTAssertEqual(errorCode(reply10), "invalid_message")
        kernel.receive(request("test.slow", id: "s2").jsonString(), from: frame(app)) { _ in }
        XCTAssertEqual(kernel.pendingRequestCount, 2)
        let reply11 = try await send(request("test.echo", id: "s3"), to: kernel)
        XCTAssertEqual(errorCode(reply11), "rate_limited")

        kernel.mainFrameDidChangeDocument()
        try await handshake(kernel)
        // Two requests were admitted in this second; one more fits, the next does not.
        let reply12 = try await send(request("test.echo", id: "a", params: 1), to: kernel)["result"]
        XCTAssertEqual(reply12, 1)
        let reply13 = try await send(request("test.echo", id: "b"), to: kernel)
        XCTAssertEqual(errorCode(reply13), "rate_limited")
        clock += 1.5
        let reply14 = try await send(request("test.echo", id: "c", params: 2), to: kernel)["result"]
        XCTAssertEqual(reply14, 2)
    }

    func testOversizedMessagesAndResults() async throws {
        let kernel = try makeKernel(limits: HybridWebBridgeLimits(maxMessageBytes: 300, maxNestingDepth: 4))
        try await handshake(kernel)
        let large = try await send(request("test.echo", params: .string(String(repeating: "y", count: 400))), to: kernel)
        XCTAssertEqual(errorCode(large), "payload_too_large")
        let deep = try await send(request("test.echo", params: [[[[[1]]]]]), to: kernel)
        XCTAssertEqual(errorCode(deep), "payload_too_large")
        let reply15 = try await send(request("test.big"), to: kernel)
        XCTAssertEqual(errorCode(reply15), "payload_too_large")
    }

    func testRequestsTimeOutAndAreCancelled() async throws {
        let kernel = try makeKernel(limits: HybridWebBridgeLimits(requestTimeout: 0.2))
        try await handshake(kernel)
        let reply16 = try await send(request("test.slow"), to: kernel)
        XCTAssertEqual(errorCode(reply16), "timeout")
        try await plugin.slowCancelled.value()
        XCTAssertEqual(kernel.pendingRequestCount, 0)
    }

    // MARK: - Lifecycle

    func testNewDocumentCancelsPendingRequestsAndNeedsANewHandshake() async throws {
        let kernel = try makeKernel()
        try await handshake(kernel)
        let reply = TestSignal<String>()
        kernel.receive(request("test.slow").jsonString(), from: frame(app)) { reply.send($0) }
        try await plugin.slowStarted.value()

        kernel.mainFrameDidChangeDocument()
        let cancelled = try HybridWebJSONValue.parse(try await reply.value(), maxBytes: 1024, maxDepth: 8)
        XCTAssertEqual(errorCode(cancelled), "cancelled")
        try await plugin.slowCancelled.value()
        XCTAssertEqual(kernel.pendingRequestCount, 0)
        let reply17 = try await send(request("test.echo"), to: kernel)
        XCTAssertEqual(errorCode(reply17), "handshake_required")
        XCTAssertTrue(events.contains(.bridgeAvailabilityChanged(origin: nil, isAvailable: false, protocolVersion: nil)))
    }

    func testCloseCancelsEverythingAndAnswersLaterMessages() async throws {
        let kernel = try makeKernel()
        try await handshake(kernel)
        kernel.receive(request("test.slow").jsonString(), from: frame(app)) { _ in }
        try await plugin.slowStarted.value()
        kernel.close()
        try await plugin.slowCancelled.value()
        let reply18 = try await handshake(kernel)
        XCTAssertEqual(errorCode(reply18), "cancelled")
    }

    // MARK: - Events

    func testEventsNeedDeclarationHandshakeAndGrant() async throws {
        let kernel = try makeKernel()
        let changed = HybridWebBridgeEvent(namespace: "test", name: "changed", data: ["text": "\"); alert(1); //"])
        XCTAssertNil(kernel.eventMessage(for: changed), "before the handshake")
        try await handshake(kernel)
        XCTAssertNil(kernel.eventMessage(for: HybridWebBridgeEvent(namespace: "test", name: "undeclared")))
        let message = try XCTUnwrap(kernel.eventMessage(for: changed))
        XCTAssertEqual(message.origin, app)
        let decoded = try HybridWebJSONValue.parse(message.text, maxBytes: 1024, maxDepth: 8)
        XCTAssertEqual(decoded, changed.jsonValue)
        kernel.mainFrameDidChangeDocument()
        XCTAssertNil(kernel.eventMessage(for: changed), "after the document changed")
    }

    // MARK: - Registration

    func testPluginRegistrationIsValidated() throws {
        struct Plugin: HybridWebBridgePlugin {
            var namespace: String
            var methods: [HybridWebBridgeMethod]
            var events: [String] = []
        }
        let echo = HybridWebBridgeMethod.raw("echo") { $0.params }
        let invalid: [([any HybridWebBridgePlugin], String)] = [
            ([Plugin(namespace: "Bad", methods: [])], "Bad"),
            ([Plugin(namespace: "a", methods: []), Plugin(namespace: "a", methods: [])], "a"),
            ([Plugin(namespace: "a", methods: [echo, echo])], "a.echo"),
            ([Plugin(namespace: "a", methods: [.raw("bad-name") { _ in .null }])], "a.bad-name"),
            ([Plugin(namespace: "a", methods: [], events: ["x", "x"])], "a.x"),
        ]
        for (plugins, name) in invalid {
            XCTAssertThrowsError(try HybridWebBridgeRegistry(plugins: plugins)) { error in
                XCTAssertEqual(error as? HybridWebConfigurationError, .invalidBridgeRegistration(name))
            }
        }
        let browser = HybridWebSessionConfiguration.browser(URL(string: "https://app.test")!)
        XCTAssertThrowsError(try HybridWebSession(configuration: browser, plugins: [plugin])) { error in
            XCTAssertEqual(error as? HybridWebConfigurationError, .bridgePluginsRequireHybridMode)
        }
    }
}
