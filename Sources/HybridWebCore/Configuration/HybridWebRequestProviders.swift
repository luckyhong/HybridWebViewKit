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
    /// Domain the cookie applies to. A leading dot includes subdomains.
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
