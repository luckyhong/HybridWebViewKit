import HybridWebBridgeTesting
import HybridWebViewKit
import XCTest

@testable import HybridWebDemo

/// Tests the demo's `GreetingPlugin` the way a host would test its own plugin: with the harness from
/// `HybridWebBridgeTesting`, no web view and no simulator window.
@MainActor
final class GreetingPluginTests: XCTestCase {
    private let app = HybridWebOrigin(scheme: "https", host: "app.test")!
    private var harness: HybridWebBridgeTestHarness!

    override func setUp() async throws {
        try await super.setUp()
        harness = try HybridWebBridgeTestHarness(
            accessRules: [HybridWebBridgeAccessRule(origin: .exact(app))],
            plugins: [GreetingPlugin()]
        )
    }

    override func tearDown() async throws {
        harness.close()
        harness = nil
        try await super.tearDown()
    }

    func testHelloGreetsByNameAndCounts() async throws {
        let first = await harness.call("greeting.hello", params: ["name": "  Ada "], from: .main(app))
        XCTAssertEqual(first.result, ["text": "Hello, Ada!", "count": 1])
        let second = await harness.call("greeting.hello", params: ["name": "Grace"], from: .main(app))
        XCTAssertEqual(second.result, ["text": "Hello, Grace!", "count": 2])
    }

    func testHelloEmitsChangedWithTheNewCount() async throws {
        _ = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(app))
        let recorded = try await harness.waitForEvent("greeting.changed")
        XCTAssertEqual(recorded.event.data, ["count": 1])
        XCTAssertTrue(recorded.wasDelivered)
        XCTAssertEqual(harness.emittedEvents.map(\.wasDelivered), [true])
    }

    func testAnEmptyNameIsRejectedWithoutEchoingIt() async {
        let reply = await harness.call("greeting.hello", params: ["name": "   "], from: .main(app))
        XCTAssertEqual(reply.errorCode, .invalidParams)
        XCTAssertTrue(harness.emittedEvents.isEmpty)
    }

    func testANewDocumentStartsCountingAgain() async {
        _ = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(app))
        harness.simulateDocumentChange()
        let reply = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(app))
        XCTAssertEqual(reply.result?["count"], 1)
    }

    func testOtherOriginsAreRefused() async {
        let other = HybridWebOrigin(scheme: "https", host: "other.test")!
        let reply = await harness.call("greeting.hello", params: ["name": "Ada"], from: .main(other))
        XCTAssertEqual(reply.errorCode, .notAuthorized)
    }
}
