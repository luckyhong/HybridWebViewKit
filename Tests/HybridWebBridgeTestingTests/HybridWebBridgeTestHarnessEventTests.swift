import HybridWebBridgeTesting
import HybridWebCore
import HybridWebRuntime
import HybridWebTestSupport
import XCTest

/// Events, document changes, closing and diagnostics through the public harness.
@MainActor
final class HybridWebBridgeTestHarnessEventTests: XCTestCase {
    private let app = HybridWebOrigin(scheme: "https", host: "app.test")!
    private var demo: DemoPlugin!
    private var vault: VaultPlugin!
    private var harnesses: [HybridWebBridgeTestHarness] = []

    override func setUp() async throws {
        try await super.setUp()
        demo = DemoPlugin()
        vault = VaultPlugin()
    }

    override func tearDown() async throws {
        harnesses.forEach { $0.close() }
        harnesses.removeAll()
        try await super.tearDown()
    }

    /// `https://app.test` is granted `demo` only; `vault` stays out of reach.
    private func makeHarness(sink: (any HybridWebObservabilitySink)? = nil) throws -> HybridWebBridgeTestHarness {
        let bridge = HybridWebBridgeConfiguration(
            accessRules: [HybridWebBridgeAccessRule(origin: .exact(app), methods: .namespaces(["demo"]))]
        )
        let configuration = HybridWebSessionConfiguration(
            mode: .hybrid(bridge),
            content: .html("", baseURL: nil),
            dataStore: .nonPersistent,
            observability: sink
        )
        let harness = try HybridWebBridgeTestHarness(configuration: configuration, plugins: [demo, vault])
        harnesses.append(harness)
        return harness
    }

    // MARK: - Events

    func testEmittedEventsCarryDeliveryFlag() async throws {
        let harness = try makeHarness()
        let changed = HybridWebBridgeEvent(namespace: "demo", name: "changed", data: 1)
        // Before the handshake nothing reaches the page.
        XCTAssertFalse(harness.session.emit(changed))
        _ = try await harness.handshake(from: .main(app))
        XCTAssertTrue(harness.session.emit(changed))
        // The vault namespace is not granted to this origin.
        let opened = HybridWebBridgeEvent(namespace: "vault", name: "opened")
        XCTAssertFalse(harness.session.emit(opened))
        XCTAssertEqual(harness.emittedEvents.map(\.wasDelivered), [false, true, false])
        XCTAssertEqual(harness.emittedEvents.map(\.event), [changed, changed, opened])
    }

    func testWaitForEventReturnsEventEmittedDuringCall() async throws {
        let harness = try makeHarness()
        let reply = await harness.call("demo.bump", params: "x", from: .main(app))
        XCTAssertNil(reply.error)
        let recorded = try await harness.waitForEvent("demo.changed", timeout: 0.5)
        XCTAssertEqual(recorded.event, HybridWebBridgeEvent(namespace: "demo", name: "changed", data: "x"))
        XCTAssertTrue(recorded.wasDelivered)
        // The cursor moved past it: the same event is not returned twice.
        do {
            _ = try await harness.waitForEvent("demo.changed", timeout: 0.05)
            XCTFail("the event was already returned")
        } catch is HybridWebBridgeTestTimeout {}
    }

    func testWaitForEventSkipsOtherNamesAndKeepsOrder() async throws {
        let harness = try makeHarness()
        _ = try await harness.handshake(from: .main(app))
        harness.session.emit(HybridWebBridgeEvent(namespace: "demo", name: "later", data: 1))
        harness.session.emit(HybridWebBridgeEvent(namespace: "demo", name: "changed", data: 2))
        harness.session.emit(HybridWebBridgeEvent(namespace: "demo", name: "changed", data: 3))
        let first = try await harness.waitForEvent("demo.changed", timeout: 0.5)
        let second = try await harness.waitForEvent("demo.changed", timeout: 0.5)
        XCTAssertEqual([first.event.data, second.event.data], [2, 3])
    }

    func testWaitForEventReportsWhetherTheEventWasDelivered() async throws {
        let harness = try makeHarness()
        _ = try await harness.handshake(from: .main(app))
        // `vault` is not granted to this origin, so the page would not receive it.
        harness.session.emit(HybridWebBridgeEvent(namespace: "vault", name: "opened"))
        harness.session.emit(HybridWebBridgeEvent(namespace: "demo", name: "changed", data: 1))
        let denied = try await harness.waitForEvent("vault.opened", timeout: 0.5)
        XCTAssertFalse(denied.wasDelivered)
        let granted = try await harness.waitForEvent("demo.changed", timeout: 0.5)
        XCTAssertTrue(granted.wasDelivered)
    }

    func testWaitForEventReturnsLaterAsyncEvent() async throws {
        let harness = try makeHarness()
        _ = await harness.call("demo.soon", from: .main(app))
        let recorded = try await harness.waitForEvent("demo.later", timeout: 5)
        XCTAssertEqual(recorded.event.data, "ready")
        XCTAssertEqual(harness.emittedEvents.count, 1)
    }

