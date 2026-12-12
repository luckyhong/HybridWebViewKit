import HybridWebUI
import UIKit

/// A UIKit implementation of ``HybridWebInterfacePresenting``: a toast near the bottom, a loading
/// overlay that blocks touches, and system alerts and action sheets.
///
/// Apps with their own components implement the protocol instead.
@MainActor
public final class HybridWebSystemInterfacePresenter: HybridWebInterfacePresenting {
    /// The controller whose view hosts toasts and loading and which presents dialogs.
    public weak var viewController: UIViewController?

    private var toastView: UIView?
    private var toastDismissal: Task<Void, Never>?
    private var loadingView: UIView?
    private weak var loadingLabel: UILabel?

    public init(viewController: UIViewController?) {
        self.viewController = viewController
    }

    // MARK: - Toast

    public func showToast(_ message: String, duration: TimeInterval) {
        guard let host = viewController?.viewIfLoaded else { return }
        removeToast()
        let label = UILabel()
        label.text = message
        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .systemBackground
        let container = UIView()
        container.backgroundColor = UIColor.label.withAlphaComponent(0.85)
        container.layer.cornerRadius = 8
        container.isUserInteractionEnabled = false
        container.accessibilityLabel = message
        container.addSubview(label)
        host.addSubview(container)
        label.translatesAutoresizingMaskIntoConstraints = false
        container.translatesAutoresizingMaskIntoConstraints = false
        let guide = host.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            container.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            container.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -48),
            container.widthAnchor.constraint(lessThanOrEqualTo: guide.widthAnchor, constant: -48),
        ])
        toastView = container
        UIAccessibility.post(notification: .announcement, argument: message)
        toastDismissal = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.removeToast()
        }
    }

    private func removeToast() {
        toastDismissal?.cancel()
        toastDismissal = nil
        toastView?.removeFromSuperview()
        toastView = nil
    }

    // MARK: - Loading

    public func showLoading(_ message: String?) {
        if let loadingLabel {
            loadingLabel.text = message
            loadingLabel.isHidden = message == nil
            return
        }
        guard let host = viewController?.viewIfLoaded else { return }
        let overlay = UIView()
        overlay.backgroundColor = .clear
        overlay.accessibilityViewIsModal = true
        let box = UIStackView()
        box.axis = .vertical
        box.alignment = .center
        box.spacing = 8
        box.isLayoutMarginsRelativeArrangement = true
        box.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 20, bottom: 16, trailing: 20)
        box.backgroundColor = .secondarySystemBackground
        box.layer.cornerRadius = 10
        let indicator = UIActivityIndicatorView(style: .large)
        indicator.startAnimating()
        let label = UILabel()
        label.text = message
        label.isHidden = message == nil
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 2
        label.textAlignment = .center
        box.addArrangedSubview(indicator)
        box.addArrangedSubview(label)
        overlay.addSubview(box)
        host.addSubview(overlay)
        overlay.translatesAutoresizingMaskIntoConstraints = false
        box.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: host.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            overlay.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            box.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            box.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
            box.widthAnchor.constraint(lessThanOrEqualToConstant: 200),
        ])
        loadingView = overlay
        loadingLabel = label
    }

    public func hideLoading() {
        loadingView?.removeFromSuperview()
        loadingView = nil
    }

    /// Whether a loading overlay is on screen.
    public var isShowingLoading: Bool {
        loadingView != nil
    }

    // MARK: - Dialogs

    public func presentAlert(title: String?, message: String, buttonTitle: String?) async {
        await HybridWebAlertPresentation.present(
            from: viewController,
            title: title,
            message: message,
            defaultAnswer: ()
        ) { alert, finish in
            alert.addAction(UIAlertAction(title: buttonTitle ?? HybridWebUIStrings.ok, style: .default) { _ in
                finish(())
            })
        }
    }

    public func presentConfirm(
        title: String?,
        message: String,
        confirmTitle: String?,
        cancelTitle: String?
    ) async -> Bool {
        await HybridWebAlertPresentation.present(
            from: viewController,
            title: title,
            message: message,
            defaultAnswer: false
        ) { alert, finish in
            alert.addAction(UIAlertAction(title: cancelTitle ?? HybridWebUIStrings.cancel, style: .cancel) { _ in
                finish(false)
            })
            alert.addAction(UIAlertAction(title: confirmTitle ?? HybridWebUIStrings.ok, style: .default) { _ in
                finish(true)
            })
        }
    }

    public func presentActionSheet(
        title: String?,
        message: String?,
        options: [String],
        cancelTitle: String?
    ) async -> Int? {
        await HybridWebAlertPresentation.present(
            from: viewController,
            title: title,
            message: message,
            style: .actionSheet,
            defaultAnswer: nil
        ) { alert, finish in
            for (index, option) in options.enumerated() {
                alert.addAction(UIAlertAction(title: option, style: .default) { _ in finish(index) })
            }
            alert.addAction(UIAlertAction(title: cancelTitle ?? HybridWebUIStrings.cancel, style: .cancel) { _ in
                finish(nil)
            })
        }
    }
}
