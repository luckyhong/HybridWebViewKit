import UIKit
import WebKit

/// Keeps web views in a visible window, the way an app shows them on screen.
///
/// WebKit treats a web view outside a visible window as a background view: apart from short activities
/// such as a page load, its web content, networking and GPU processes then run at background priority.
/// On a busy machine, such as a hosted CI runner in the minutes after the simulator boots, that delays
/// page loads and script calls by minutes. Tests that load pages should show their web views here. The
/// web view keeps its size; even an empty frame counts as visible.
@MainActor
public final class VisibleWebViewHost {
    private let window: UIWindow

    public init() {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.isHidden = false
    }

    /// Adds `webView` to the window, which retains it until ``removeAll()``.
    public func show(_ webView: WKWebView) {
        window.addSubview(webView)
    }

    /// Removes `webView` from the window, if it is there.
    public func hide(_ webView: WKWebView) {
        if webView.superview === window {
            webView.removeFromSuperview()
        }
    }

    /// Makes `viewController` the window's root view controller, for example a `UIHostingController`
    /// whose views show web views. The window retains it until ``removeAll()``.
    public func show(_ viewController: UIViewController) {
        window.rootViewController = viewController
        viewController.view.layoutIfNeeded()
    }

    /// Removes the root view controller, if any, and every web view from the window.
    public func removeAll() {
        window.rootViewController = nil
        window.subviews.forEach { $0.removeFromSuperview() }
    }
}
