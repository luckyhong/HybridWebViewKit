import Foundation

/// A session configuration that can never work. Thrown by the `validated()` methods.
public enum HybridWebConfigurationError: Error, Sendable, Equatable {
    /// A hybrid session has no bridge access rules.
    case bridgeWithoutAccessRules
    /// A hybrid session supports no protocol version.
    case bridgeWithoutProtocolVersions
    /// A numeric setting that must be greater than zero is not. The associated value names the setting.
    case nonPositiveValue(String)
    /// The content source cannot be loaded in the chosen mode, for example a remote URL in a local document session.
    case contentSourceNotAllowed(HybridWebModeKind)
    /// The initial URL of a hybrid session is not covered by any access rule.
    case initialOriginNotTrusted(String)
    /// A requested feature needs a newer iOS version. The associated value names the feature.
    case unavailableOnThisOSVersion(String)
    /// A custom scheme is invalid or collides with one handled by WebKit.
    case invalidScheme(String)
    /// Bridge plugins were given to a session whose mode is not ``HybridWebMode/hybrid(_:)``.
    case bridgePluginsRequireHybridMode
    /// A bridge plugin, method or event name is invalid or registered twice. The associated value names it.
    case invalidBridgeRegistration(String)
    /// A public key pin's host is not a bare ASCII host name (see `HybridWebPublicKeyPin.host`), the pin
    /// has no hashes, or a hash is not a Base64 encoded 32-byte SHA-256 value. The associated value is the
    /// pin's host.
    case invalidPublicKeyPin(String)
    /// Public key pins are configured on a session that uses the shared default data store.
    case publicKeyPinsRequireIsolatedDataStore
    /// The same identified data store was used with a different set of pins earlier in the process, by
    /// an open or a closed session. A store keeps one set of pins for its whole life: within a running
    /// process, use a new identifier to change them; removing the store's data does not release them.
    case conflictingPublicKeyPins
}
