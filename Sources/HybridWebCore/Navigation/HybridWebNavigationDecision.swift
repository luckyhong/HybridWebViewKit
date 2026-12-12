import Foundation

/// The outcome of a navigation policy.
public enum HybridWebNavigationDecision: Sendable, Equatable {
    /// Continue in the current web view.
    case allow
    /// Stop the navigation and do nothing else.
    case cancel
    /// Stop the navigation and ask the system to open the URL (another app or the browser).
    case openExternally(URL)
    /// Stop the navigation and hand the URL to the host's router.
    case route(URL)
    /// Turn the navigation into a download, when downloads are enabled.
    case download
    /// Stop the navigation and load this corrected request instead.
    case replace(URLRequest)

    /// The decision without associated values, for logging.
    public var kind: HybridWebNavigationDecisionKind {
        switch self {
        case .allow: .allow
        case .cancel: .cancel
        case .openExternally: .openExternally
        case .route: .route
        case .download: .download
        case .replace: .replace
        }
    }
}

/// ``HybridWebNavigationDecision`` without associated values.
public enum HybridWebNavigationDecisionKind: String, Sendable, Hashable {
    case allow
    case cancel
    case openExternally
    case route
    case download
    case replace
}

/// The step of the policy chain that produced a decision. Used for diagnostics and tests.
public enum HybridWebNavigationRule: Sendable, Hashable {
    /// The request had no usable URL.
    case invalidURL
    /// The scheme is never navigable (`javascript:`, unexpected `about:`, `data:`, `blob:` or `file:`).
    case blockedScheme
    /// Plain HTTP to a host that is not allowed.
    case insecureHTTP
    /// A local document link handled by ``HybridWebLocalDocumentOptions/linkActivation``.
    case localDocumentLink
    /// A hybrid session navigated to an origin outside its bridge rules.
    case untrustedOrigin
    /// WebKit flagged the navigation as a download.
    case download
    /// The host policy at the given index in ``HybridWebNavigationConfiguration/hostPolicies``.
    case hostPolicy(index: Int)
    /// The asynchronous host policy.
    case asyncHostPolicy
    /// The asynchronous host policy did not answer in time.
    case asyncHostPolicyTimeout
    /// A custom scheme listed in ``HybridWebNavigationConfiguration/allowedExternalSchemes``.
    case externalScheme
    /// A custom scheme that is not allowed.
    case unknownScheme
    /// No rule objected.
    case defaultAllow
}

/// A decision together with the rule that produced it.
public struct HybridWebNavigationVerdict: Sendable, Equatable {
    public var decision: HybridWebNavigationDecision
    public var rule: HybridWebNavigationRule

    public init(_ decision: HybridWebNavigationDecision, rule: HybridWebNavigationRule) {
        self.decision = decision
        self.rule = rule
    }
}
