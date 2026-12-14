@testable import HybridWebCapabilities
import HybridWebCore
import XCTest

@MainActor
final class HybridWebExternalAuthenticationTests: XCTestCase {
    private func url(_ string: String) -> URL {
        URL(string: string)!
    }

    func testHostsRuleMatchesHostAndPath() throws {
        guard #available(iOS 17.4, *) else { throw XCTSkip("needs iOS 17.4") }
        let rule = try HybridWebExternalAuthenticationRule.hosts(
            ["id.example.com"],
            pathPrefix: "/oauth",
            callback: .customScheme("app-callback")
        )
        XCTAssertTrue(rule.matches(url("https://ID.example.com/oauth/authorize")))
        XCTAssertTrue(rule.matches(url("https://id.example.com/oauth")))
        XCTAssertFalse(rule.matches(url("https://id.example.com/other")))
        XCTAssertFalse(rule.matches(url("https://id.example.com/oauthx")))
        XCTAssertFalse(rule.matches(url("https://example.com/oauth")))
        XCTAssertFalse(rule.matches(url("http://id.example.com/oauth")))
    }

    func testDefaultPathPrefixMatchesEveryPath() throws {
        let rule = try HybridWebExternalAuthenticationRule.hosts(
            ["id.example.com"],
            callback: .customScheme("app-callback")
        )
        XCTAssertTrue(rule.matches(url("https://id.example.com/")))
        XCTAssertTrue(rule.matches(url("https://id.example.com/anything/here")))
        XCTAssertTrue(rule.matches(url("https://id.example.com")))
    }

    func testEmptySchemeThrows() {
        XCTAssertThrowsError(
            try HybridWebExternalAuthenticationRule(callback: .customScheme(""), matches: { _ in true })
        ) { error in
            XCTAssertEqual(error as? HybridWebExternalAuthenticationError, .emptyCallbackScheme)
        }
        XCTAssertThrowsError(
            try HybridWebExternalAuthenticationRule.hosts(["a.example.com"], callback: .customScheme(""))
        ) { error in
            XCTAssertEqual(error as? HybridWebExternalAuthenticationError, .emptyCallbackScheme)
        }
    }

    func testHTTPSCallbackAvailability() {
        let callback = HybridWebExternalAuthenticationRule.Callback.https(host: "app.example.com", path: "/callback")
        if #available(iOS 17.4, *) {
            XCTAssertNoThrow(try HybridWebExternalAuthenticationRule(callback: callback, matches: { _ in true }))
        } else {
            XCTAssertThrowsError(
                try HybridWebExternalAuthenticationRule(callback: callback, matches: { _ in true })
            ) { error in
                XCTAssertEqual(error as? HybridWebExternalAuthenticationError, .httpsCallbackUnavailable)
            }
        }
    }

    func testPolicyRoutesOnlyTopLevelMatches() throws {
        let rule = try HybridWebExternalAuthenticationRule.hosts(
            ["id.example.com"],
            callback: .customScheme("app-callback"),
            prefersEphemeralSession: true
        )
        XCTAssertTrue(rule.prefersEphemeralSession)
        let policy = HybridWebExternalAuthenticationPolicy(rules: [rule])
        let target = url("https://id.example.com/login")

        XCTAssertEqual(
            policy.decision(for: HybridWebNavigationRequest(url: target, isMainFrame: true)),
            .route(target)
        )
        XCTAssertNil(policy.decision(for: HybridWebNavigationRequest(url: target, isMainFrame: false)))
        XCTAssertEqual(
            policy.decision(for: HybridWebNavigationRequest(url: target, isMainFrame: false, targetsNewWindow: true)),
            .route(target)
        )
        XCTAssertNil(
            policy.decision(for: HybridWebNavigationRequest(url: url("https://other.example.com/"), isMainFrame: true))
        )
        XCTAssertNil(policy.decision(for: HybridWebNavigationRequest(url: nil, isMainFrame: true)))
    }
}
