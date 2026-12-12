import Foundation
import HybridWebCore

/// A snapshot of what a session shows. Published on every change.
public struct HybridWebState: Sendable, Equatable {
    /// Where the session is in its lifecycle.
    public var phase: HybridWebPhase
    /// The URL of the current main-frame document, unredacted. Do not log it; use `HybridWebRedactedURL`.
    public var url: URL?
    /// The title to display, resolved from the session's `HybridWebTitlePolicy`.
    public var title: String?
    /// The document's own title, as WebKit reports it.
    public var pageTitle: String?
    /// Load progress between 0 and 1.
    public var progress: Double
    public var canGoBack: Bool
    public var canGoForward: Bool
    /// The HTTP status of the current main-frame document, when it was loaded over HTTP.
    public var httpStatusCode: Int?
    /// Whether the current main frame is trusted for the bridge. Always `false` outside hybrid mode.
    public var isTrusted: Bool

    public init(
        phase: HybridWebPhase = .idle,
        url: URL? = nil,
        title: String? = nil,
        pageTitle: String? = nil,
        progress: Double = 0,
        canGoBack: Bool = false,
        canGoForward: Bool = false,
        httpStatusCode: Int? = nil,
        isTrusted: Bool = false
    ) {
        self.phase = phase
        self.url = url
        self.title = title
        self.pageTitle = pageTitle
        self.progress = progress
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
        self.httpStatusCode = httpStatusCode
        self.isTrusted = isTrusted
    }

    /// Whether a main-frame load is in progress.
    public var isLoading: Bool {
        phase == .loading || phase == .interactive
    }
}

/// Lifecycle of a session's main frame.
public enum HybridWebPhase: Sendable, Equatable {
    /// Nothing has been loaded yet.
    case idle
    /// A main-frame navigation started; nothing of the new document is visible yet.
    case loading
    /// The new document is committed and rendering; sub-resources may still load.
    case interactive
    /// The main-frame document finished loading.
    case finished
    /// The main-frame load failed. Cancellations never lead here.
    case failed(HybridWebError)
    /// The web content process terminated and the session did not reload by itself.
    case terminated
    /// ``HybridWebSession/close()`` was called. Terminal.
    case closed
}
