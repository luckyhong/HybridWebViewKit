import HybridWebCore
import XCTest

final class HybridWebOriginTests: XCTestCase {
    private func origin(_ string: String) -> HybridWebOrigin? {
        URL(string: string).flatMap(HybridWebOrigin.init(url:))
    }

    func testSchemeAndHostAreCaseInsensitive() {
        XCTAssertEqual(origin("HTTPS://Example.COM/a"), origin("https://example.com/b"))
    }

    func testDefaultPortIsImplicit() {
        XCTAssertEqual(origin("https://example.com:443"), origin("https://example.com"))
        XCTAssertEqual(origin("https://example.com")?.port, 443)
        XCTAssertEqual(origin("http://example.com")?.port, 80)
        XCTAssertNotEqual(origin("https://example.com:8443"), origin("https://example.com"))
    }

    func testDescriptionShowsOnlyNonDefaultPort() {
        XCTAssertEqual(origin("https://example.com:443/x")?.description, "https://example.com")
        XCTAssertEqual(origin("http://127.0.0.1:8080/x")?.description, "http://127.0.0.1:8080")
    }

    func testTrailingDotIsRemoved() {
        XCTAssertEqual(origin("https://example.com./"), origin("https://example.com/"))
    }

    func testUserInfoPathQueryAndFragmentAreIgnored() {
        XCTAssertEqual(origin("https://user:pass@example.com/p?q=1#f"), origin("https://example.com"))
    }

    func testUserInfoCannotDisguiseHost() {
        // The real host is evil.com; example.com is only user info.
        XCTAssertEqual(origin("https://example.com@evil.com/")?.host, "evil.com")
    }

    func testOpaqueURLsHaveNoOrigin() {
        for string in ["about:blank", "data:text/html,hi", "blob:https://example.com/uuid", "file:///tmp/a.html", "javascript:alert(1)", "mailto:a@example.com"] {
            XCTAssertNil(origin(string), string)
        }
    }

    func testInternationalizedHostsCompareInPunycode() {
        XCTAssertEqual(origin("https://xn--fsqu00a.xn--0zwm56d/")?.host, "xn--fsqu00a.xn--0zwm56d")
        XCTAssertEqual(origin("https://例子.测试/"), origin("https://xn--fsqu00a.xn--0zwm56d/"))
        XCTAssertEqual(HybridWebOrigin(scheme: "https", host: "例子.测试"), origin("https://xn--fsqu00a.xn--0zwm56d/"))
        let matcher = HybridWebOriginMatcher.domainAndSubdomains(host: "例子.测试", scheme: "https")
        XCTAssertTrue(matcher.matches(origin("https://a.xn--fsqu00a.xn--0zwm56d/")!))
    }

    func testCustomSchemeOriginHasNoDefaultPort() {
        let custom = origin("app-test://fixtures/index.html")
        XCTAssertEqual(custom?.scheme, "app-test")
        XCTAssertNil(custom?.port)
        XCTAssertEqual(custom?.description, "app-test://fixtures")
    }

    func testExplicitInitializerRejectsEmptyParts() {
        XCTAssertNil(HybridWebOrigin(scheme: "", host: "example.com"))
        XCTAssertNil(HybridWebOrigin(scheme: "https", host: ""))
        XCTAssertNil(HybridWebOrigin(scheme: "https", host: "."))
    }

    func testPotentiallyTrustworthy() {
        XCTAssertEqual(origin("https://example.com")?.isPotentiallyTrustworthy, true)
        XCTAssertEqual(origin("http://example.com")?.isPotentiallyTrustworthy, false)
    }

    // MARK: - Matcher

    func testExactMatcherMatchesOnlyThatOrigin() throws {
        let matcher = try XCTUnwrap(HybridWebOriginMatcher.exact("https://example.com"))
        XCTAssertTrue(matcher.matches(try XCTUnwrap(origin("https://example.com/path"))))
        XCTAssertFalse(matcher.matches(try XCTUnwrap(origin("https://sub.example.com"))))
        XCTAssertFalse(matcher.matches(try XCTUnwrap(origin("http://example.com"))))
        XCTAssertFalse(matcher.matches(try XCTUnwrap(origin("https://example.com:8443"))))
    }

    func testExactMatcherRejectsOpaqueString() {
        XCTAssertNil(HybridWebOriginMatcher.exact("about:blank"))
        XCTAssertNil(HybridWebOriginMatcher.exact("not a url"))
    }

    func testSubdomainMatcher() throws {
        let matcher = HybridWebOriginMatcher.domainAndSubdomains(host: "Example.com", scheme: "https")
        XCTAssertTrue(matcher.matches(try XCTUnwrap(origin("https://example.com"))))
        XCTAssertTrue(matcher.matches(try XCTUnwrap(origin("https://a.b.example.com"))))
        XCTAssertFalse(matcher.matches(try XCTUnwrap(origin("https://example.com.evil.com"))))
        XCTAssertFalse(matcher.matches(try XCTUnwrap(origin("https://evilexample.com"))))
        XCTAssertFalse(matcher.matches(try XCTUnwrap(origin("http://example.com"))))
        XCTAssertFalse(matcher.matches(try XCTUnwrap(origin("https://sub.example.com:8443"))))
    }
}
