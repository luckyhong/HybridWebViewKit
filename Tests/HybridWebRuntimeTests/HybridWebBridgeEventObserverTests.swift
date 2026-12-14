import HybridWebCore
import HybridWebRuntime
import HybridWebTestSupport
import XCTest

/// The `package` seam the plugin test harness uses: every `emit` is reported, and nothing runs in a web view.
@MainActor
final class HybridWebBridgeEventObserverTests: XCTestCase {
    private let app = HybridWebOrigin(scheme: "https", host: "app.test")!
    private let event = HybridWebBridgeEvent(namespace: "test", name: "changed", data: ["n": 1])
    private var session: HybridWebSession!
    private var observed: [(event: HybridWebBridgeEvent, delivered: Bool)] = []

    override func setUp() async throws {
        try await super.setUp()
        observed = []
        let bridge = HybridWebBridgeConfiguration(accessRules: [HybridWebBridgeAccessRule(origin: .exact(app))])
        let configuration = HybridWebSessionConfiguration.hybrid(URL(string: "https://app.test/")!, bridge: bridge)
        session = try HybridWebSession(configuration: configuration, plugins: [TestBridgePlugin()])
        session.bridgeEventObserver = { [weak self] event, delivered in
            self?.observed.append((event, delivered))
        }
    }

    override func tearDown() async throws {
        session.close()
        session = nil
        try await super.tearDown()
    }

    private func handshake() async throws {
        let kernel = try XCTUnwrap(session.bridgeKernel)
        let reply = TestSignal<String>()
        kernel.receive(
            #"{"type":"handshake","id":"h1","versions":["1.0"]}"#,
            from: HybridWebBridgeFrame(origin: app, isMainFrame: true)
        ) { reply.send($0) }
        let text = try await reply.value(timeout: 5)
        let response = try XCTUnwrap(HybridWebBridgeResponse.decode(wireText: text))
        XCTAssertNoThrow(try response.outcome.get())
    }

    func testEventObserverSeesUndeliveredEvents() {
        XCTAssertFalse(session.emit(event))
        XCTAssertEqual(observed.count, 1)
        XCTAssertEqual(observed.first?.event, event)
        XCTAssertEqual(observed.first?.delivered, false)
    }

    func testEventObserverSeesDeliveredEventsWithoutRunningScript() async throws {
        try await handshake()
        XCTAssertTrue(session.emit(event))
        XCTAssertEqual(observed.count, 1)
        XCTAssertEqual(observed.first?.event, event)
        XCTAssertEqual(observed.first?.delivered, true)
        // The page was never loaded, so a script call would have been a no-op either way; what the
        // observer must guarantee is one call per emit and the unchanged return value.
        XCTAssertTrue(session.emit(event))
        XCTAssertEqual(observed.count, 2)
    }

    func testClosedSessionDoesNotNotifyTheObserver() {
        session.close()
        XCTAssertFalse(session.emit(event))
        XCTAssertTrue(observed.isEmpty)
    }
}
