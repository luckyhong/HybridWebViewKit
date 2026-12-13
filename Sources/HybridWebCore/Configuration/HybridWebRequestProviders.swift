import Foundation

/// Adds HTTP header fields to main-frame requests the session sends itself.
///
/// WebKit offers no way to add headers to requests a page makes on its own (sub-resources, `fetch`,
/// link clicks that WebKit follows). The session therefore applies providers to the initial load and
/// to reloads it starts; hosts that need a header on in-page navigations can cancel and
/// ``HybridWebNavigationDecision/replace(_:)`` the navigation from a navigation policy.
public protocol HybridWebRequestHeaderProviding: Sendable {
    /// Header fields for `url`. Return an empty dictionary to add nothing.
    ///
    /// - Parameters:
    ///   - url: The URL of the main-frame request about to be sent.
    ///   - isInitialLoad: Whether the request loads the session's content source for the first time.
    @MainActor
    func headerFields(for url: URL, isInitialLoad: Bool) async -> [String: String]
}

/// Supplies cookies that must be present in the session's cookie store before a URL loads.
public protocol HybridWebCookieProviding: Sendable {
    /// Cookies to set before `url` is loaded. Called before the initial load and before reloads.
    @MainActor
    func cookies(for url: URL) async -> [HybridWebCookie]
}

/// A cookie described without `HTTPCookie`, so providers stay plain value types.
public struct HybridWebCookie: Sendable, Hashable {
    public var name: String
    public var value: String
    /// Domain the cookie applies to. Without a leading dot the cookie applies to that host only; with a
    /// leading dot it applies to the domain and its subdomains.
    public var domain: String
    public var path: String
    public var expiresAt: Date?
    public var isSecure: Bool
    public var isHTTPOnly: Bool
    public var sameSite: HybridWebCookieSameSite?

    public init(
        name: String,
        value: String,
        domain: String,
        path: String = "/",
        expiresAt: Date? = nil,
        isSecure: Bool = true,
        isHTTPOnly: Bool = true,
        sameSite: HybridWebCookieSameSite? = .lax
    ) {
        self.name = name
        self.value = value
        self.domain = domain
        self.path = path
        self.expiresAt = expiresAt
        self.isSecure = isSecure
        self.isHTTPOnly = isHTTPOnly
        self.sameSite = sameSite
    }

    /// Creates a cookie from `cookie`, keeping the secure, HTTP-only and `SameSite` attributes.
    ///
    /// A `SameSite` policy other than lax or strict (for example `none`) maps to `nil`.
    public init(_ cookie: HTTPCookie) {
        let sameSite: HybridWebCookieSameSite? = switch cookie.sameSitePolicy {
        case HTTPCookieStringPolicy.sameSiteLax: .lax
        case HTTPCookieStringPolicy.sameSiteStrict: .strict
        default: nil
        }
        self.init(
            name: cookie.name,
            value: cookie.value,
            domain: cookie.domain,
            path: cookie.path,
            expiresAt: cookie.expiresDate,
            isSecure: cookie.isSecure,
            isHTTPOnly: cookie.isHTTPOnly,
            sameSite: sameSite
        )
    }

    /// Whether a request to `url` would carry this cookie.
    ///
    /// A domain without a leading dot matches only the URL host itself; with a leading dot it matches that
    /// domain and its subdomains (RFC 6265 host-only and domain cookies, section 5.1.3, with case folded).
    /// The path matches the URL's percent-encoded path on a segment boundary (section 5.1.4), and a secure
    /// cookie applies to `https` only. Expiry is not considered.
    public func isApplicable(to url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if isSecure, url.scheme?.lowercased() != "https" { return false }
        let cookieDomain = Self.normalizedDomain(domain)
        let includesSubdomains = domain.hasPrefix(".")
        guard host == cookieDomain || (includesSubdomains && host.hasSuffix("." + cookieDomain)) else { return false }
        return Self.pathMatches(cookiePath: path, url: url)
    }

    /// RFC 6265 section 5.1.4, on the URL's path as sent (percent-encoded, trailing slash kept).
    private static func pathMatches(cookiePath: String, url: URL) -> Bool {
        let encodedPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
        let requestPath = encodedPath.isEmpty ? "/" : encodedPath
        let cookiePath = cookiePath.isEmpty ? "/" : cookiePath
        if requestPath == cookiePath { return true }
        guard requestPath.hasPrefix(cookiePath) else { return false }
        if cookiePath.hasSuffix("/") { return true }
        // The cookie path ends exactly where a path segment of the request ends.
        let remainder = requestPath.dropFirst(cookiePath.count)
        return remainder.first == "/"
    }

    /// Identity of this cookie in a cookie store.
    package var key: HybridWebCookieKey {
        HybridWebCookieKey(name: name, domain: Self.normalizedDomain(domain), path: path)
    }

    /// A copy with the domain lower-cased and stripped of its leading dot, the expiry truncated to whole
    /// seconds, and a missing `SameSite` set to lax, so cookies from different stores compare equal.
    package func normalized() -> HybridWebCookie {
        var copy = self
        copy.domain = Self.normalizedDomain(domain)
        if let expiresAt {
            copy.expiresAt = Date(timeIntervalSince1970: expiresAt.timeIntervalSince1970.rounded(.down))
        }
        if copy.sameSite == nil {
            copy.sameSite = .lax
        }
        return copy
    }

    static func normalizedDomain(_ domain: String) -> String {
        let lowered = domain.lowercased()
        return lowered.hasPrefix(".") ? String(lowered.dropFirst()) : lowered
    }

    /// The equivalent `HTTPCookie`, or `nil` when Foundation rejects the values.
    public var httpCookie: HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: domain,
            .path: path,
        ]
        if let expiresAt {
            properties[.expires] = expiresAt
        }
        if isSecure {
            properties[.secure] = "TRUE"
        }
        if isHTTPOnly {
            properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE"
        }
        if let sameSite {
            properties[.sameSitePolicy] = sameSite.httpCookieValue
        }
        return HTTPCookie(properties: properties)
    }
}

/// The `SameSite` attribute of a cookie.
public enum HybridWebCookieSameSite: String, Sendable, Hashable {
    case lax
    case strict

    var httpCookieValue: HTTPCookieStringPolicy {
        switch self {
        case .lax: .sameSiteLax
        case .strict: .sameSiteStrict
        }
    }
}

/// Identifies a cookie: name, domain (without leading dot, lower-cased) and path.
package struct HybridWebCookieKey: Hashable, Sendable {
    package var name: String
    package var domain: String
    package var path: String
}
