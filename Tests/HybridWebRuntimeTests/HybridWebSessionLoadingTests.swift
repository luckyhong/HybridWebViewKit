@_spi(HybridWebUnsafe) import HybridWebRuntime
import HybridWebCore
import HybridWebTestSupport
import XCTest

final class HybridWebSessionLoadingTests: RuntimeTestCase {
    func testLoadsRemotePageAndObservesTitle() async throws {
        server.route("/index.html", response: .html("<title>Hello</title><p>ok</p>"))
        var configuration = browserConfiguration("/index.html")
        configuration.title = .fixedThenPage("Loading")
        let session = try makeSession(configuration)
        XCTAssertEqual(session.state.title, "Loading")
        XCTAssertEqual(session.state.phase, .idle)

        session.load()
        let state = try await session.waitForState { $0.phase == .finished && $0.title == "Hello" }
        XCTAssertEqual(state.pageTitle, "Hello")
        XCTAssertEqual(state.url?.path, "/index.html")
        XCTAssertEqual(state.httpStatusCode, 200)
        XCTAssertEqual(state.progress, 1, accuracy: 0.001)
    }

    func testRedirectChainEndsOnFinalURL() async throws {
        server.route("/a", response: .redirect(to: "/b"))
        server.route("/b", response: .redirect(to: "/c"))
        server.route("/c", response: .html("<p>final</p>"))
        let session = try makeSession(browserConfiguration("/a"))
        session.load()
        let state = try await session.waitForFinish()
        XCTAssertEqual(state.phase, .finished)
        XCTAssertEqual(state.url?.path, "/c")
        XCTAssertEqual(requestedPaths(), ["/a", "/b", "/c"])
    }

    func testHTTPErrorStatusIsRecordedButPageIsShown() async throws {
        server.route("/missing", response: .html("<p>not here</p>", status: 404))
        let session = try makeSession(browserConfiguration("/missing"))
        session.load()
        let state = try await session.waitForFinish()
        XCTAssertEqual(state.phase, .finished)
        XCTAssertEqual(state.httpStatusCode, 404)
    }

    func testErrorStatusFailsWhenPolicyAsks() async throws {
        server.route("/missing", response: .html("<p>not here</p>", status: 404))
        var configuration = browserConfiguration("/missing")
        configuration.navigation.httpErrors = .failsOnErrorStatus
        let session = try makeSession(configuration)
        session.load()
        let state = try await session.waitForFinish()
        guard case .failed(let error) = state.phase else {
            return XCTFail("Expected failure, got \(state.phase)")
        }
        XCTAssertEqual(error.category, .httpStatus(404))
        XCTAssertEqual(error.failingURL?.description.hasSuffix("/missing"), true)
        // WebKit reports the cancelled response afterwards; it must not hide the failure.
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(session.state.phase, .failed(error))
        XCTAssertEqual(session.state.httpStatusCode, 404)
    }

    func testErrorStatusOfALinkFailsWhenPolicyAsks() async throws {
        server.route("/start", response: .html("<a id=\"broken\" href=\"/broken\">broken</a>"))
        server.route("/broken", response: .html("<p>oops</p>", status: 500))
        var configuration = browserConfiguration("/start")
        configuration.navigation.httpErrors = .failsOnErrorStatus
        let session = try makeSession(configuration)
        session.load()
        try await session.waitForFinish()
        try await click("broken", in: session)
        let state = try await session.waitForState {
            if case .failed = $0.phase { true } else { false }
        }
        XCTAssertEqual(state.phase, .failed(.httpStatus(500, url: server.url("/broken"))))
    }

    func testBasicChallengeUsesCredentialHandler() async throws {
        routeBasicProtectedPage()
        var configuration = browserConfiguration("/secret")
        configuration.dataStore = .nonPersistent
        let session = try makeSession(configuration)
        session.authenticationHandler = HybridWebHTTPCredentialHandler(
            credentials: ["127.0.0.1": URLCredential(user: "u", password: "p", persistence: .forSession)],
            allowsInsecureTransport: true
        )
        session.load()
        let state = try await session.waitForState { $0.phase == .finished && $0.pageTitle == "Secret" }
        XCTAssertEqual(state.httpStatusCode, 200)
        XCTAssertEqual(server.receivedRequests.last { $0.path == "/secret" }?.header("Authorization"), "Basic dTpw")
    }

