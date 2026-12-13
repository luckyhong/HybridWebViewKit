@_spi(HybridWebUnsafe) import HybridWebRuntime
import HybridWebCore
import HybridWebTestSupport
import XCTest

/// Base class for runtime integration tests: a local HTTP server and session helpers.
@MainActor
class RuntimeTestCase: XCTestCase {
    var server: LocalHTTPServer!
    private var sessions: [HybridWebSession] = []
    private var host: VisibleWebViewHost!

    override func setUp() async throws {
        try await super.setUp()
        host = VisibleWebViewHost()
        server = LocalHTTPServer()
        try await server.start()
    }

    override func tearDown() async throws {
        sessions.forEach { $0.close() }
        sessions.removeAll()
        host.removeAll()
        host = nil
        server.stop()
        server = nil
        try await super.tearDown()
    }

    /// A browser configuration allowed to use plain HTTP to the local server.
    func browserConfiguration(_ path: String) -> HybridWebSessionConfiguration {
        var configuration = HybridWebSessionConfiguration.browser(server.url(path))
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        return configuration
    }

    func makeSession(
        _ configuration: HybridWebSessionConfiguration,
        plugins: [any HybridWebBridgePlugin] = []
    ) throws -> HybridWebSession {
        let session = try HybridWebSession(configuration: configuration, plugins: plugins)
        sessions.append(session)
        host.show(session.webView)
        return session
    }

    /// Clicks the element with `id` from page script and returns immediately.
    func click(_ id: String, in session: HybridWebSession) async throws {
        _ = try await session.evaluateJavaScript("document.getElementById('\(id)').click(); true")
    }

    func requestedPaths() -> [String] {
        server.receivedRequests.map(\.path).filter { $0 != "/favicon.ico" }
    }
}
