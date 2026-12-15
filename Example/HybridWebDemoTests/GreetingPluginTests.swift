import HybridWebBridgeTesting
import HybridWebViewKit
import XCTest

/// Tests the `GreetingPlugin` of the JavaScript Bridge demo (`HybridWebDemo/Demos/Bridge/GreetingPlugin.swift`,
/// compiled into this test bundle) the way a host would test its own plugin: with the harness from
/// `HybridWebBridgeTesting`, no web view and no simulator window.
@MainActor
final class GreetingPluginTests: XCTestCase {
    private let app = HybridWebOrigin(scheme: "https", host: "app.test")!
    private var harness: HybridWebBridgeTestHarness!

    override func setUp() async throws {
        try await super.setUp()
        harness = try HybridWebBridgeTestHarness(
            accessRules: [HybridWebBridgeAccessRule(origin: .exact(app), methods: .namespaces(["greeting"]))],
            plugins: [GreetingPlugin()]
        )
    }

    override func tearDown() async throws {
        harness.close()
        harness = nil
        try await super.tearDown()
    }

    // MARK: - hello

    func testHelloGreetsByNameAndCounts() async throws {
        let first = await harness.call("greeting.hello", params: ["name": "  Ada "], from: .main(app))
        XCTAssertEqual(first.result, ["text": "Hello, Ada!", "count": 1])
        let second = await harness.call("greeting.hello", params: ["name": "Grace"], from: .main(app))
        XCTAssertEqual(second.result, ["text": "Hello, Grace!", "count": 2])
    }

    func testAnEmptyNameIsRejectedWithoutEchoingIt() async {
        let reply = await harness.call("greeting.hello", params: ["name": "   "], from: .main(app))
        XCTAssertEqual(reply.errorCode, .invalidParams)
        XCTAssertEqual(reply.error?.message, "Parameter 'name' is empty")
    }

    func testAMissingNameIsInvalid() async {
        let reply = await harness.call("greeting.hello", params: ["first": "Ada"], from: .main(app))
        XCTAssertEqual(reply.errorCode, .invalidParams)
    }

    func testANewDocumentStartsCountingAgain() async {
        _ = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(app))
        harness.simulateDocumentChange()
        let reply = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(app))
        XCTAssertEqual(reply.result?["count"], 1)
    }

    // MARK: - countdown and greeting.tick

    func testCountdownEmitsATickPerSecondThenAnswers() async throws {
        let reply = await harness.call("greeting.countdown", params: ["from": 1], from: .main(app))
        XCTAssertEqual(reply.result, ["ticks": 2])

        let first = try await harness.waitForEvent("greeting.tick")
        XCTAssertEqual(first.event.data, ["remaining": 1])
        let last = try await harness.waitForEvent("greeting.tick")
        XCTAssertEqual(last.event.data, ["remaining": 0])
        // The page completed the handshake, the plugin declares `tick` and the origin is granted `greeting`.
        XCTAssertEqual(harness.emittedEvents.map(\.wasDelivered), [true, true])
    }

    func testCountdownOutsideItsRangeIsRejectedWithoutEvents() async {
        for from in [0, 11] {
            let reply = await harness.call("greeting.countdown", params: ["from": .number(Double(from))], from: .main(app))
            XCTAssertEqual(reply.errorCode, .invalidParams, "from: \(from)")
        }
        XCTAssertTrue(harness.emittedEvents.isEmpty)
    }

    func testLeavingThePageCancelsARunningCountdown() async throws {
        let pending = harness.start("greeting.countdown", params: ["from": 10], from: .main(app))
        _ = try await harness.waitForEvent("greeting.tick")
        XCTAssertEqual(harness.pendingRequestCount, 1)

        harness.simulateDocumentChange()

        let reply = await pending.response
        XCTAssertEqual(reply.errorCode, .cancelled)
        XCTAssertEqual(harness.pendingRequestCount, 0)

        // The plugin's task was cancelled too: no tick follows, although the countdown had 9 seconds left.
        let ticksAtCancellation = harness.emittedEvents.count
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(harness.emittedEvents.count, ticksAtCancellation)
    }

    // MARK: - wait and fail

    func testWaitClampsANegativeDelayAndAnswersAtOnce() async {
        let started = Date()
        let reply = await harness.call("greeting.wait", params: ["seconds": -5], from: .main(app))
        XCTAssertEqual(reply.result, ["waited": -5])
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testAWaitLongerThanTheRequestTimeoutFailsWithTimeout() async throws {
        // The page sets its own timeout per call; the app's bridge also ends every request after
        // `limits.requestTimeout`, whatever the plugin does.
        let short = try HybridWebBridgeTestHarness(
            accessRules: [HybridWebBridgeAccessRule(origin: .exact(app), methods: .namespaces(["greeting"]))],
            limits: HybridWebBridgeLimits(requestTimeout: 0.3),
            plugins: [GreetingPlugin()]
        )
        defer { short.close() }
        let reply = await short.call("greeting.wait", params: ["seconds": 3], from: .main(app))
        XCTAssertEqual(reply.errorCode, .timeout)
        XCTAssertEqual(short.pendingRequestCount, 0)
    }

    func testASwiftErrorReachesThePageAsInternalErrorWithoutDetails() async {
        let reply = await harness.call("greeting.fail", from: .main(app))
        XCTAssertEqual(reply.errorCode, .internalError)
        XCTAssertFalse(reply.wireText.contains("InternalFailure"))
        XCTAssertNil(reply.error?.details)
    }

    // MARK: - Access

    func testUnknownMethodsAreNotFound() async {
        let reply = await harness.call("greeting.goodbye", from: .main(app))
        XCTAssertEqual(reply.errorCode, .methodNotFound)
    }

    func testOtherOriginsAreRefused() async {
        let other = HybridWebOrigin(scheme: "https", host: "other.test")!
        let reply = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(other))
        XCTAssertEqual(reply.errorCode, .notAuthorized)
    }
}