    func testBasicChallengeWithoutHandlerShowsServerResponse() async throws {
        routeBasicProtectedPage()
        var configuration = browserConfiguration("/secret")
        configuration.dataStore = .nonPersistent
        let session = try makeSession(configuration)
        session.load()
        let state = try await session.waitForFinish()
        XCTAssertEqual(state.phase, .finished)
        XCTAssertEqual(state.httpStatusCode, 401)
        XCTAssertFalse(server.receivedRequests.contains { $0.header("Authorization") != nil })
    }

    private func routeBasicProtectedPage() {
        server.route("/secret") { request in
            guard request.header("Authorization") != nil else {
                var response = LocalHTTPResponse.html("<title>Denied</title>", status: 401)
                response.headers["WWW-Authenticate"] = "Basic realm=\"t\""
                return response
            }
            return .html("<title>Secret</title><p>ok</p>")
        }
    }

    func testUnreachableHostFails() async throws {
        let closed = LocalHTTPServer()
        try await closed.start()
        let url = closed.url("/x")
        closed.stop()
        var configuration = HybridWebSessionConfiguration.browser(url)
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        let session = try makeSession(configuration)
        session.load()
        let state = try await session.waitForFinish()
        guard case .failed(let error) = state.phase else {
            return XCTFail("Expected failure, got \(state.phase)")
        }
        XCTAssertEqual(error.category, .hostUnreachable)
        XCTAssertTrue(error.isRetryable)
    }

    func testInsecureHTTPContentSourceIsBlockedByDefault() async throws {
        server.route("/index.html", response: .html("<p>ok</p>"))
        let session = try makeSession(.browser(server.url("/index.html")))
        session.load()
        let state = try await session.waitForFinish()
        XCTAssertEqual(state.phase, .failed(.blockedByPolicy(url: server.url("/index.html"))))
        XCTAssertTrue(requestedPaths().isEmpty)
    }

