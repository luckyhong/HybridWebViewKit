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
}
