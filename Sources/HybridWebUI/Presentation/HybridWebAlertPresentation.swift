import UIKit

/// Presents an alert or action sheet and waits for exactly one answer.
///
/// The answer is the default when the presenter is not on screen, when the alert leaves the screen
/// without a button tap (for example because its presenter was dismissed), and when the waiting task
/// is cancelled, which also dismisses the alert.
@MainActor
package enum HybridWebAlertPresentation {
    package static func present<Answer: Sendable>(
        from presenter: UIViewController?,
        title: String?,
        message: String?,
        style: UIAlertController.Style = .alert,
        defaultAnswer: Answer,
        build: (UIAlertController, @escaping @MainActor (Answer) -> Void) -> Void
    ) async -> Answer {
        guard let presenter, let presenterView = presenter.viewIfLoaded, presenterView.window != nil,
              !Task.isCancelled else {
            return defaultAnswer
        }
        let alert = HybridWebAlertController(title: title, message: message, preferredStyle: style)
        let handle = DismissHandle(alert: alert)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                var answered = false
                let finish: @MainActor (Answer) -> Void = { answer in
                    guard !answered else { return }
                    answered = true
                    continuation.resume(returning: answer)
                }
                alert.onDisappear = {
                    // When a button is tapped, UIKit first finishes dismissing the alert, which calls
                    // `viewDidDisappear`, and only then, in the same turn of the main queue, calls the
                    // button's handler. Falling back to the default on the next turn lets that answer win.
                    DispatchQueue.main.async { finish(defaultAnswer) }
                }
                build(alert, finish)
                if let popover = alert.popoverPresentationController {
                    // Action sheets on iPad need an anchor; center it without an arrow.
                    popover.sourceView = presenterView
                    let bounds = presenterView.bounds
                    popover.sourceRect = CGRect(x: bounds.midX, y: bounds.midY, width: 0, height: 0)
                    popover.permittedArrowDirections = []
                }
                topmost(from: presenter).present(alert, animated: true)
            }
        } onCancel: {
            Task { @MainActor in handle.dismiss() }
        }
    }

    /// The view controller currently on top of `viewController`'s presentation stack.
    package static func topmost(from viewController: UIViewController) -> UIViewController {
        var top = viewController
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}

/// Dismisses an alert from a cancellation handler; main-actor isolated, hence sendable.
@MainActor
private final class DismissHandle {
    private weak var alert: UIAlertController?

    init(alert: UIAlertController) {
        self.alert = alert
    }

    func dismiss() {
        guard let alert, alert.presentingViewController != nil else { return }
        alert.dismiss(animated: true)
    }
}

/// An alert that reports when it leaves the screen, so an unanswered dialog can still complete.
final class HybridWebAlertController: UIAlertController {
    var onDisappear: (() -> Void)?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onDisappear?()
        onDisappear = nil
    }
}
