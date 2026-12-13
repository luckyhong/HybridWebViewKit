import Foundation
import HybridWebCore
import WebKit

extension HybridWebSession {
    /// Returns the cookies held by this session's website data store.
    ///
    /// - Parameter url: When given, only cookies that apply to this URL are returned (see
    ///   ``HybridWebCookie/isApplicable(to:)``). When `nil`, every cookie in the store is returned.
    public func cookies(for url: URL? = nil) async -> [HybridWebCookie] {
        let all = await cookieStore.allHTTPCookies()
        let converted = all.map(HybridWebCookie.init)
        guard let url else { return converted }
        return converted.filter { $0.isApplicable(to: url) }
    }

    /// Writes `cookie` to this session's website data store.
    ///
    /// - Returns: `false` when the cookie is unusable, that is when its name or domain is empty or
    ///   Foundation cannot represent its values. Nothing is written in that case.
    @discardableResult
    public func setCookie(_ cookie: HybridWebCookie) async -> Bool {
        // Foundation accepts an empty domain, but WebKit would store a cookie that matches no site.
        guard !cookie.name.isEmpty, !cookie.domain.drop(while: { $0 == "." }).isEmpty,
              let httpCookie = cookie.httpCookie else { return false }
        await cookieStore.setHTTPCookie(httpCookie)
        return true
    }

    /// Deletes every cookie in this session's website data store for which `predicate` returns `true`.
    ///
    /// The stored `HTTPCookie` objects are deleted as they were read, so the match is exact.
    public func deleteCookies(where predicate: @Sendable (HybridWebCookie) -> Bool) async {
        let all = await cookieStore.allHTTPCookies()
        for cookie in all where predicate(HybridWebCookie(cookie)) {
            await cookieStore.deleteHTTPCookie(cookie)
        }
    }

    private var cookieStore: WKHTTPCookieStore {
        webView.configuration.websiteDataStore.httpCookieStore
    }
}

@MainActor
private extension WKHTTPCookieStore {
    func allHTTPCookies() async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            getAllCookies { continuation.resume(returning: $0) }
        }
    }

    func setHTTPCookie(_ cookie: HTTPCookie) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            setCookie(cookie) { continuation.resume() }
        }
    }

    func deleteHTTPCookie(_ cookie: HTTPCookie) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            delete(cookie) { continuation.resume() }
        }
    }
}
