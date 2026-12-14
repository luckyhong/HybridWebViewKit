import HybridWebCore
import HybridWebRuntime
import HybridWebTestSupport
@testable import HybridWebSwiftUI
import XCTest

@MainActor
final class HybridWebSessionObjectTests: XCTestCase {
    private var server: LocalHTTPServer!
    private var webViewHost: VisibleWebViewHost!

    override func setUp() async throws {
        try await super.setUp()
        webViewHost = VisibleWebViewHost()
        server = LocalHTTPServer()
        server.route("/hello", response: .html("<title>Hello</title><p>hi</p>"))
        try await server.start()
    }

    override func tearDown() async throws {
        webViewHost.removeAll()
        webViewHost = nil
        server.stop()
        try await super.tearDown()
    }

    private func makeSession() throws -> HybridWebSession {
        var configuration = HybridWebSessionConfiguration.browser(server.url("/hello"))
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        let session = try HybridWebSession(configuration: configuration)
        webViewHost.show(session.webView)
        return session
    }

    private func waitUntil(timeout: TimeInterval = 15, _ condition: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout * TestTimeouts.scale)
        while !condition() {
            if Date() > deadline { XCTFail("condition not met in time"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    // MARK: ObservableObject

    func testSessionObjectFollowsTitleAndProgress() async throws {
        let session = try makeSession()
        let object = HybridWebSessionObject(session: session)
        session.load()
        try await waitUntil { object.state.title == "Hello" && object.state.progress == 1 }
        XCTAssertEqual(object.state, session.state)
        session.close()
    }

    func testSessionObjectClosesSessionOnRelease() async throws {
        let session = try makeSession()
        var object: HybridWebSessionObject? = HybridWebSessionObject(session: session)
        XCTAssertNotNil(object)
        object = nil
        try await waitUntil { session.state.phase == .closed }
    }

    func testSessionObjectKeepsSessionWhenNotClosingOnRelease() async throws {
        let session = try makeSession()
        var object: HybridWebSessionObject? = HybridWebSessionObject(session: session, closesSessionOnRelease: false)
        XCTAssertNotNil(object)
        object = nil
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNotEqual(session.state.phase, .closed)
        session.close()
    }

    // MARK: Observation

    func testSessionModelMatchesSessionObject() async throws {
        guard #available(iOS 17, *) else { throw XCTSkip("Observation needs iOS 17") }
        try await runModelChecks()
    }

    @available(iOS 17, *)
    private func runModelChecks() async throws {
        let session = try makeSession()
        let model = HybridWebSessionModel(session: session)
        session.load()
        try await waitUntil { model.state.title == "Hello" && model.state.progress == 1 }
        XCTAssertEqual(model.state, session.state)
        session.close()

        let released = try makeSession()
        var releasedModel: HybridWebSessionModel? = HybridWebSessionModel(session: released)
        XCTAssertNotNil(releasedModel)
        releasedModel = nil
        try await waitUntil { released.state.phase == .closed }

        let kept = try makeSession()
        var keptModel: HybridWebSessionModel? = HybridWebSessionModel(session: kept, closesSessionOnRelease: false)
        XCTAssertNotNil(keptModel)
        keptModel = nil
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNotEqual(kept.state.phase, .closed)
        kept.close()
    }
}
