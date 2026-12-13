import Foundation

/// Selects cookies by domain.
public struct HybridWebCookieDomain: Sendable, Hashable {
    private enum Kind: Sendable, Hashable {
        case exact
        case domainAndSubdomains
    }

    private let kind: Kind
    private let domain: String

    /// Matches only cookies whose domain is `domain`.
    public static func exact(_ domain: String) -> HybridWebCookieDomain {
        HybridWebCookieDomain(kind: .exact, domain: HybridWebCookie.normalizedDomain(domain))
    }

    /// Matches cookies whose domain is `domain` or one of its subdomains.
    public static func domainAndSubdomains(_ domain: String) -> HybridWebCookieDomain {
        HybridWebCookieDomain(kind: .domainAndSubdomains, domain: HybridWebCookie.normalizedDomain(domain))
    }

    /// Whether `cookieDomain` falls in this selection. A leading dot and letter case are ignored.
    public func matches(cookieDomain: String) -> Bool {
        let candidate = HybridWebCookie.normalizedDomain(cookieDomain)
        switch kind {
        case .exact:
            return candidate == domain
        case .domainAndSubdomains:
            return candidate == domain || candidate.hasSuffix("." + domain)
        }
    }
}
