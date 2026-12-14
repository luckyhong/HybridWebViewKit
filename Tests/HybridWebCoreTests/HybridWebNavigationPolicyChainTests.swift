@testable import HybridWebCore
import XCTest

@MainActor
final class HybridWebNavigationPolicyChainTests: XCTestCase {
    private let trusted = HybridWebBridgeConfiguration(
        accessRules: [HybridWebBridgeAccessRule(origin: .domainAndSubdomains(host: "trusted.test", scheme: "https"))]
    )

    private func request(
        _ string: String?,
        mainFrame: Bool = true,
        kind: HybridWebNavigationKind = .linkActivated,
        initial: Bool = false,
        download: Bool = false
    ) -> HybridWebNavigationRequest {
        HybridWebNavigationRequest(
            url: string.flatMap(URL.init(string:)),
            isMainFrame: mainFrame,
            kind: kind,
            isInitialLoad: initial,
            isDownloadRequest: download
        )
    }

    private func chain(
        _ mode: HybridWebMode = .browser,
        _ configure: (inout HybridWebNavigationConfiguration) -> Void = { _ in }
    ) -> HybridWebNavigationPolicyChain {
        var configuration = HybridWebNavigationConfiguration()
        configure(&configuration)
        return HybridWebNavigationPolicyChain(mode: mode, configuration: configuration, internalSchemes: ["app-test"])
    }

    // MARK: - Structure and scheme safety

    func testMissingURLIsCancelled() async {
        let verdict = await chain().evaluate(request(nil))
        XCTAssertEqual(verdict, HybridWebNavigationVerdict(.cancel, rule: .invalidURL))
    }

    func testJavaScriptURLIsAlwaysCancelled() async {
        let chain = chain { $0.hostPolicies = [HybridWebNavigationPolicyClosure { _ in .allow }] }
        let verdict = await chain.evaluate(request("javascript:alert(1)"))
        XCTAssertEqual(verdict, HybridWebNavigationVerdict(.cancel, rule: .blockedScheme))
    }

    func testAboutBlankAndSrcdocAreAllowedButOtherAboutURLsAreNot() async {
        let chain = chain()
        let blank = await chain.evaluate(request("about:blank"))
        let srcdoc = await chain.evaluate(request("about:srcdoc", mainFrame: false))
        let config = await chain.evaluate(request("about:config"))
        XCTAssertEqual(blank.decision, .allow)
        XCTAssertEqual(srcdoc.decision, .allow)
        XCTAssertEqual(config, HybridWebNavigationVerdict(.cancel, rule: .blockedScheme))
    }

    func testTopLevelDataURLIsCancelledButSubframeDataURLIsAllowed() async {
        let chain = chain()
        let top = await chain.evaluate(request("data:text/html,hi"))
        let frame = await chain.evaluate(request("data:text/html,hi", mainFrame: false))
        XCTAssertEqual(top.rule, .blockedScheme)
        XCTAssertEqual(frame.decision, .allow)
    }

    func testFileURLRequiresInitialLoadOrLocalDocument() async {
        let browser = chain()
        let stray = await browser.evaluate(request("file:///etc/hosts"))
        let initial = await browser.evaluate(request("file:///tmp/a.html", initial: true))
        let local = await chain(.localDocument(HybridWebLocalDocumentOptions())).evaluate(request("file:///tmp/b.html"))
        XCTAssertEqual(stray.rule, .blockedScheme)
        XCTAssertEqual(initial.decision, .allow)
        XCTAssertEqual(local.decision, .allow)
    }

    func testInsecureHTTPIsBlockedByDefault() async {
        let verdict = await chain().evaluate(request("http://example.com/"))
        XCTAssertEqual(verdict, HybridWebNavigationVerdict(.cancel, rule: .insecureHTTP))
    }

    func testInsecureHTTPAllowedForListedHostsOnly() async {
        let chain = chain { $0.insecureHTTP = .allowedHosts(["Legacy.Example.com"]) }
        let listed = await chain.evaluate(request("http://legacy.example.com/a"))
        let other = await chain.evaluate(request("http://example.com/a"))
        XCTAssertEqual(listed.decision, .allow)
        XCTAssertEqual(other.rule, .insecureHTTP)
    }

    func testHostPolicyCannotReenableBlockedHTTP() async {
        let log = CallLog<URL?>()
        let chain = chain {
            $0.hostPolicies = [HybridWebNavigationPolicyClosure { request in
                log.values.append(request.url)
                return .allow
            }]
        }
        _ = await chain.evaluate(request("http://example.com/"))
        XCTAssertTrue(log.values.isEmpty)
    }

    // MARK: - Mode rules

