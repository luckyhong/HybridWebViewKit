import Foundation

/// A navigation that needs a policy decision, independent of WebKit types.
public struct HybridWebNavigationRequest: Sendable, Equatable {
    /// Target URL. `nil` when WebKit provided no URL; such requests are always cancelled.
    public var url: URL?
    /// Whether the navigation replaces the top-level document.
    public var isMainFrame: Bool
    /// Whether the page asked for a new window (`target="_blank"` or `window.open`).
    public var targetsNewWindow: Bool
    /// What triggered the navigation.
    public var kind: HybridWebNavigationKind
    /// Origin of the frame that started the navigation, when known.
    public var sourceOrigin: HybridWebOrigin?
    /// Upper-cased HTTP method.
    public var httpMethod: String
    /// Whether this is the first load of the session's content source.
    public var isInitialLoad: Bool
    /// Whether WebKit flagged the navigation as a download (for example `<a download>`).
    public var isDownloadRequest: Bool

    public init(
        url: URL?,
        isMainFrame: Bool = true,
        targetsNewWindow: Bool = false,
        kind: HybridWebNavigationKind = .other,
        sourceOrigin: HybridWebOrigin? = nil,
        httpMethod: String = "GET",
        isInitialLoad: Bool = false,
        isDownloadRequest: Bool = false
    ) {
        self.url = url
        self.isMainFrame = isMainFrame
        self.targetsNewWindow = targetsNewWindow
        self.kind = kind
        self.sourceOrigin = sourceOrigin
        self.httpMethod = httpMethod.uppercased()
        self.isInitialLoad = isInitialLoad
        self.isDownloadRequest = isDownloadRequest
    }

    /// Lower-cased scheme of ``url``.
    public var scheme: String? {
        url?.scheme?.lowercased()
    }
}

/// What triggered a navigation.
public enum HybridWebNavigationKind: String, Sendable, Hashable {
    case linkActivated
    case formSubmitted
    case backForward
    case reload
    case formResubmitted
    case redirect
    case other
}
