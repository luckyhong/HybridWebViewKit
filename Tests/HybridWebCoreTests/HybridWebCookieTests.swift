@testable import HybridWebCore
import XCTest

final class HybridWebCookieTests: XCTestCase {
    func testInitFromHTTPCookieKeepsFlags() throws {
        let httpCookie = try XCTUnwrap(HTTPCookie(properties: [
            .name: "sid",
            .value: "v",
            .domain: ".example.com",
            .path: "/",
            .secure: "TRUE",
            HTTPCookiePropertyKey("HttpOnly"): "TRUE",
            .sameSitePolicy: HTTPCookieStringPolicy.sameSiteStrict,
        ]))
        let cookie = HybridWebCookie(httpCookie)
        XCTAssertEqual(cookie.name, "sid")
        XCTAssertEqual(cookie.value, "v")
        XCTAssertEqual(cookie.domain, ".example.com")
        XCTAssertTrue(cookie.isSecure)
        XCTAssertTrue(cookie.isHTTPOnly)
        XCTAssertEqual(cookie.sameSite, .strict)
    }

    func testInitFromHTTPCookieWithoutFlags() throws {
        let httpCookie = try XCTUnwrap(HTTPCookie(properties: [
            .name: "a", .value: "b", .domain: "example.com", .path: "/",
        ]))
        let cookie = HybridWebCookie(httpCookie)
        XCTAssertFalse(cookie.isSecure)
        XCTAssertFalse(cookie.isHTTPOnly)
        XCTAssertNil(cookie.sameSite)
        XCTAssertNil(cookie.expiresAt)
    }

    func testInitFromHTTPCookieWithLaxPolicy() throws {
        let httpCookie = try XCTUnwrap(HTTPCookie(properties: [
            .name: "a", .value: "b", .domain: "example.com", .path: "/",
            .sameSitePolicy: HTTPCookieStringPolicy.sameSiteLax,
        ]))
        XCTAssertEqual(HybridWebCookie(httpCookie).sameSite, .lax)
    }

    func testApplicability() throws {
        let cookie = HybridWebCookie(name: "a", value: "b", domain: ".example.com", path: "/a", isSecure: false)
        XCTAssertTrue(cookie.isApplicable(to: try XCTUnwrap(URL(string: "https://x.example.com/a/b"))))
        XCTAssertTrue(cookie.isApplicable(to: try XCTUnwrap(URL(string: "https://example.com/a"))))
        XCTAssertTrue(cookie.isApplicable(to: try XCTUnwrap(URL(string: "https://EXAMPLE.com/a/"))))
        XCTAssertFalse(cookie.isApplicable(to: try XCTUnwrap(URL(string: "https://example.org/a"))))
        XCTAssertFalse(cookie.isApplicable(to: try XCTUnwrap(URL(string: "https://example.com/b"))))
        XCTAssertFalse(cookie.isApplicable(to: try XCTUnwrap(URL(string: "https://example.com/ab"))))
        XCTAssertFalse(cookie.isApplicable(to: try XCTUnwrap(URL(string: "https://badexample.com/a"))))

        let secure = HybridWebCookie(name: "a", value: "b", domain: ".example.com", path: "/a", isSecure: true)
        XCTAssertFalse(secure.isApplicable(to: try XCTUnwrap(URL(string: "http://example.com/a"))))
        XCTAssertTrue(secure.isApplicable(to: try XCTUnwrap(URL(string: "https://example.com/a"))))
    }

    func testHostOnlyCookieAppliesToItsHostOnly() throws {
        let hostOnly = HybridWebCookie(name: "a", value: "b", domain: "example.com")
        XCTAssertTrue(hostOnly.isApplicable(to: try XCTUnwrap(URL(string: "https://EXAMPLE.com/"))))
        XCTAssertFalse(hostOnly.isApplicable(to: try XCTUnwrap(URL(string: "https://sub.example.com/"))))

        let domainCookie = HybridWebCookie(name: "a", value: "b", domain: ".example.com")
        XCTAssertTrue(domainCookie.isApplicable(to: try XCTUnwrap(URL(string: "https://example.com/"))))
        XCTAssertTrue(domainCookie.isApplicable(to: try XCTUnwrap(URL(string: "https://sub.example.com/"))))
    }