    func testLocalDocumentLinkActivation() async {
        func verdict(_ activation: HybridWebLinkActivation) async -> HybridWebNavigationVerdict {
            let mode = HybridWebMode.localDocument(HybridWebLocalDocumentOptions(linkActivation: activation))
            return await chain(mode).evaluate(request("https://example.com/terms"))
        }
        let inPlace = await verdict(.navigateInPlace)
        let external = await verdict(.openExternally)
        let cancelled = await verdict(.cancel)
        XCTAssertEqual(inPlace.decision, .allow)
        XCTAssertEqual(external, HybridWebNavigationVerdict(.openExternally(URL(string: "https://example.com/terms")!), rule: .localDocumentLink))
        XCTAssertEqual(cancelled, HybridWebNavigationVerdict(.cancel, rule: .localDocumentLink))
    }

    func testLocalDocumentRuleIgnoresNonLinkNavigations() async {
        let mode = HybridWebMode.localDocument(HybridWebLocalDocumentOptions(linkActivation: .cancel))
        let verdict = await chain(mode).evaluate(request("https://example.com/", kind: .other))
        XCTAssertEqual(verdict.decision, .allow)
    }

    func testHybridMainFrameLeavingTrustedOrigins() async {
        let url = "https://elsewhere.test/"
        let allowed = await chain(.hybrid(trusted)).evaluate(request(url))
        let cancelled = await chain(.hybrid(trusted)) { $0.untrustedNavigationInHybridMode = .cancel }.evaluate(request(url))
        let external = await chain(.hybrid(trusted)) { $0.untrustedNavigationInHybridMode = .openExternally }.evaluate(request(url))
        XCTAssertEqual(allowed.decision, .allow)
        XCTAssertEqual(cancelled, HybridWebNavigationVerdict(.cancel, rule: .untrustedOrigin))
        XCTAssertEqual(external.decision, .openExternally(URL(string: url)!))
    }

    func testHybridTrustedAndSubframeNavigationsAreNotAffected() async {
        let chain = chain(.hybrid(trusted)) { $0.untrustedNavigationInHybridMode = .cancel }
        let trustedNavigation = await chain.evaluate(request("https://app.trusted.test/next"))
        let subframe = await chain.evaluate(request("https://ads.example/", mainFrame: false))
        XCTAssertEqual(trustedNavigation.decision, .allow)
        XCTAssertEqual(subframe.decision, .allow)
    }

    func testPopupOfHybridOpenerIsHeldToOpenersTrustedOrigins() async {
        var configuration = HybridWebNavigationConfiguration()
        configuration.untrustedNavigationInHybridMode = .cancel
        let popup = HybridWebNavigationPolicyChain(mode: .browser, configuration: configuration, openerBridge: trusted)
        let untrusted = await popup.evaluate(request("https://elsewhere.test/"))
        let trustedNavigation = await popup.evaluate(request("https://app.trusted.test/next"))
        let blank = await popup.evaluate(request("about:blank"))
        let subframe = await popup.evaluate(request("https://ads.example/", mainFrame: false))
        XCTAssertEqual(untrusted, HybridWebNavigationVerdict(.cancel, rule: .untrustedOrigin))
        XCTAssertEqual(trustedNavigation.decision, .allow)
        XCTAssertEqual(blank.decision, .allow)
        XCTAssertEqual(subframe.decision, .allow)
        XCTAssertEqual(popup.mode.kind, .browser, "the popup itself has no bridge")

        // The default keeps browsing anywhere, and a browser opener's popup is not affected.
        let lenient = HybridWebNavigationPolicyChain(
            mode: .browser,
            configuration: HybridWebNavigationConfiguration(),
            openerBridge: trusted
        )
        let lenientVerdict = await lenient.evaluate(request("https://elsewhere.test/"))
        XCTAssertEqual(lenientVerdict.decision, .allow)
        let browserOpener = HybridWebNavigationPolicyChain(mode: .browser, configuration: configuration)
        let browserVerdict = await browserOpener.evaluate(request("https://elsewhere.test/"))
        XCTAssertEqual(browserVerdict.decision, .allow)
    }

    // MARK: - Host policies

    func testHostPoliciesRunInOrderAndFirstOpinionWins() async {
        let log = CallLog<Int>()
        let chain = chain {
            $0.hostPolicies = [
                HybridWebNavigationPolicyClosure { _ in log.values.append(0); return nil },
                HybridWebNavigationPolicyClosure { _ in log.values.append(1); return .cancel },
                HybridWebNavigationPolicyClosure { _ in log.values.append(2); return .allow },
            ]
        }
        let verdict = await chain.evaluate(request("https://example.com/"))
        XCTAssertEqual(verdict, HybridWebNavigationVerdict(.cancel, rule: .hostPolicy(index: 1)))
        XCTAssertEqual(log.values, [0, 1])
    }

