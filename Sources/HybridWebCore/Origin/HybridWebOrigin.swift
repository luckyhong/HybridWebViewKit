import Foundation

/// A normalized web origin: scheme, host and effective port.
///
/// Origins are the unit of trust for the bridge. Two URLs share an origin only when their
/// lower-cased scheme, lower-cased host (without a trailing dot) and effective port are equal.
/// Paths, queries, fragments and user info never take part in the comparison.
///
/// Opaque origins (`about:`, `data:`, `blob:`, `file:` and other URLs without a host) cannot be
/// represented and make the failable initializers return `nil`.
public struct HybridWebOrigin: Hashable, Sendable, CustomStringConvertible {
    /// Lower-cased scheme, for example `https`.
    public let scheme: String
    /// Lower-cased host without a trailing dot, for example `example.com`.
    public let host: String
    /// Effective port. `nil` only for schemes without a well-known default port and no explicit port.
    public let port: Int?

    /// Creates an origin from explicit components.
    ///
    /// - Parameters:
    ///   - scheme: The URL scheme. Case-insensitive.
    ///   - host: The host name. Case-insensitive; a trailing dot is removed.
    ///   - port: The port. `nil` or `0` means the scheme's default port.
    /// - Returns: `nil` when the scheme or host is empty.
    public init?(scheme: String, host: String, port: Int? = nil) {
        let normalizedScheme = scheme.lowercased()
        var normalizedHost = Self.asciiHost(host).lowercased()
        if normalizedHost.hasSuffix(".") {
            normalizedHost.removeLast()
        }
        guard !normalizedScheme.isEmpty, !normalizedHost.isEmpty else { return nil }
        self.scheme = normalizedScheme
        self.host = normalizedHost
        if let port, port > 0 {
            self.port = port
        } else {
            self.port = Self.defaultPort(forScheme: normalizedScheme)
        }
    }

    /// Creates the origin of a URL, or `nil` for opaque origins.
    ///
    /// Internationalized host names are compared in their ASCII (punycode) form, which is also what
    /// WebKit reports for security origins.
    public init?(url: URL) {
        let url = url.absoluteURL
        guard
            let scheme = url.scheme,
            let host = url.host,
            !Self.opaqueSchemes.contains(scheme.lowercased())
        else { return nil }
        self.init(scheme: scheme, host: host, port: url.port)
    }

    /// `scheme://host` with `:port` appended only when it differs from the scheme's default.
    public var description: String {
        if let port, port != Self.defaultPort(forScheme: scheme) {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    /// Whether the origin uses a scheme with transport security (`https` or `wss`).
    public var isPotentiallyTrustworthy: Bool {
        scheme == "https" || scheme == "wss"
    }

    /// Default port of well-known schemes.
    public static func defaultPort(forScheme scheme: String) -> Int? {
        switch scheme.lowercased() {
        case "http", "ws": 80
        case "https", "wss": 443
        default: nil
        }
    }

    /// The punycode form of a host that contains non-ASCII characters; other hosts unchanged.
    private static func asciiHost(_ host: String) -> String {
        guard !host.allSatisfy(\.isASCII) else { return host }
        return URL(string: "https://\(host)/")?.host ?? host
    }

    private static let opaqueSchemes: Set<String> = ["about", "data", "blob", "file", "javascript"]
}

/// Describes which origins a rule applies to.
public enum HybridWebOriginMatcher: Hashable, Sendable {
    /// Matches exactly one origin.
    case exact(HybridWebOrigin)
    /// Matches `host` and every subdomain of it, on `scheme` and that scheme's default port.
    ///
    /// Subdomain matching must be chosen explicitly: trusting `example.com` never implies
    /// trusting `sub.example.com` unless this case is used.
    case domainAndSubdomains(host: String, scheme: String)

    /// Convenience for `.exact` built from a URL string such as `https://example.com`.
    ///
    /// - Returns: `nil` when the string has no non-opaque origin.
    public static func exact(_ string: String) -> HybridWebOriginMatcher? {
        guard let url = URL(string: string), let origin = HybridWebOrigin(url: url) else { return nil }
        return .exact(origin)
    }

    /// Whether `origin` satisfies this matcher.
    public func matches(_ origin: HybridWebOrigin) -> Bool {
        switch self {
        case .exact(let expected):
            return origin == expected
        case .domainAndSubdomains(let host, let scheme):
            guard let base = HybridWebOrigin(scheme: scheme, host: host) else { return false }
            guard origin.scheme == base.scheme, origin.port == base.port else { return false }
            return origin.host == base.host || origin.host.hasSuffix("." + base.host)
        }
    }
}
