import HybridWebBridgeTesting
import HybridWebCore
import HybridWebRuntime
import XCTest

/// A page shows one main-frame document at a time; the harness mirrors that.
@MainActor
final class HybridWebBridgeTestHarnessMainFrameTests: XCTestCase {
    private let originA = HybridWebOrigin(scheme: "https", host: "a.test")!
    private let originB = HybridWebOrigin(scheme: "https", host: "b.test")!
    private var demo: DemoPlugin!
    private var harness: HybridWebBridgeTestHarness?

    override func setUp() async throws {
        try await super.setUp()
        demo = DemoPlugin()
    }

    override func tearDown() async throws {
        harness?.close()
        harness = nil
        try await super.tearDown()
    }

    private let opened = HybridWebBridgeEvent(namespace: "vault", name: "opened")

    /// Both origins may use `demo`; only `granted` is also granted `vault`, which decides who receives
    /// the `vault.opened` event.
    private func makeHarness(vaultGrantedTo granted: HybridWebOrigin) throws -> HybridWebBridgeTestHarness {
        let rules = [originA, originB].map { origin in
            HybridWebBridgeAccessRule(
                origin: .exact(origin),
                methods: .namespaces(origin == granted ? ["demo", "vault"] : ["demo"])
            )
        }
        let harness = try HybridWebBridgeTestHarness(accessRules: rules, plugins: [demo, VaultPlugin()])
        self.harness = harness
        return harness
    }

    func testEventsAreJudgedAgainstTheLatestMainFrameOrigin() async throws {
        let harness = try makeHarness(vaultGrantedTo: originB)
        _ = await harness.call("demo.bump", from: .main(originA))
        XCTAssertFalse(harness.session.emit(opened))
        _ = await harness.call("demo.bump", from: .main(originB))
        XCTAssertTrue(harness.session.emit(opened))
        XCTAssertEqual(harness.emittedEvents.filter { $0.event == opened }.map(\.wasDelivered), [false, true])
    }

    func testEventsAreNotDeliveredWhenOnlyThePreviousOriginIsGranted() async throws {
        let harness = try makeHarness(vaultGrantedTo: originA)
        _ = await harness.call("demo.bump", from: .main(originA))
        XCTAssertTrue(harness.session.emit(opened))
        _ = await harness.call("demo.bump", from: .main(originB))
        XCTAssertFalse(harness.session.emit(opened))
        XCTAssertEqual(harness.emittedEvents.filter { $0.event == opened }.map(\.wasDelivered), [true, false])
    }

    func testCallFromANewMainFrameOriginCancelsPendingCalls() async throws {
        let harness = try makeHarness(vaultGrantedTo: originA)
        let stalled = harness.start("demo.stall", from: .main(originA))
        XCTAssertEqual(harness.pendingRequestCount, 1)
        let reply = await harness.call("demo.bump", from: .main(originB))
        XCTAssertNil(reply.error)
        let cancelled = await stalled.response
        XCTAssertEqual(cancelled.errorCode, .cancelled)
    }

    func testPluginSeesOneDocumentChangeOnTheSwitch() async throws {
        let harness = try makeHarness(vaultGrantedTo: originA)
        _ = await harness.call("demo.bump", from: .main(originA))
        XCTAssertEqual(demo.documentChangeCount, 0)
        _ = await harness.call("demo.bump", from: .main(originB))
        XCTAssertEqual(demo.documentChangeCount, 1)
        _ = await harness.call("demo.bump", from: .main(originB))
        XCTAssertEqual(demo.documentChangeCount, 1)
    }

    func testSubframesAndOpaqueFramesDoNotStartANewDocument() async throws {
        let harness = try makeHarness(vaultGrantedTo: originA)
        _ = await harness.call("demo.bump", from: .main(originA))
        _ = await harness.call("demo.bump", from: .subframe(originB))
        _ = await harness.call("demo.bump", from: .opaque())
        XCTAssertEqual(demo.documentChangeCount, 0)
    }

    func testSimulatedDocumentChangeForgetsTheMainFrameOrigin() async throws {
        let harness = try makeHarness(vaultGrantedTo: originA)
        _ = await harness.call("demo.bump", from: .main(originA))
        harness.simulateDocumentChange()
        _ = await harness.call("demo.bump", from: .main(originB))
        XCTAssertEqual(demo.documentChangeCount, 1)
    }
}
