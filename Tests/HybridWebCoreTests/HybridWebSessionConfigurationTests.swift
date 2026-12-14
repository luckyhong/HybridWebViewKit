@testable import HybridWebCore
import XCTest

final class HybridWebSessionConfigurationTests: XCTestCase {
    private let url = URL(string: "https://app.example.com/index")!

    private func bridge(_ rules: [HybridWebBridgeAccessRule]) -> HybridWebBridgeConfiguration {
        HybridWebBridgeConfiguration(accessRules: rules)
    }

    private func expect(
        _ configuration: HybridWebSessionConfiguration,
        toThrow expected: HybridWebConfigurationError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        do {
            _ = try configuration.validated()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error, expected, file: file, line: line)
        }
    }

    func testPresets() throws {
        let browser = try HybridWebSessionConfiguration.browser(url).validated()
        XCTAssertEqual(browser.mode.kind, .browser)
        XCTAssertEqual(browser.appearance.forcedColorScheme, .light)
        XCTAssertEqual(browser.downloads, .disabled)

        let local = try HybridWebSessionConfiguration.localDocument(html: "<p>Hi</p>").validated()
        XCTAssertEqual(local.mode.kind, .localDocument)
        XCTAssertNil(local.appearance.forcedColorScheme)
        XCTAssertEqual(local.title, .hidden)

        let rule = HybridWebBridgeAccessRule(origin: .exact("https://app.example.com")!)
        let hybrid = try HybridWebSessionConfiguration.hybrid(url, bridge: bridge([rule])).validated()
        XCTAssertEqual(hybrid.mode.kind, .hybrid)
    }

    func testLocalDocumentRejectsRemoteRequest() {
        let configuration = HybridWebSessionConfiguration(
            mode: .localDocument(HybridWebLocalDocumentOptions()),
            content: .url(url)
        )
        expect(configuration, toThrow: .contentSourceNotAllowed(.localDocument))
    }

    func testHybridRequiresRules() {
        expect(.hybrid(url, bridge: bridge([])), toThrow: .bridgeWithoutAccessRules)
    }

    func testHybridRequiresTrustedInitialOrigin() {
        let rule = HybridWebBridgeAccessRule(origin: .exact("https://other.example.com")!)
        expect(.hybrid(url, bridge: bridge([rule])), toThrow: .initialOriginNotTrusted("https://app.example.com"))
    }

    func testHybridInitialOriginMustBeTrustedForMainFrame() {
        let rule = HybridWebBridgeAccessRule(origin: .exact("https://app.example.com")!, frames: .allFrames)
        XCTAssertNoThrow(try HybridWebSessionConfiguration.hybrid(url, bridge: bridge([rule])).validated())
    }

    func testBridgeLimitsMustBePositive() {
        var limits = HybridWebBridgeLimits.default
        limits.maxPendingRequests = 0
        let rule = HybridWebBridgeAccessRule(origin: .exact("https://app.example.com")!)
        let configuration = HybridWebSessionConfiguration.hybrid(url, bridge: HybridWebBridgeConfiguration(accessRules: [rule], limits: limits))
        expect(configuration, toThrow: .nonPositiveValue("maxPendingRequests"))
    }

    func testNavigationTimeoutMustBePositive() {
        var configuration = HybridWebSessionConfiguration.browser(url)
        configuration.navigation.asyncDecisionTimeout = 0
        expect(configuration, toThrow: .nonPositiveValue("asyncDecisionTimeout"))
    }

    func testExternalSchemesCannotIncludeWebKitSchemes() {
        var configuration = HybridWebSessionConfiguration.browser(url)
        configuration.navigation.allowedExternalSchemes = ["tel", "JavaScript"]
        expect(configuration, toThrow: .invalidScheme("javascript"))
    }

    func testDownloadLimitMustBePositive() {
        var configuration = HybridWebSessionConfiguration.browser(url)
        configuration.downloads = HybridWebDownloadPolicy(isEnabled: true, maxBytes: 0)
        expect(configuration, toThrow: .nonPositiveValue("downloads.maxBytes"))
    }

    func testIdentifiedDataStoreAvailability() {
        var configuration = HybridWebSessionConfiguration.browser(url)
        configuration.dataStore = .identified(UUID())
        if #available(iOS 17, *) {
            XCTAssertNoThrow(try configuration.validated())
        } else {
            expect(configuration, toThrow: .unavailableOnThisOSVersion("identified data store"))
        }
    }

    func testContentSourceIdempotency() {
        var post = URLRequest(url: url)
        post.httpMethod = "post"
        XCTAssertFalse(HybridWebContentSource.request(post).isIdempotent)
        XCTAssertTrue(HybridWebContentSource.url(url).isIdempotent)
        XCTAssertTrue(HybridWebContentSource.html("", baseURL: nil).isIdempotent)
    }

    func testVirtualHost() throws {
        XCTAssertNil(HybridWebVirtualHost(scheme: "https", host: "x", resources: [:]))
        XCTAssertNil(HybridWebVirtualHost(scheme: "1bad", host: "x", resources: [:]))
        XCTAssertNil(HybridWebVirtualHost(scheme: "app-test", host: "", resources: [:]))

        let host = try XCTUnwrap(HybridWebVirtualHost(scheme: "App-Test", host: "Fixtures", resources: ["/index.html": .html("<p>Hi</p>")]))
        XCTAssertEqual(host.url(forPath: "index.html")?.absoluteString, "app-test://fixtures/index.html")
        XCTAssertEqual(host.origin?.description, "app-test://fixtures")
        XCTAssertEqual(host.resource(for: URL(string: "app-test://fixtures/index.html?x=1")!)?.mimeType, "text/html")
        XCTAssertNil(host.resource(for: URL(string: "app-test://other/index.html")!))
        XCTAssertNil(host.resource(for: URL(string: "app-test://fixtures/missing.html")!))

        let source = HybridWebContentSource.virtualHost(host, path: "/index.html")
        XCTAssertEqual(source.virtualHost, host)
        XCTAssertEqual(source.initialURL?.absoluteString, "app-test://fixtures/index.html")
    }

    func testMediaCapturePermissionByOrigin() throws {
        let app = try XCTUnwrap(HybridWebOrigin(scheme: "https", host: "app.test"))
        let other = try XCTUnwrap(HybridWebOrigin(scheme: "https", host: "other.test"))
        XCTAssertEqual(HybridWebMediaCaptureDecision.deny.permission(for: app), .deny)
        XCTAssertEqual(HybridWebMediaCaptureDecision.prompt.permission(for: app), .prompt)
        let granted = HybridWebMediaCaptureDecision.grant(origins: [.exact(app)])
        XCTAssertEqual(granted.permission(for: app), .grant)
        XCTAssertEqual(granted.permission(for: other), .deny)
        XCTAssertEqual(granted.permission(for: nil), .deny, "opaque origins are never granted")
        let subdomains = HybridWebMediaCaptureDecision.grant(origins: [.domainAndSubdomains(host: "app.test", scheme: "https")])
        XCTAssertEqual(subdomains.permission(for: HybridWebOrigin(scheme: "https", host: "meet.app.test")), .grant)
        XCTAssertEqual(subdomains.permission(for: HybridWebOrigin(scheme: "http", host: "meet.app.test")), .deny)
    }

    // MARK: - Popups

    private struct FixedHeaders: HybridWebRequestHeaderProviding {
        func headerFields(for url: URL, isInitialLoad: Bool) async -> [String: String] { ["X-Test": "1"] }
    }

    private struct FixedCookies: HybridWebCookieProviding {
        func cookies(for url: URL) async -> [HybridWebCookie] { [] }
    }

    private final class DiscardingSink: HybridWebObservabilitySink {
        func record(_ record: HybridWebEventRecord) {}
    }

    func testPopupConfigurationDerivation() throws {
        let pin = HybridWebPublicKeyPin(host: "app.example.com", sha256Base64: [validHash])
        let store = HybridWebDataStorePolicy.identified(UUID())
        let rule = HybridWebBridgeAccessRule(origin: .exact("https://app.example.com")!)
        var parent = HybridWebSessionConfiguration.hybrid(url, bridge: bridge([rule]))
        parent.requestHeaders = [FixedHeaders()]
        parent.cookies = [FixedCookies()]
        parent.navigation.publicKeyPins = [pin]
        parent.navigation.newWindowBehavior = .popup
        parent.dataStore = store
        parent.downloads = HybridWebDownloadPolicy(isEnabled: true)
        parent.title = .fixed("Account")
        let sink = DiscardingSink()
        parent.observability = sink

        let popupURL = URL(string: "https://login.example.com/start")!
        let request = URLRequest(url: popupURL)
        let child = parent.popupConfiguration(for: request)

        XCTAssertEqual(child.mode.kind, .browser)
        XCTAssertEqual(child.content, .request(request))
        XCTAssertTrue(child.requestHeaders.isEmpty)
        XCTAssertTrue(child.cookies.isEmpty)
        XCTAssertEqual(child.navigation.publicKeyPins, [pin])
        XCTAssertEqual(child.navigation.newWindowBehavior, .loadInCurrentView)
        XCTAssertEqual(child.dataStore, store)
        XCTAssertEqual(child.downloads, parent.downloads)
        XCTAssertEqual(child.title, .page(placeholder: nil), "a popup shows its own page's title")
        XCTAssertTrue((child.observability as? DiscardingSink) === sink, "the popup reports to the opener's sink")
        XCTAssertEqual(parent.navigation.newWindowBehavior, .popup, "the opener is unchanged")
        XCTAssertEqual(parent.title, .fixed("Account"), "the opener is unchanged")
        XCTAssertNoThrow(try child.validated())
    }

    // MARK: - Public key pins

    private func pinned(
        _ pins: [HybridWebPublicKeyPin],
        dataStore: HybridWebDataStorePolicy = .nonPersistent
    ) -> HybridWebSessionConfiguration {
        var configuration = HybridWebSessionConfiguration.browser(url)
        configuration.navigation.publicKeyPins = pins
        configuration.dataStore = dataStore
        return configuration
    }

    private var validHash: String { Data(repeating: 1, count: 32).base64EncodedString() }

    func testInvalidPinBase64IsRejected() {
        expect(pinned([HybridWebPublicKeyPin(host: "example.com", sha256Base64: ["abc"])]),
               toThrow: .invalidPublicKeyPin("example.com"))
        let shortHash = Data(repeating: 1, count: 16).base64EncodedString()
        expect(pinned([HybridWebPublicKeyPin(host: "example.com", sha256Base64: [shortHash])]),
               toThrow: .invalidPublicKeyPin("example.com"))
    }

    func testEmptyPinSetIsRejected() {
        expect(pinned([HybridWebPublicKeyPin(host: "example.com", sha256Base64: [])]),
               toThrow: .invalidPublicKeyPin("example.com"))
    }

    func testInvalidPinHostsAreRejected() {
        let hosts = [
            "",
            ".",
            "https://api.example.com",
            "api.example.com/path",
            "api.example.com:443",
            "::1",
            "api example.com",
            " api.example.com",
            "api.example.com\n",
            "api.example.com\t",
            "*.example.com",
            "api.*.com",
            "bücher.example",
            "api.example.com\u{200B}",
            "example.com..",
            ".example.com",
            "a..b.com",
            "..",
        ]
        for host in hosts {
            expect(pinned([HybridWebPublicKeyPin(host: host, sha256Base64: [validHash])]),
                   toThrow: .invalidPublicKeyPin(host))
        }
    }

    func testPunycodeAndTrailingDotHostsAreAccepted() throws {
        for host in ["xn--bcher-kva.example", "xn--bcher-kva.xn--p1ai", "api.example.com.", "API.Example.COM", "127.0.0.1", "localhost"] {
            XCTAssertNoThrow(try pinned([HybridWebPublicKeyPin(host: host, sha256Base64: [validHash])]).validated(), host)
        }
    }

    func testPinsDifferingOnlyInTrailingDotAreMerged() throws {
        let other = Data(repeating: 2, count: 32).base64EncodedString()
        let validated = try pinned([
            HybridWebPublicKeyPin(host: "example.com", sha256Base64: [validHash]),
            HybridWebPublicKeyPin(host: "Example.com.", sha256Base64: [other]),
        ]).validated()
        XCTAssertEqual(validated.navigation.publicKeyPins.count, 1)
        XCTAssertEqual(validated.navigation.publicKeyPins[0].sha256Base64, [validHash, other])
    }

    func testPinsRequireIsolatedDataStore() throws {
        let pin = HybridWebPublicKeyPin(host: "example.com", sha256Base64: [validHash])
        expect(pinned([pin], dataStore: .default), toThrow: .publicKeyPinsRequireIsolatedDataStore)
        _ = try pinned([pin], dataStore: .nonPersistent).validated()
        if #available(iOS 17, *) {
            _ = try pinned([pin], dataStore: .identified(UUID())).validated()
        }
        _ = try HybridWebSessionConfiguration.browser(url).validated()
    }

    func testDuplicatePinsAreMerged() throws {
        let other = Data(repeating: 2, count: 32).base64EncodedString()
        let validated = try pinned([
            HybridWebPublicKeyPin(host: "Example.com", sha256Base64: [validHash]),
            HybridWebPublicKeyPin(host: "example.com", sha256Base64: [other]),
            HybridWebPublicKeyPin(host: "example.com", includesSubdomains: true, sha256Base64: [validHash]),
        ]).validated()
        XCTAssertEqual(validated.navigation.publicKeyPins.count, 2)
        XCTAssertEqual(validated.navigation.publicKeyPins[0].sha256Base64, [validHash, other])
    }
}
