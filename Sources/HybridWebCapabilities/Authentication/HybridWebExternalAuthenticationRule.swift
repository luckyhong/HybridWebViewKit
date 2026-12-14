import Foundation
import HybridWebCore

/// Why a ``HybridWebExternalAuthenticationRule`` could not be created.
public enum HybridWebExternalAuthenticationError: Error, Equatable {
    /// An `.https` callback needs iOS 17.4 or later.
    case httpsCallbackUnavailable
    /// A custom-scheme callback needs a non-empty scheme.
    case emptyCallbackScheme
    /// The callback is malformed: a custom scheme that is not a valid URL scheme, or an `https` callback
    /// whose host is not a bare host name or whose path does not start with `/`.
    case invalidCallback
}

/// Describes an identity provider whose sign-in page is handed to the system's authentication session
/// (`ASWebAuthenticationSession`) instead of being loaded in the web view.
public struct HybridWebExternalAuthenticationRule: Sendable {
    /// How the system session recognizes the end of the sign-in.
    public enum Callback: Sendable, Equatable {
        /// The identity provider redirects to a URL with this custom scheme.
        case customScheme(String)
        /// The identity provider redirects to this universal link. Needs iOS 17.4 or later.
        case https(host: String, path: String)
    }

    /// Whether a navigation to the URL should be handed to the system session.
    public let matches: @Sendable (URL) -> Bool
    /// The redirect that ends the sign-in.
    public let callback: Callback
    /// Whether the system session shares no cookies or website data with the browser.
    public let prefersEphemeralSession: Bool

    /// Creates a rule.
    ///
    /// The callback URL should not match any rule of the same authenticator: the default handling drops
    /// such a callback instead of handing it off again.
    ///
    /// - Throws: ``HybridWebExternalAuthenticationError/emptyCallbackScheme`` for an empty custom scheme,
    ///   ``HybridWebExternalAuthenticationError/httpsCallbackUnavailable`` for an `.https` callback below iOS 17.4,
    ///   and ``HybridWebExternalAuthenticationError/invalidCallback`` for a custom scheme that is not a valid
    ///   URL scheme (an ASCII letter followed by letters, digits, `+`, `-` or `.`) or an `.https` callback whose
    ///   host is not a bare ASCII host name (letters, digits, `-` and `.`; no scheme, port or slash) or whose
    ///   path does not start with `/` or contains whitespace, `?` or `#`.
    public init(
        callback: Callback,
        prefersEphemeralSession: Bool = false,
        matches: @escaping @Sendable (URL) -> Bool
    ) throws(HybridWebExternalAuthenticationError) {
        switch callback {
        case .customScheme(let scheme):
            if scheme.isEmpty { throw .emptyCallbackScheme }
            guard Self.isValidScheme(scheme) else { throw .invalidCallback }
        case .https(let host, let path):
            guard #available(iOS 17.4, *) else { throw .httpsCallbackUnavailable }
            guard Self.isValidHost(host), Self.isValidPath(path) else { throw .invalidCallback }
        }
        self.matches = matches
        self.callback = callback
        self.prefersEphemeralSession = prefersEphemeralSession
    }

    // MARK: - Callback validation

    private static let letters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
    private static let digits = Set("0123456789")

    /// RFC 3986: `ALPHA *( ALPHA / DIGIT / "+" / "-" / "." )`.
    private static func isValidScheme(_ scheme: String) -> Bool {
        guard let first = scheme.first, letters.contains(first) else { return false }
        return scheme.allSatisfy { letters.contains($0) || digits.contains($0) || "+-.".contains($0) }
    }

    private static func isValidHost(_ host: String) -> Bool {
        !host.isEmpty && host.allSatisfy { letters.contains($0) || digits.contains($0) || "-.".contains($0) }
    }

    private static func isValidPath(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains { $0.isWhitespace || $0 == "?" || $0 == "#" }
    }

    /// A rule that matches `https` URLs on exactly the given hosts (case-insensitive, no subdomains) whose
    /// path equals `pathPrefix` or continues below it on a segment boundary (`/oauth` matches `/oauth` and
    /// `/oauth/authorize`, not `/oauthx`). The default prefix `/` matches every path.
    public static func hosts(
        _ hosts: [String],
        pathPrefix: String = "/",
        callback: Callback,
        prefersEphemeralSession: Bool = false
    ) throws(HybridWebExternalAuthenticationError) -> Self {
        let allowedHosts = Set(hosts.map { $0.lowercased() })
        var prefix = pathPrefix
        while prefix.count > 1, prefix.hasSuffix("/") { prefix.removeLast() }
        if !prefix.hasPrefix("/") { prefix = "/" + prefix }
        let normalizedPrefix = prefix
        return try Self(callback: callback, prefersEphemeralSession: prefersEphemeralSession) { url in
            guard url.scheme?.lowercased() == "https",
                  let host = url.host?.lowercased(),
                  allowedHosts.contains(host)
            else { return false }
            if normalizedPrefix == "/" { return true }
            let path = url.path
            return path == normalizedPrefix || path.hasPrefix(normalizedPrefix + "/")
        }
    }
}

/// Routes top-level `GET` navigations that match an external authentication rule to the host's router.
package struct HybridWebExternalAuthenticationPolicy: HybridWebNavigationPolicy {
    package let rules: [HybridWebExternalAuthenticationRule]

    package init(rules: [HybridWebExternalAuthenticationRule]) {
        self.rules = rules
    }

    @MainActor
    package func decision(for request: HybridWebNavigationRequest) -> HybridWebNavigationDecision? {
        // A hand-off carries only the URL, so a POST (for example a SAML POST binding) would lose its body.
        guard request.isMainFrame || request.targetsNewWindow, request.httpMethod == "GET", let url = request.url else {
            return nil
        }
        return rules.contains { $0.matches(url) } ? .route(url) : nil
    }
}
