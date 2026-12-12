import Foundation

/// Shows the transient UI that pages request through the `ui` namespace.
///
/// Implementations decide the look; the app usually adapts its own toast, loading and alert
/// components. Async methods must return once the user answered or the UI went away, and should
/// dismiss their UI when the calling task is cancelled (the page navigated or the session closed).
@MainActor
public protocol HybridWebInterfacePresenting: AnyObject {
    func showToast(_ message: String, duration: TimeInterval)
    /// Shows a blocking loading indicator; calling it again updates the message.
    func showLoading(_ message: String?)
    func hideLoading()
    func presentAlert(title: String?, message: String, buttonTitle: String?) async
    /// - Returns: Whether the user confirmed; `false` when dismissed otherwise.
    func presentConfirm(title: String?, message: String, confirmTitle: String?, cancelTitle: String?) async -> Bool
    /// - Returns: The index of the chosen option, or `nil` when cancelled.
    func presentActionSheet(title: String?, message: String?, options: [String], cancelTitle: String?) async -> Int?
}
