import HybridWebCapabilities
import HybridWebViewKit
import UIKit

/// The buttons every demo screen shows on the right of its navigation bar: About and Event Log.
@MainActor
enum DemoChrome {
    static func install(on viewController: UIViewController, demo: Demo, context: DemoContext) {
        viewController.navigationItem.largeTitleDisplayMode = .never
        viewController.navigationItem.rightBarButtonItems = items(for: demo, context: context, presenter: viewController)
    }

    /// The About and Event Log buttons, first one outermost.
    static func items(for demo: Demo, context: DemoContext, presenter: UIViewController) -> [UIBarButtonItem] {
        let about = UIBarButtonItem(
            image: UIImage(systemName: "info.circle"),
            primaryAction: UIAction { [weak presenter, weak context] _ in
                guard let presenter, let context else { return }
                presentAbout(demo, context: context, from: presenter)
            }
        )
        about.accessibilityLabel = "About This Demo"
        let events = UIBarButtonItem(
            image: UIImage(systemName: "list.bullet.rectangle.portrait"),
            primaryAction: UIAction { [weak presenter, weak context] _ in
                guard let presenter, let context else { return }
                presentEventLog(for: demo, context: context, from: presenter)
            }
        )
        events.accessibilityLabel = "Event Log"
        return [about, events]
    }

    static func presentAbout(_ demo: Demo, context: DemoContext, from presenter: UIViewController) {
        present(DemoInfoViewController(demo: demo, context: context), from: presenter)
    }

    static func presentEventLog(for demo: Demo?, context: DemoContext, from presenter: UIViewController) {
        present(EventLogViewController(store: context.events, demo: demo), from: presenter)
    }

    private static func present(_ root: UIViewController, from presenter: UIViewController) {
        let navigation = UINavigationController(rootViewController: root)
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        presenter.present(navigation, animated: true)
    }

    /// Shows a simple alert with an OK button.
    static func showAlert(title: String, message: String?, from presenter: UIViewController?) {
        guard let presenter = promptPresenter(from: presenter) else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        presenter.present(alert, animated: true)
    }

    /// The controller a prompt can be presented from: the top-most controller above `presenter`, or `nil`
    /// when `presenter` is off screen, a presentation is being dismissed, or an alert is already showing.
    ///
    /// `present(_:animated:)` does nothing when the presenter cannot present, so a prompt that waits for
    /// its answer in a continuation must check first. Otherwise the continuation is never resumed and the
    /// bridge call, challenge or navigation waiting for it hangs. Answer with the negative or default
    /// result when this returns `nil`.
    static func promptPresenter(from presenter: UIViewController?) -> UIViewController? {
        guard var top = presenter, top.viewIfLoaded?.window != nil, !top.isBeingDismissed else { return nil }
        while let presented = top.presentedViewController {
            guard !presented.isBeingDismissed else { return nil }
            top = presented
        }
        return top is UIAlertController ? nil : top
    }
}

/// Shows page-defined navigation bar buttons next to the demo's own buttons.
///
/// `HybridWebViewController` hosts page buttons itself, but it replaces all right bar button items.
/// This host is a replaceable service like every other host service of the standard plugins: it
/// forwards to the controller and keeps the About and Event Log buttons.
@MainActor
final class DemoNavigationBarHost: HybridWebNavigationBarHosting {
    private weak var controller: HybridWebViewController?
    private let fixedItems: [UIBarButtonItem]

    init(controller: HybridWebViewController, fixedItems: [UIBarButtonItem]) {
        self.controller = controller
        self.fixedItems = fixedItems
    }

    func setPageButtons(_ buttons: [HybridWebNavigationButton], onTap: @escaping @MainActor (String) -> Void) {
        guard let controller else { return }
        controller.setPageButtons(buttons, onTap: onTap)
        controller.navigationItem.rightBarButtonItems = fixedItems + (controller.navigationItem.rightBarButtonItems ?? [])
    }

    func setBackInterception(_ handler: (@MainActor () -> Void)?) {
        controller?.setBackInterception(handler)
    }
}

/// Shows navigation requests that a policy routes to native code, as an app would open its own screen.
@MainActor
final class DemoRouteHandler: HybridWebRouteHandling {
    private weak var presenter: UIViewController?

    init(presenter: UIViewController) {
        self.presenter = presenter
    }

    func route(_ url: URL, from session: HybridWebSession) -> Bool {
        DemoChrome.showAlert(
            title: "Routed to a native screen",
            message: "The page asked for \(url.absoluteString). An app would show its own screen here.",
            from: presenter
        )
        return true
    }
}

/// Asks before leaving the app, instead of opening external URLs right away.
///
/// Replaces the session's default `HybridWebSystemURLOpener`, which calls `UIApplication.open(_:)`.
@MainActor
final class DemoConfirmingURLOpener: HybridWebExternalURLOpening {
    private weak var presenter: UIViewController?

    init(presenter: UIViewController) {
        self.presenter = presenter
    }

    func open(_ url: URL) async -> Bool {
        // Nothing to ask from (for example, another prompt is showing): do not leave the app.
        guard let presenter = DemoChrome.promptPresenter(from: presenter) else { return false }
        let confirmed = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let alert = UIAlertController(
                title: "Open outside the app?",
                message: url.absoluteString,
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in continuation.resume(returning: false) })
            alert.addAction(UIAlertAction(title: "Open", style: .default) { _ in continuation.resume(returning: true) })
            presenter.present(alert, animated: true)
        }
        guard confirmed else { return false }
        return await UIApplication.shared.open(url)
    }
}
