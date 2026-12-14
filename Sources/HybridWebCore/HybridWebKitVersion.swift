/// Version information for HybridWebViewKit.
///
/// The package version and the bridge protocol version evolve independently:
/// a package release may keep the same protocol, and the JavaScript SDK negotiates
/// against ``bridgeProtocol`` during the handshake.
public enum HybridWebKitVersion {
    /// Semantic version of the Swift package.
    public static let package = "0.3.0"

    /// Version of the native/JavaScript bridge protocol implemented by this package.
    public static let bridgeProtocol = "1.0"
}
