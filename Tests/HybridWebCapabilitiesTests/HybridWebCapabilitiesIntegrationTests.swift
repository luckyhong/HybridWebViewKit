import HybridWebCapabilities
import HybridWebCore
@_spi(HybridWebUnsafe) import HybridWebRuntime
import HybridWebTestSupport
import XCTest

/// The standard plugins behind a real web view and the JavaScript SDK.
@MainActor
final class HybridWebCapabilitiesIntegrationTests: XCTestCase {
    private var server: LocalHTTPServer!
    private var session: HybridWebSession?
    private var host: VisibleWebViewHost!

    override func setUp() async throws {
        try await super.setUp()
        host = VisibleWebViewHost()
        server = LocalHTTPServer()
        try await server.start()
        server.route("/app", response: .html("<!doctype html><title>Page title</title><p>app</p>"))
        server.route("/next", response: .html("<!doctype html><title>Next</title><p>next</p>"))
    }

    override func tearDown() async throws {
        session?.close()
        session = nil
        host.removeAll()
        host = nil
        server.stop()
        server = nil
        try await super.tearDown()
    }

    private func loadedSession(
        plugins: HybridWebStandardPlugins,
        methods: HybridWebBridgeMethodSelector = .all
    ) async throws -> HybridWebSession {
        let origin = try XCTUnwrap(HybridWebOrigin(url: server.url("/")))
        let bridge = HybridWebBridgeConfiguration(accessRules: [HybridWebBridgeAccessRule(origin: .exact(origin), methods: methods)])
        var configuration = HybridWebSessionConfiguration.hybrid(server.url("/app"), bridge: bridge)
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        let events = RecordingObservabilitySink()
        configuration.observability = events
        let session = try HybridWebSession(configuration: configuration, plugins: plugins.all)
        self.session = session
        host.show(session.webView)
        session.load()
        do {
            try await session.waitForFinish()
        } catch {
            XCTFail("Page did not load; the server received \(server.receivedRequests.count) request(s); events: \(events.events)")
            throw error
        }
        return session
    }

    func testPagesUseStandardPluginsThroughTheSDK() async throws {
        let plugins = HybridWebStandardPlugins(store: HybridWebMemoryStore())
        let session = try await loadedSession(plugins: plugins)
        let result = try await session.callAsyncJavaScriptForTesting(
            """
            await HybridWeb.call('storage.set', {key: 'k', value: 'v'});
            const stored = await HybridWeb.call('storage.get', {key: 'k'});
            const info = await HybridWeb.call('app.getInfo');
            await HybridWeb.call('navigation.setTitle', {title: 'Bridge title'});
            let unsupported;
            try { await HybridWeb.call('ui.toast', {message: 'hi'}); } catch (e) { unsupported = e.code; }
            return [stored.value, typeof info.osVersion, unsupported, HybridWeb.has('media.pickImages')];
            """
        )
        XCTAssertEqual(result, ["v", "string", "unsupported", true])
        XCTAssertEqual(session.state.title, "Bridge title")
    }

    func testAccessRulesLimitWhatPagesSee() async throws {
        let plugins = HybridWebStandardPlugins(store: HybridWebMemoryStore())
        let session = try await loadedSession(plugins: plugins, methods: .namespaces(["app"]))
        let result = try await session.callAsyncJavaScriptForTesting(
            """
            const ready = await HybridWeb.ready();
            let code;
            try { await HybridWeb.call('storage.keys'); } catch (e) { code = e.code; }
            return [HybridWeb.has('app.getInfo'), HybridWeb.has('storage.keys'), ready.events.includes('app.visibility'), code];
            """
        )
        XCTAssertEqual(result, [true, false, true, "not_authorized"])
    }

    func testTitleSetByThePageIsDroppedOnNavigation() async throws {
        let plugins = HybridWebStandardPlugins(store: HybridWebMemoryStore())
        let session = try await loadedSession(plugins: plugins)
        _ = try await session.callAsyncJavaScriptForTesting("await HybridWeb.call('navigation.setTitle', {title: 'Temp'}); return true;")
        XCTAssertEqual(session.state.title, "Temp")
        session.webView.load(URLRequest(url: server.url("/next")))
        try await session.waitForState { $0.phase == .finished && $0.pageTitle == "Next" }
        XCTAssertEqual(session.state.title, "Next")
    }
}
