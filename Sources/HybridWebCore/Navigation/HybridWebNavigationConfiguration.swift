import Foundation

/// Navigation settings of a session.
public struct HybridWebNavigationConfiguration: Sendable {
    /// Host rules evaluated in order after the built-in safety rules.
    public var hostPolicies: [any HybridWebNavigationPolicy]
    /// Optional asynchronous host rule evaluated after ``hostPolicies``.
    public var asyncHostPolicy: (any HybridWebAsyncNavigationPolicy)?
    /// Seconds to wait for ``asyncHostPolicy`` before cancelling the navigation.
    public var asyncDecisionTimeout: TimeInterval
    /// Custom schemes (for example `tel`, `mailto`) that may be handed to the system.
    /// Only main-frame navigations can open other apps. Stored lower-cased.
    public var allowedExternalSchemes: Set<String> {
        didSet { allowedExternalSchemes = Set(allowedExternalSchemes.map { $0.lowercased() }) }
    }
    /// Whether plain `http` is allowed.
    public var insecureHTTP: HybridWebInsecureHTTPPolicy
    /// What to do with requests for a new window once the policy chain allowed them.
    public var newWindowBehavior: HybridWebNewWindowBehavior
    /// What a hybrid session does when its main frame navigates to an untrusted origin.
    public var untrustedNavigationInHybridMode: HybridWebUntrustedNavigationBehavior
    /// How main-frame responses with an HTTP error status (400 and above) are treated.
    public var httpErrors: HybridWebHTTPErrorPolicy
    /// Public key pins. Hosts that match a pin are trusted only with a pinned key; the host handler
    /// cannot override a mismatch. Requires an isolated data store (see ``HybridWebDataStorePolicy``).
    public var publicKeyPins: [HybridWebPublicKeyPin]

    public init(
        hostPolicies: [any HybridWebNavigationPolicy] = [],
        asyncHostPolicy: (any HybridWebAsyncNavigationPolicy)? = nil,
        asyncDecisionTimeout: TimeInterval = 3,
        allowedExternalSchemes: Set<String> = [],
        insecureHTTP: HybridWebInsecureHTTPPolicy = .blocked,
        newWindowBehavior: HybridWebNewWindowBehavior = .loadInCurrentView,
        untrustedNavigationInHybridMode: HybridWebUntrustedNavigationBehavior = .allowWithoutBridge,
        httpErrors: HybridWebHTTPErrorPolicy = .showsServerPage,
        publicKeyPins: [HybridWebPublicKeyPin] = []
    ) {
        self.hostPolicies = hostPolicies
        self.asyncHostPolicy = asyncHostPolicy
        self.asyncDecisionTimeout = asyncDecisionTimeout
        self.allowedExternalSchemes = Set(allowedExternalSchemes.map { $0.lowercased() })
        self.insecureHTTP = insecureHTTP
        self.newWindowBehavior = newWindowBehavior
        self.untrustedNavigationInHybridMode = untrustedNavigationInHybridMode
        self.httpErrors = httpErrors
        self.publicKeyPins = publicKeyPins
    }
}

/// Handling of main-frame responses with an HTTP error status (400 and above).
public enum HybridWebHTTPErrorPolicy: Sendable, Equatable {
    /// Show the page the server sent, as a browser does. The status is still available in
    /// `HybridWebState.httpStatusCode`.
    case showsServerPage
    /// Discard the response and fail with ``HybridWebErrorCategory/httpStatus(_:)``, so the container
    /// shows its failure view. The previous page, if any, stays in the web view.
    case failsOnErrorStatus

    /// Whether a main-frame response with `statusCode` fails the navigation.
    public func fails(statusCode: Int?) -> Bool {
        guard case .failsOnErrorStatus = self, let statusCode else { return false }
        return statusCode >= 400
    }
}

/// Whether plain `http` navigations are allowed.
public enum HybridWebInsecureHTTPPolicy: Sendable, Equatable {
    /// Every `http` navigation is cancelled.
    case blocked
    /// Only these hosts (exact, case-insensitive) may use `http`.
    case allowedHosts(Set<String>)
    /// Every host may use `http`. Intended for hosts migrating existing behavior; prefer `.allowedHosts`.
    case allowedForAllHosts

    /// Whether `host` may be loaded over `http`.
    public func allows(host: String?) -> Bool {
        switch self {
        case .blocked:
            return false
        case .allowedForAllHosts:
            return true
        case .allowedHosts(let hosts):
            guard let host = host?.lowercased() else { return false }
            return hosts.contains { $0.lowercased() == host }
        }
    }
}

/// Handling of allowed `target="_blank"` and `window.open` requests.
public enum HybridWebNewWindowBehavior: Sendable, Equatable {
    /// Load the request in the current web view (no extra windows).
    case loadInCurrentView
    /// Ask the system to open the URL.
    case openExternally
    /// Ignore the request.
    case ignore
    /// Open the request in a child session that the host presents, for example a sign-in window.
    /// Without a presenter the request loads in the current view, as with `.loadInCurrentView`.
    case popup
}

/// Handling of a hybrid session's main frame leaving its trusted origins.
public enum HybridWebUntrustedNavigationBehavior: Sendable, Equatable {
    /// Allow the navigation; the bridge stays unavailable until a trusted origin loads again.
    case allowWithoutBridge
    /// Cancel the navigation.
    case cancel
    /// Hand the URL to the system.
    case openExternally
}
