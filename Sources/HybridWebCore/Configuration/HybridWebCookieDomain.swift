import Foundation

/// Selects cookies by domain.
///
/// The domain is compared without a leading dot and without regard to letter case. A domain that is
/// empty once a leading dot is removed (`""` or `"."`) selects nothing useful; ``HybridWebCookieSync``
/// treats it as a programming error.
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

    /// Whether the domain is empty once a leading dot is removed.
    package var isEmpty: Bool {
        domain.isEmpty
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
