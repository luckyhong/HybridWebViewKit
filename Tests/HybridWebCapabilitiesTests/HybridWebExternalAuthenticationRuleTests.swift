@testable import HybridWebCapabilities
import HybridWebCore
import XCTest

/// Rule matching, callback validation and the navigation policy; pure tests without web views.
@MainActor
final class HybridWebExternalAuthenticationRuleTests: XCTestCase {
    private func url(_ string: String) -> URL {
        URL(string: string)!
    }

    func testHostsRuleMatchesHostAndPath() throws {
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

    func testPolicyRoutesOnlyGETNavigations() throws {
        let rule = try HybridWebExternalAuthenticationRule.hosts(["id.example.com"], callback: .customScheme("app-callback"))
        let policy = HybridWebExternalAuthenticationPolicy(rules: [rule])
        let target = url("https://id.example.com/saml")

        XCTAssertEqual(
            policy.decision(for: HybridWebNavigationRequest(url: target, isMainFrame: true, httpMethod: "get")),
            .route(target)
        )
        XCTAssertNil(policy.decision(for: HybridWebNavigationRequest(url: target, isMainFrame: true, httpMethod: "POST")))
        XCTAssertNil(policy.decision(
            for: HybridWebNavigationRequest(url: target, isMainFrame: false, targetsNewWindow: true, httpMethod: "POST")
        ))
    }

    private func assertInvalid(
        _ callback: HybridWebExternalAuthenticationRule.Callback,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(
            try HybridWebExternalAuthenticationRule(callback: callback, matches: { _ in true }),
            "\(callback)",
            file: file,
            line: line
        ) { error in
            XCTAssertEqual(error as? HybridWebExternalAuthenticationError, .invalidCallback, "\(callback)", file: file, line: line)
        }
    }

    func testInvalidCustomSchemesThrow() throws {
        for scheme in ["1app", "-app", "my app", "app:", "app://", "app/cb", "äpp", "app_cb", "+app"] {
            assertInvalid(.customScheme(scheme))
        }
        for scheme in ["app", "com.example.app", "app-callback", "a+b.c-1"] {
            XCTAssertNoThrow(
                try HybridWebExternalAuthenticationRule(callback: .customScheme(scheme), matches: { _ in true }),
                scheme
            )
        }
    }

    func testInvalidHTTPSCallbacksThrow() throws {
        guard #available(iOS 17.4, *) else { throw XCTSkip("https callbacks need iOS 17.4") }
        let invalid: [(String, String)] = [
            ("", "/callback"),
            ("https://app.example.com", "/callback"),
            ("app.example.com/", "/callback"),
            ("app.example.com:443", "/callback"),
            ("app example.com", "/callback"),
            ("app.example.com", ""),
            ("app.example.com", "callback"),
            ("app.example.com", "/callback?x=1"),
            ("app.example.com", "/callback#done"),
            ("app.example.com", "/call back"),
        ]
        for (host, path) in invalid {
            assertInvalid(.https(host: host, path: path))
        }
        for (host, path) in [("app.example.com", "/callback"), ("APP.example.com", "/"), ("xn--bcher-kva.example", "/a/b")] {
            XCTAssertNoThrow(
                try HybridWebExternalAuthenticationRule(callback: .https(host: host, path: path), matches: { _ in true }),
                "\(host)\(path)"
            )
        }
    }
}