    func testHostPolicySeesCustomSchemesBeforeExternalAllowList() async {
        let chain = chain {
            $0.allowedExternalSchemes = ["weixin"]
            $0.hostPolicies = [HybridWebNavigationPolicyClosure { $0.scheme == "weixin" ? .cancel : nil }]
        }
        let verdict = await chain.evaluate(request("weixin://pay"))
        XCTAssertEqual(verdict.rule, .hostPolicy(index: 0))
    }

    func testAsyncPolicyDecides() async {
        let chain = chain { $0.asyncHostPolicy = AsyncPolicy(delay: 0, decision: .route(URL(string: "app://x")!)) }
        let verdict = await chain.evaluate(request("https://example.com/"))
        XCTAssertEqual(verdict, HybridWebNavigationVerdict(.route(URL(string: "app://x")!), rule: .asyncHostPolicy))
    }

    func testAsyncPolicyAbstainingFallsThrough() async {
        let chain = chain { $0.asyncHostPolicy = AsyncPolicy(delay: 0, decision: nil) }
        let verdict = await chain.evaluate(request("https://example.com/"))
        XCTAssertEqual(verdict, HybridWebNavigationVerdict(.allow, rule: .defaultAllow))
    }

    func testAsyncPolicyTimeoutCancels() async {
        let chain = chain {
            $0.asyncHostPolicy = AsyncPolicy(delay: 5, decision: .allow)
            $0.asyncDecisionTimeout = 0.05
        }
        let start = Date()
        let verdict = await chain.evaluate(request("https://example.com/"))
        XCTAssertEqual(verdict, HybridWebNavigationVerdict(.cancel, rule: .asyncHostPolicyTimeout))
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testSynchronousDecisionSkipsAsyncPolicy() async {
        let chain = chain {
            $0.hostPolicies = [HybridWebNavigationPolicyClosure { _ in .allow }]
            $0.asyncHostPolicy = AsyncPolicy(delay: 5, decision: .cancel)
        }
        let verdict = await chain.evaluate(request("https://example.com/"))
        XCTAssertEqual(verdict.rule, .hostPolicy(index: 0))
    }

    // MARK: - Trailing rules

    func testDownloadRequest() async {
        let verdict = await chain().evaluate(request("https://example.com/a.zip", download: true))
        XCTAssertEqual(verdict, HybridWebNavigationVerdict(.download, rule: .download))
    }

    func testExternalSchemesOpenOnlyFromMainFrame() async {
        let chain = chain { $0.allowedExternalSchemes = ["TEL"] }
        let main = await chain.evaluate(request("tel:10086"))
        let frame = await chain.evaluate(request("tel:10086", mainFrame: false))
        XCTAssertEqual(main, HybridWebNavigationVerdict(.openExternally(URL(string: "tel:10086")!), rule: .externalScheme))
        XCTAssertEqual(frame, HybridWebNavigationVerdict(.cancel, rule: .externalScheme))
    }

    func testUnknownSchemeIsCancelled() async {
        let verdict = await chain().evaluate(request("itms-apps://apps.apple.com/app/id1"))
        XCTAssertEqual(verdict, HybridWebNavigationVerdict(.cancel, rule: .unknownScheme))
    }

    func testInternalSchemesAreNavigable() async {
        let verdict = await chain().evaluate(request("app-test://fixtures/b.html"))
        XCTAssertEqual(verdict, HybridWebNavigationVerdict(.allow, rule: .defaultAllow))
    }

    func testHTTPSIsAllowedByDefault() async {
        let verdict = await chain().evaluate(request("https://example.com/"))
        XCTAssertEqual(verdict, HybridWebNavigationVerdict(.allow, rule: .defaultAllow))
    }

    func testExternalSchemesAreStoredLowercased() {
        var configuration = HybridWebNavigationConfiguration(allowedExternalSchemes: ["TEL"])
        XCTAssertEqual(configuration.allowedExternalSchemes, ["tel"])
        configuration.allowedExternalSchemes = ["MailTo"]
        XCTAssertEqual(configuration.allowedExternalSchemes, ["mailto"])
    }
}

/// Records values from main-actor callbacks.
@MainActor
private final class CallLog<Value> {
    var values: [Value] = []
}

private struct AsyncPolicy: HybridWebAsyncNavigationPolicy {
    let delay: TimeInterval
    let decision: HybridWebNavigationDecision?

    @MainActor
    func decision(for request: HybridWebNavigationRequest) async -> HybridWebNavigationDecision? {
        if delay > 0 {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        return decision
    }
}