    func testApplicabilityComparesTheEncodedPath() throws {
        let cookie = HybridWebCookie(name: "a", value: "b", domain: "h", path: "/app/")
        XCTAssertTrue(cookie.isApplicable(to: try XCTUnwrap(URL(string: "https://h/app/"))))
        XCTAssertTrue(cookie.isApplicable(to: try XCTUnwrap(URL(string: "https://h/app/x"))))
        XCTAssertFalse(cookie.isApplicable(to: try XCTUnwrap(URL(string: "https://h/app"))))

        // An encoded slash is not a segment boundary.
        let narrow = HybridWebCookie(name: "a", value: "b", domain: "h", path: "/a")
        XCTAssertTrue(narrow.isApplicable(to: try XCTUnwrap(URL(string: "https://h/a/b"))))
        XCTAssertFalse(narrow.isApplicable(to: try XCTUnwrap(URL(string: "https://h/a%2Fb"))))
    }

    func testApplicabilityTreatsEmptyPathAsRoot() throws {
        let cookie = HybridWebCookie(name: "a", value: "b", domain: "example.com", path: "/")
        XCTAssertTrue(cookie.isApplicable(to: try XCTUnwrap(URL(string: "https://example.com"))))
    }

    func testKeyIgnoresLeadingDotAndCase() {
        let a = HybridWebCookie(name: "n", value: "1", domain: ".Example.com")
        let b = HybridWebCookie(name: "n", value: "2", domain: "example.com")
        XCTAssertEqual(a.key, b.key)
        XCTAssertEqual(a.key.domain, "example.com")
    }

    func testNormalizedTruncatesExpiry() {
        let cookie = HybridWebCookie(
            name: "n", value: "v", domain: ".Example.COM",
            expiresAt: Date(timeIntervalSince1970: 10.7)
        )
        let normalized = cookie.normalized()
        XCTAssertEqual(normalized.expiresAt, Date(timeIntervalSince1970: 10))
        XCTAssertEqual(normalized.domain, "example.com")
    }

    func testNormalizedDefaultsSameSiteOnlyWhenNil() {
        let none = HybridWebCookie(name: "n", value: "v", domain: "example.com", sameSite: nil)
        XCTAssertEqual(none.normalized().sameSite, .lax)
        let strict = HybridWebCookie(name: "n", value: "v", domain: "example.com", sameSite: .strict)
        XCTAssertEqual(strict.normalized().sameSite, .strict)
    }

    func testNormalizedIsIdempotent() {
        let cookie = HybridWebCookie(
            name: "n", value: "v", domain: ".Example.COM",
            expiresAt: Date(timeIntervalSince1970: 10.7), sameSite: nil
        )
        let once = cookie.normalized()
        XCTAssertEqual(once.normalized(), once)
    }

    func testDomainMatcher() {
        let wide = HybridWebCookieDomain.domainAndSubdomains("example.com")
        XCTAssertTrue(wide.matches(cookieDomain: ".a.example.com"))
        XCTAssertTrue(wide.matches(cookieDomain: "example.com"))
        XCTAssertTrue(wide.matches(cookieDomain: ".EXAMPLE.com"))
        XCTAssertFalse(wide.matches(cookieDomain: "badexample.com"))
        XCTAssertFalse(wide.matches(cookieDomain: ".badexample.com"))

        let exact = HybridWebCookieDomain.exact("example.com")
        XCTAssertTrue(exact.matches(cookieDomain: ".example.com"))
        XCTAssertFalse(exact.matches(cookieDomain: "a.example.com"))
    }
}