    func testWaitForEventTimesOut() async throws {
        let harness = try makeHarness()
        do {
            _ = try await harness.waitForEvent("demo.changed", timeout: 0.05)
            XCTFail("no event was emitted")
        } catch is HybridWebBridgeTestTimeout {}
    }

    func testWaitForEventEndsWhenTheHarnessCloses() async throws {
        let harness = try makeHarness()
        let waiting = Task { @MainActor in
            do {
                _ = try await harness.waitForEvent("demo.changed", timeout: 30)
                return "event"
            } catch is HybridWebBridgeTestTimeout {
                return "timeout"
            } catch {
                return "ended"
            }
        }
        await Task.yield()
        harness.close()
        let outcome = await waiting.value
        XCTAssertEqual(outcome, "ended")
        // Waiting after closing ends at once as well.
        do {
            _ = try await harness.waitForEvent("demo.changed", timeout: 30)
            XCTFail("a closed harness gets no events")
        } catch is HybridWebBridgeTestTimeout {
            XCTFail("must not wait for the timeout")
        } catch {}
    }

    func testWaitForEventEndsWhenTheTaskIsCancelled() async throws {
        let harness = try makeHarness()
        let waiting = Task { @MainActor in
            do {
                _ = try await harness.waitForEvent("demo.changed", timeout: 30)
                return "event"
            } catch is CancellationError {
                return "cancelled"
            } catch {
                return "other"
            }
        }
        await Task.yield()
        waiting.cancel()
        let outcome = await waiting.value
        XCTAssertEqual(outcome, "cancelled")
    }

    func testTwoWaitersGetOneEventEach() async throws {
        let harness = try makeHarness()
        _ = try await harness.handshake(from: .main(app))
        async let first = harness.waitForEvent("demo.changed", timeout: 5)
        async let second = harness.waitForEvent("demo.changed", timeout: 5)
        await Task.yield()
        harness.session.emit(HybridWebBridgeEvent(namespace: "demo", name: "changed", data: 1))
        harness.session.emit(HybridWebBridgeEvent(namespace: "demo", name: "changed", data: 2))
        let results = try await [first.event.data, second.event.data]
        XCTAssertEqual(Set(results.map { "\($0)" }).count, 2)
    }

    // MARK: - Document change and closing

    func testDocumentChangeCancelsPendingAndRequiresHandshake() async throws {
        let harness = try makeHarness()
        let pending = harness.start("demo.stall", from: .main(app))
        XCTAssertEqual(harness.pendingRequestCount, 1)
        harness.simulateDocumentChange()
        let response = await pending.response
        XCTAssertEqual(response.errorCode, .cancelled)
        XCTAssertEqual(demo.documentChangeCount, 1)
        XCTAssertEqual(harness.pendingRequestCount, 0)

        harness.handshakesAutomatically = false
        let manual = await harness.call("demo.bump", from: .main(app))
        XCTAssertEqual(manual.errorCode, .handshakeRequired)
        // Events no longer reach the page either.
        XCTAssertFalse(harness.session.emit(HybridWebBridgeEvent(namespace: "demo", name: "changed")))
        // With automatic handshakes the frame simply handshakes again.
        harness.handshakesAutomatically = true
        let again = await harness.call("demo.bump", from: .main(app))
        XCTAssertNil(again.error)
    }

    func testCloseCancelsPendingAndDetachesPlugins() async throws {
        let harness = try makeHarness()
        let pending = harness.start("demo.stall", from: .main(app))
        harness.close()
        let response = await pending.response
        XCTAssertEqual(response.errorCode, .cancelled)
        XCTAssertEqual(demo.detachCount, 1)
        let later = await harness.call("demo.bump", from: .main(app))
        XCTAssertEqual(later.errorCode, .cancelled)
    }

    // MARK: - Diagnostics

    func testDiagnosticsRecordRejections() async throws {
        let harness = try makeHarness()
        let denied = await harness.call("vault.read", from: .main(app))
        XCTAssertEqual(denied.errorCode, .notAuthorized)
        XCTAssertTrue(harness.diagnostics.contains(
            .bridgeMessageRejected(origin: app.description, method: "vault.read", errorCode: .notAuthorized)
        ), "\(harness.diagnostics)")
        let granted = await harness.call("demo.bump", from: .main(app))
        XCTAssertNil(granted.error)
        XCTAssertTrue(harness.diagnostics.contains { event in
            if case .bridgeAvailabilityChanged(_, true, _) = event { return true }
            return false
        })
    }

    func testDiagnosticsAreForwardedToTheHostsSink() async throws {
        let sink = RecordingSink()
        let harness = try makeHarness(sink: sink)
        _ = await harness.call("vault.read", from: .main(app))
        XCTAssertFalse(harness.diagnostics.isEmpty)
        XCTAssertEqual(sink.events, harness.diagnostics)
        // The harness swaps in its own recorder, which forwards to the host's sink.
        XCTAssertFalse(harness.session.configuration.observability is RecordingSink)
    }
}
