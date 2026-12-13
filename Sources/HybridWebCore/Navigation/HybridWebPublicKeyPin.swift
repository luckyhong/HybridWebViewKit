import Foundation

/// A declarative public key pin for a host.
///
/// A session whose navigation configuration lists pins trusts a server for a matching host only when
/// the server's certificate chain contains a certificate whose SubjectPublicKeyInfo SHA-256 hash is
/// one of ``sha256Base64``. Pins can only be used with an isolated data store; see
/// ``HybridWebConfigurationError/publicKeyPinsRequireIsolatedDataStore``.
///
/// Configure at least two hashes per host (the current key and a backup key) so a key rotation does
/// not lock users out.
public struct HybridWebPublicKeyPin: Sendable, Hashable {
    /// The pinned host name, compared case-insensitively and without a trailing dot.
    ///
    /// A bare ASCII host name or IPv4 address: no scheme, path, port, whitespace, wildcard or empty label
    /// (a leading dot, two dots in a row, or more than one trailing dot). Write an
    /// internationalized domain name in its punycode form (`xn--…`). Use ``includesSubdomains`` instead of
    /// a `*` wildcard. Validation fails with ``HybridWebConfigurationError/invalidPublicKeyPin(_:)`` otherwise.
    public var host: String
    /// Whether subdomains of ``host`` are pinned as well.
    public var includesSubdomains: Bool
    /// Base64 encoded SHA-256 hashes (32 bytes each) of acceptable SubjectPublicKeyInfo structures.
    public var sha256Base64: Set<String>

    public init(host: String, includesSubdomains: Bool = false, sha256Base64: Set<String>) {
        self.host = host
        self.includesSubdomains = includesSubdomains
        self.sha256Base64 = sha256Base64
    }

    /// Whether this pin applies to `host`. Both sides are compared lower-cased, without one trailing dot.
    ///
    /// The argument is a bare host name without a port, such as `URLProtectionSpace.host`.
    public func matches(host candidate: String) -> Bool {
        let candidate = Self.normalizedHost(candidate)
        let pinned = Self.normalizedHost(host)
        if candidate == pinned { return true }
        return includesSubdomains && candidate.hasSuffix("." + pinned)
    }

    /// `host` lower-cased and without one trailing dot, the form in which pins compare host names.
    package static func normalizedHost(_ host: String) -> String {
        let host = host.lowercased()
        return host.hasSuffix(".") ? String(host.dropLast()) : host
    }

    /// Whether `host` is a bare ASCII host name; see ``host``.
    package static func isValidHost(_ host: String) -> Bool {
        let normalized = normalizedHost(host)
        // No empty labels: a leading dot, consecutive dots or a second trailing dot would never match.
        let labels = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.contains(where: \.isEmpty) else { return false }
        // Printable ASCII only, which also excludes whitespace and control characters.
        return normalized.unicodeScalars.allSatisfy { scalar in
            (0x21...0x7E).contains(scalar.value) && scalar != "/" && scalar != ":" && scalar != "*"
        }
    }
}

/// Why a server trust challenge failed a public key pin check.
public enum HybridWebPinFailureReason: Sendable, Equatable {
    /// The system did not trust the certificate chain.
    case untrusted
    /// The chain is trusted, but none of its keys matches a pinned hash.
    case noMatchingKey
    /// No certificate matched, and the chain was missing or contained a certificate that could not be read.
    /// Unreadable certificates do not fail a chain in which another certificate matches.
    case unreadableCertificate
}

extension HybridWebNavigationConfiguration {
    /// The union of the decoded hashes of every pin that matches `host`, or `nil` when no pin matches.
    package func pinnedKeyHashes(forHost host: String) -> Set<Data>? {
        let matching = publicKeyPins.filter { $0.matches(host: host) }
        guard !matching.isEmpty else { return nil }
        var hashes = Set<Data>()
        for pin in matching {
            for value in pin.sha256Base64 {
                if let data = Data(base64Encoded: value), data.count == 32 { hashes.insert(data) }
            }
        }
        return hashes
    }
}