    func testHeaderProvidersApplyToContentSourceOnly() async throws {
        server.route("/start", response: .html(#"<a id="next" href="/next">next</a>"#))
        server.route("/next", response: .html("<p>next</p>"))
        var configuration = browserConfiguration("/start")
        configuration.requestHeaders = [StaticHeaders(fields: ["X-Test": "initial"], initialOnly: true)]
        let session = try makeSession(configuration)
        session.load()
        try await session.waitForFinish()
        try await click("next", in: session)
        try await session.waitForState { $0.phase == .finished && $0.url?.path == "/next" }

        let requests = server.receivedRequests.filter { $0.path != "/favicon.ico" }
        XCTAssertEqual(requests.map(\.path), ["/start", "/next"])
        XCTAssertEqual(requests.first?.header("X-Test"), "initial")
        XCTAssertNil(requests.last?.header("X-Test"))
    }

    func testReloadOfContentSourceAsksProvidersAgainAsNonInitial() async throws {
        server.route("/start", response: .html("<p>start</p>"))
        var configuration = browserConfiguration("/start")
        configuration.requestHeaders = [StaticHeaders(fields: ["X-Test": "initial"], initialOnly: true)]
        let session = try makeSession(configuration)
        session.load()
        try await session.waitForFinish()
        session.reload()
        try await session.waitForState { _ in self.server.receivedRequests.filter { $0.path == "/start" }.count == 2 }
        try await session.waitForFinish()
        let starts = server.receivedRequests.filter { $0.path == "/start" }
        XCTAssertEqual(starts.map { $0.header("X-Test") }, ["initial", nil])
    }

    func testCookieProvidersRunBeforeTheRequest() async throws {
        server.route("/cookie", response: .html("<p>cookie</p>"))
        var configuration = browserConfiguration("/cookie")
        configuration.dataStore = .nonPersistent
        configuration.cookies = [StaticCookies(cookie: HybridWebCookie(
            name: "token",
            value: "abc",
            domain: "127.0.0.1",
            isSecure: false,
            isHTTPOnly: true,
            sameSite: nil
        ))]
        let session = try makeSession(configuration)
        session.load()
        try await session.waitForFinish()
        XCTAssertEqual(server.receivedRequests.first?.header("Cookie"), "token=abc")
    }

    func testUserAgentAppendsApplicationName() async throws {
        server.route("/ua", response: .html("<p>ua</p>"))
        var configuration = browserConfiguration("/ua")
        configuration.userAgent = .appendingApplicationName("TestApp/1.0")
        let session = try makeSession(configuration)
        session.load()
        try await session.waitForFinish()
        let scriptAgent = try await session.evaluateJavaScript("navigator.userAgent").stringValue
        let headerAgent = server.receivedRequests.first?.header("User-Agent")
        XCTAssertEqual(scriptAgent, headerAgent)
        XCTAssertTrue(scriptAgent?.hasPrefix("Mozilla/5.0") ?? false, scriptAgent ?? "nil")
        XCTAssertTrue(scriptAgent?.hasSuffix(" TestApp/1.0") ?? false, scriptAgent ?? "nil")
        // WebKit's own application name stays in front of the appended one.
        XCTAssertTrue(scriptAgent?.contains(" Mobile/") ?? false, scriptAgent ?? "nil")
    }

    func testForcedLightAppearance() async throws {
        server.route("/scheme", response: .html("<p>scheme</p>"))
        let session = try makeSession(browserConfiguration("/scheme"))
        XCTAssertEqual(session.webView.overrideUserInterfaceStyle, .light)
        session.load()
        try await session.waitForFinish()
        let isDark = try await session.evaluateJavaScript("matchMedia('(prefers-color-scheme: dark)').matches")
        XCTAssertEqual(isDark, false)
    }

    /// Trait overrides do not reach `prefers-color-scheme` in a window-less test process, so the dark
    /// rendering itself is covered by on-device QA; here only the configuration is checked.
    func testAppearanceOverrides() throws {
        var configuration = browserConfiguration("/scheme")
        configuration.appearance = .forcedDark
        XCTAssertEqual(try makeSession(configuration).webView.overrideUserInterfaceStyle, .dark)

        let following = try makeSession(.localDocument(html: "<p>x</p>"))
        XCTAssertEqual(following.webView.overrideUserInterfaceStyle, .unspecified)
        following.applyHostColorScheme(.dark)
        XCTAssertEqual(following.webView.overrideUserInterfaceStyle, .dark)

        let forced = try makeSession(browserConfiguration("/scheme"))
        forced.applyHostColorScheme(.dark)
        XCTAssertEqual(forced.webView.overrideUserInterfaceStyle, .light)
    }

    func testLocalDocumentDisablesPageScriptsByDefault() async throws {
        let html = "<title>static</title><script>document.title = 'script ran'</script>"
        let session = try makeSession(.localDocument(html: html, title: .page(placeholder: nil)))
        session.load()
        let state = try await session.waitForState { $0.phase == .finished && $0.pageTitle?.isEmpty == false }
        XCTAssertEqual(state.pageTitle, "static")

        let enabled = try makeSession(.localDocument(
            html: html,
            title: .page(placeholder: nil),
            options: HybridWebLocalDocumentOptions(allowsContentJavaScript: true)
        ))
        enabled.load()
        try await enabled.waitForState { $0.phase == .finished && $0.pageTitle == "script ran" }
    }

    func testVirtualHostServesResources() async throws {
        let host = try XCTUnwrap(HybridWebVirtualHost(scheme: "hwtest-a", host: "fixtures", resources: [
            "/index.html": .html(#"<title>Virtual</title><img id="i" src="/missing.png"><p id="p">served</p>"#),
        ]))
        let session = try makeSession(HybridWebSessionConfiguration(mode: .browser, content: .virtualHost(host, path: "/index.html")))
        session.load()
        let state = try await session.waitForState { $0.phase == .finished && $0.title == "Virtual" }
        XCTAssertEqual(state.url?.absoluteString, "hwtest-a://fixtures/index.html")
        let text = try await session.evaluateJavaScript("document.getElementById('p').innerText")
        XCTAssertEqual(text, "served")
    }
}

private struct StaticHeaders: HybridWebRequestHeaderProviding {
    let fields: [String: String]
    let initialOnly: Bool

    func headerFields(for url: URL, isInitialLoad: Bool) async -> [String: String] {
        (initialOnly && !isInitialLoad) ? [:] : fields
    }
}

private struct StaticCookies: HybridWebCookieProviding {
    let cookie: HybridWebCookie

    func cookies(for url: URL) async -> [HybridWebCookie] {
        [cookie]
    }
}
