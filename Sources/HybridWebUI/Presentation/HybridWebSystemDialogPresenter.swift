import HybridWebCore
import HybridWebRuntime
import UIKit

/// Shows JavaScript dialogs with `UIAlertController`, titled with the page's host so users can tell
/// which site is asking.
///
/// When the presenting view controller is gone or off screen, dialogs answer with their defaults at
/// once; a dialog removed without a button tap (for example because its presenter was dismissed)
/// also answers with its default.
@MainActor
public final class HybridWebSystemDialogPresenter: HybridWebDialogPresenting {
    public weak var presentingViewController: UIViewController?

    public init(presentingViewController: UIViewController?) {
        self.presentingViewController = presentingViewController
    }

    public func presentAlert(message: String, from origin: HybridWebOrigin?) async {
        await present(message: message, origin: origin, defaultAnswer: ()) { alert, finish in
            alert.addAction(UIAlertAction(title: HybridWebUIStrings.ok, style: .default) { _ in finish(()) })
        }
    }

    public func presentConfirm(message: String, from origin: HybridWebOrigin?) async -> Bool {
        await present(message: message, origin: origin, defaultAnswer: false) { alert, finish in
            alert.addAction(UIAlertAction(title: HybridWebUIStrings.cancel, style: .cancel) { _ in finish(false) })
            alert.addAction(UIAlertAction(title: HybridWebUIStrings.ok, style: .default) { _ in finish(true) })
        }
    }

    public func presentPrompt(message: String, defaultText: String?, from origin: HybridWebOrigin?) async -> String? {
        await present(message: message, origin: origin, defaultAnswer: nil) { alert, finish in
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: HybridWebUIStrings.cancel, style: .cancel) { _ in finish(nil) })
            alert.addAction(UIAlertAction(title: HybridWebUIStrings.ok, style: .default) { [weak alert] _ in
                finish(alert?.textFields?.first?.text ?? "")
            })
        }
    }

    private func present<Answer: Sendable>(
        message: String,
        origin: HybridWebOrigin?,
        defaultAnswer: Answer,
        build: (UIAlertController, @escaping @MainActor (Answer) -> Void) -> Void
    ) async -> Answer {
        await HybridWebAlertPresentation.present(
            from: presentingViewController,
            title: origin?.host,
            message: message,
            defaultAnswer: defaultAnswer,
            build: build
        )
    }
}
