import Foundation

/// Which pages may use the bridge in a ``HybridWebMode/hybrid(_:)`` session, and within which limits.
///
/// Trust is granted per origin, per frame and per method. A frame may call a method only when at
/// least one ``HybridWebBridgeAccessRule`` matches all three. The origin is always taken from WebKit's
/// security origin of the calling frame, never from anything the page reports about itself.
public struct HybridWebBridgeConfiguration: Sendable, Equatable {
    /// Access rules. An empty list means no page can use the bridge.
    public var accessRules: [HybridWebBridgeAccessRule]
    /// Resource limits applied to every frame.
    public var limits: HybridWebBridgeLimits
    /// Protocol versions the native side speaks, used to negotiate with the JavaScript SDK.
    public var supportedProtocolVersions: [HybridWebBridgeProtocolVersion]
    /// Seconds a page has to complete the handshake after the SDK is injected; calls made before the
    /// handshake completes wait for it and fail once this elapses.
    public var handshakeTimeout: TimeInterval

    public init(
        accessRules: [HybridWebBridgeAccessRule],
        limits: HybridWebBridgeLimits = .default,
        supportedProtocolVersions: [HybridWebBridgeProtocolVersion] = [.current],
        handshakeTimeout: TimeInterval = 10
    ) {
        self.accessRules = accessRules
        self.limits = limits
        self.supportedProtocolVersions = supportedProtocolVersions
        self.handshakeTimeout = handshakeTimeout
    }

    /// Whether any rule trusts `origin` for a frame of the given kind.
    ///
    /// Used to decide where the JavaScript SDK is injected and whether a main-frame navigation
    /// leaves the trusted area.
    public func trusts(_ origin: HybridWebOrigin, isMainFrame: Bool) -> Bool {
        accessRules.contains { $0.origin.matches(origin) && $0.frames.includes(isMainFrame: isMainFrame) }
    }

    /// Checks the configuration for values that can never work.
    public func validated() throws(HybridWebConfigurationError) -> Self {
        guard !accessRules.isEmpty else { throw .bridgeWithoutAccessRules }
        guard !supportedProtocolVersions.isEmpty else { throw .bridgeWithoutProtocolVersions }
        guard handshakeTimeout > 0 else { throw .nonPositiveValue("handshakeTimeout") }
        try limits.validate()
        return self
    }
}

/// Grants bridge access to frames of matching origins.
public struct HybridWebBridgeAccessRule: Sendable, Hashable {
    /// Origins the rule applies to.
    public var origin: HybridWebOriginMatcher
    /// Frames the rule applies to.
    public var frames: HybridWebBridgeFrameScope
    /// Methods the rule grants.
    public var methods: HybridWebBridgeMethodSelector

    public init(
        origin: HybridWebOriginMatcher,
        frames: HybridWebBridgeFrameScope = .mainFrameOnly,
        methods: HybridWebBridgeMethodSelector = .all
    ) {
        self.origin = origin
        self.frames = frames
        self.methods = methods
    }
}

/// Frames an access rule applies to. A sub-frame must itself have a matching origin either way.
public enum HybridWebBridgeFrameScope: Sendable, Hashable {
    /// Only the top-level document.
    case mainFrameOnly
    /// The top-level document and every sub-frame whose origin matches the rule.
    case allFrames

    /// Whether a frame of this kind is covered.
    public func includes(isMainFrame: Bool) -> Bool {
        switch self {
        case .mainFrameOnly: isMainFrame
        case .allFrames: true
        }
    }
}

/// Methods an access rule grants.
public enum HybridWebBridgeMethodSelector: Sendable, Hashable {
    /// Every registered method.
    case all
    /// Every method of these namespaces, for example `["navigation", "ui"]`.
    case namespaces(Set<String>)
    /// Only these fully qualified methods, for example `["share.open"]`.
    case methods(Set<String>)

    /// Whether `namespace.method` is granted.
    public func matches(namespace: String, method: String) -> Bool {
        switch self {
        case .all:
            true
        case .namespaces(let namespaces):
            namespaces.contains(namespace)
        case .methods(let methods):
            methods.contains("\(namespace).\(method)")
        }
    }

    /// Whether events of `namespace` are granted: every namespace for ``all``, the listed ones for
    /// ``namespaces(_:)``, and namespaces with at least one listed method for ``methods(_:)``.
    public func grantsEvents(inNamespace namespace: String) -> Bool {
        switch self {
        case .all:
            true
        case .namespaces(let namespaces):
            namespaces.contains(namespace)
        case .methods(let methods):
            methods.contains { $0.hasPrefix(namespace + ".") }
        }
    }
}

/// Resource limits that protect the app from misbehaving pages.
public struct HybridWebBridgeLimits: Sendable, Equatable {
    /// Maximum size in bytes of one message in either direction.
    public var maxMessageBytes: Int
    /// Maximum nesting depth of arrays and objects in a message.
    public var maxNestingDepth: Int
    /// Maximum number of requests a session may have in flight at once.
    public var maxPendingRequests: Int
    /// Maximum number of requests a session may start per second.
    public var maxRequestsPerSecond: Int
    /// Seconds after which an unanswered request fails with a timeout.
    public var requestTimeout: TimeInterval

    public init(
        maxMessageBytes: Int = 1_048_576,
        maxNestingDepth: Int = 32,
        maxPendingRequests: Int = 32,
        maxRequestsPerSecond: Int = 60,
        requestTimeout: TimeInterval = 30
    ) {
        self.maxMessageBytes = maxMessageBytes
        self.maxNestingDepth = maxNestingDepth
        self.maxPendingRequests = maxPendingRequests
        self.maxRequestsPerSecond = maxRequestsPerSecond
        self.requestTimeout = requestTimeout
    }

    /// Default limits suitable for typical hybrid pages.
    public static let `default` = HybridWebBridgeLimits()

    func validate() throws(HybridWebConfigurationError) {
        guard maxMessageBytes > 0 else { throw .nonPositiveValue("maxMessageBytes") }
        guard maxNestingDepth > 0 else { throw .nonPositiveValue("maxNestingDepth") }
        guard maxPendingRequests > 0 else { throw .nonPositiveValue("maxPendingRequests") }
        guard maxRequestsPerSecond > 0 else { throw .nonPositiveValue("maxRequestsPerSecond") }
        guard requestTimeout > 0 else { throw .nonPositiveValue("requestTimeout") }
    }
}
