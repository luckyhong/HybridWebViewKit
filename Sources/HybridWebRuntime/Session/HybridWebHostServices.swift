import Foundation
import HybridWebCore
import UIKit

/// Presents JavaScript dialogs (`alert`, `confirm`, `prompt`) on behalf of a session.
///
/// Without a presenter, or once the session is closed, dialogs complete immediately: `alert` returns,
/// `confirm` answers `false` and `prompt` answers `nil`. Pages can therefore never hang on a dialog.
@MainActor
public protocol HybridWebDialogPresenting: AnyObject {
    func presentAlert(message: String, from origin: HybridWebOrigin?) async
    func presentConfirm(message: String, from origin: HybridWebOrigin?) async -> Bool
    func presentPrompt(message: String, defaultText: String?, from origin: HybridWebOrigin?) async -> String?
}

/// Opens URLs outside the session, for `HybridWebNavigationDecision/openExternally(_:)`.
@MainActor
public protocol HybridWebExternalURLOpening: AnyObject {
    /// Opens `url` and reports whether the system accepted it.
    func open(_ url: URL) async -> Bool
}

/// Routes URLs inside the host app, for `HybridWebNavigationDecision/route(_:)`.
@MainActor
public protocol HybridWebRouteHandling: AnyObject {
    /// Handles `url`. Returning `false` lets the session report the navigation as cancelled.
    func route(_ url: URL, from session: HybridWebSession) -> Bool
}

/// Receives files downloaded by a session. Downloads are cancelled when no handler is set.
@MainActor
public protocol HybridWebDownloadHandling: AnyObject {
    /// Where to store a download, or `nil` to cancel it. The file must not exist yet.
    func destination(
        forSuggestedFilename filename: String,
        response: URLResponse,
        session: HybridWebSession
    ) async -> URL?
    /// The download finished at `fileURL`, which the handler now owns.
    func downloadDidFinish(at fileURL: URL, session: HybridWebSession)
    /// The download failed or was cancelled.
    func downloadDidFail(_ error: HybridWebError, session: HybridWebSession)
}

/// Shows windows that pages open while `HybridWebNavigationConfiguration/newWindowBehavior` is
/// `HybridWebNewWindowBehavior/popup`, for example a sign-in window that reports back to its opener
/// through `window.opener.postMessage`.
///
/// Each popup is a child ``HybridWebSession`` in browser mode: it has no bridge, shares the opener's data
/// store and cookies, and runs the opener's navigation rules. Set the presenter on the opener through
/// ``HybridWebSession/popupPresenter``. Without one, the requested page loads in the opener's web view.
///
/// The session ends a popup exactly one way: it calls ``dismiss(popup:)`` once and then closes the popup.
/// It does so when the page calls `window.close()`, when the opener closes, and when the popup's first
/// navigation is refused. When the user closes a popup through the host's own interface, call
/// ``HybridWebSession/close()`` on the popup instead; the session then does not call ``dismiss(popup:)``.
@MainActor
public protocol HybridWebPopupPresenting: AnyObject {
    /// Shows `popup`, which `opener`'s page just opened. Embed ``HybridWebSession/webView`` and keep the
    /// popup for as long as it is shown; the opener also retains it until it closes.
    ///
    /// Do not call ``HybridWebSession/load()`` on the popup: WebKit already loads the requested page into
    /// it.
    ///
    /// A presenter that cannot show the popup can call ``HybridWebSession/close()`` on it before returning.
    /// The page's `window.open` then returns `null`, and no `HybridWebPopupEvent/opened` event is recorded.
    func present(popup: HybridWebSession, openedBy opener: HybridWebSession)
    /// Removes `popup` from the screen. The session closes the popup right after this call returns, so
    /// calling ``HybridWebSession/close()`` here is allowed but not needed.
    ///
    /// Called at most once per popup, also when its opener was released or closed earlier.
    func dismiss(popup: HybridWebSession)
}

/// Opens URLs with `UIApplication`.
@MainActor
public final class HybridWebSystemURLOpener: HybridWebExternalURLOpening {
    public init() {}

    public func open(_ url: URL) async -> Bool {
        await UIApplication.shared.open(url)
    }
}

/// One-off things that happened in a session and that the host may want to act on.
public enum HybridWebSessionActivity: Sendable, Equatable {
    /// The page called `window.close()`.
    case closeRequested
    /// A URL was handed to the system or the router as the result of a navigation decision.
    case handedOff(url: URL, decision: HybridWebNavigationDecisionKind, succeeded: Bool)
}
