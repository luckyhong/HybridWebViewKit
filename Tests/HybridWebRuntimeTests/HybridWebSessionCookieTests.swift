@_spi(HybridWebUnsafe) import HybridWebRuntime
import HybridWebCore
import HybridWebTestSupport
import XCTest

final class HybridWebSessionCookieTests: RuntimeTestCase {
    private func makeNonPersistentSession(_ path: String = "/index.html") throws -> HybridWebSession {
        var configuration = browserConfiguration(path)
        configuration.dataStore = .nonPersistent
        return try makeSession(configuration)
    }

    private func localCookie(_ name: String, value: String = "1", path: String = "/") -> HybridWebCookie {
        HybridWebCookie(
            name: name, value: value, domain: "127.0.0.1", path: path,
            isSecure: false, isHTTPOnly: false, sameSite: nil
        )
    }

    func testSetThenReadCookie() async throws {
        let session = try makeNonPersistentSession()
        let stored = await session.setCookie(localCookie("s", value: "abc"))
        XCTAssertTrue(stored)
        let cookies = await session.cookies(for: server.url("/"))
        XCTAssertEqual(cookies.map(\.name), ["s"])
        XCTAssertEqual(cookies.first?.value, "abc")
        XCTAssertEqual(cookies.first?.domain, "127.0.0.1")
    }

    func testCookiesForURLFiltersByApplicability() async throws {
        let session = try makeNonPersistentSession()
        let rootStored = await session.setCookie(localCookie("root"))
        let deepStored = await session.setCookie(localCookie("deep", path: "/deep"))
        XCTAssertTrue(rootStored)
        XCTAssertTrue(deepStored)

        let atRoot = await session.cookies(for: server.url("/"))
        XCTAssertEqual(atRoot.map(\.name), ["root"])
        let all = await session.cookies()
        XCTAssertEqual(Set(all.map(\.name)), ["root", "deep"])
    }

    func testPageCookieIsVisible() async throws {
        server.route("/index.html", response: .html("<p>ok</p>"))
        let session = try makeNonPersistentSession()
        session.load()
        try await session.waitForFinish()
        _ = try await session.evaluateJavaScript("document.cookie = 'p=1; path=/'; true")
        let cookies = await session.cookies()
        XCTAssertTrue(cookies.contains { $0.name == "p" && $0.value == "1" })
    }

    func testDeleteCookies() async throws {
        server.route("/index.html", response: .html("<p>ok</p>"))
        let session = try makeNonPersistentSession()
        session.load()
        try await session.waitForFinish()
        _ = try await session.evaluateJavaScript("document.cookie = 'p=1; path=/'; true")
        let kept = await session.setCookie(localCookie("keep"))
        XCTAssertTrue(kept)

        await session.deleteCookies { $0.name == "p" }
        let cookies = await session.cookies()
        XCTAssertEqual(cookies.map(\.name), ["keep"])
    }

    func testInvalidCookieIsRefused() async throws {
        let session = try makeNonPersistentSession()
        let stored = await session.setCookie(
            HybridWebCookie(name: "bad", value: "1", domain: "", isSecure: false)
        )
        XCTAssertFalse(stored)
        let cookies = await session.cookies()
        XCTAssertTrue(cookies.isEmpty)
    }
}
