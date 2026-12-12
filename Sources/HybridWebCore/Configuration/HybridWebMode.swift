import Foundation

/// The trust level of a web session. Chosen once when the session is created; never upgraded implicitly.
public enum HybridWebMode: Sendable {
    /// Ordinary web browsing. The bridge does not exist in this mode.
    case browser
    /// Trusted pages that may call native code through the bridge, restricted by `configuration`.
    case hybrid(HybridWebBridgeConfiguration)
    /// Local HTML such as agreements or rich text. No bridge; page scripts are off by default.
    case localDocument(HybridWebLocalDocumentOptions)

    /// The mode without its associated configuration.
    public var kind: HybridWebModeKind {
        switch self {
        case .browser: .browser
        case .hybrid: .hybrid
        case .localDocument: .localDocument
        }
    }
}

/// ``HybridWebMode`` without associated values, for logging and comparisons.
public enum HybridWebModeKind: String, Sendable, Hashable {
    case browser
    case hybrid
    case localDocument
}

/// Options for ``HybridWebMode/localDocument(_:)``.
public struct HybridWebLocalDocumentOptions: Sendable, Equatable {
    /// Whether scripts inside the initial local document may run.
    ///
    /// Internal scripts installed by the package (for example height measurement) run regardless,
    /// because they live in a separate content world. Pages reached by following a link always run scripts.
    public var allowsContentJavaScript: Bool
    /// What happens when the user taps a web link inside the document.
    public var linkActivation: HybridWebLinkActivation

    public init(allowsContentJavaScript: Bool = false, linkActivation: HybridWebLinkActivation = .navigateInPlace) {
        self.allowsContentJavaScript = allowsContentJavaScript
        self.linkActivation = linkActivation
    }
}

/// Handling of user-activated `http(s)` links inside a local document.
public enum HybridWebLinkActivation: Sendable, Equatable {
    /// Load the link in the same web view, as a browser would.
    case navigateInPlace
    /// Hand the link to the system (for example Safari).
    case openExternally
    /// Ignore the tap.
    case cancel
}
