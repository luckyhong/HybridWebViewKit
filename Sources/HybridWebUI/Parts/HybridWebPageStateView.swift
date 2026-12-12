import HybridWebCore
import UIKit

/// A full-size overlay showing a load failure with a retry button.
///
/// Hosts with their own empty-state design can hide it (see ``HybridWebViewController/showsFailureView``)
/// and render `HybridWebState/phase` themselves.
@MainActor
public final class HybridWebPageStateView: UIView {
    /// Called when the user taps the retry button.
    public var onRetry: (() -> Void)?

    private let titleLabel = UILabel()
    private let hintLabel = UILabel()
    private let retryButton = UIButton(type: .system)

    override public init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .systemBackground
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        hintLabel.font = .preferredFont(forTextStyle: .subheadline)
        hintLabel.adjustsFontForContentSizeCategory = true
        hintLabel.textColor = .secondaryLabel
        hintLabel.textAlignment = .center
        hintLabel.numberOfLines = 0
        retryButton.titleLabel?.font = .preferredFont(forTextStyle: .body)
        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [titleLabel, hintLabel, retryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let margins = readableContentGuide
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: safeAreaLayoutGuide.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Shows `error`, with a retry button when retrying can help.
    public func show(_ error: HybridWebError) {
        titleLabel.text = HybridWebUIStrings.message(for: error)
        hintLabel.text = error.category == .offline || error.category == .timedOut
            ? HybridWebUIStrings.string("error.hint")
            : nil
        hintLabel.isHidden = hintLabel.text == nil
        retryButton.setTitle(HybridWebUIStrings.retry, for: .normal)
        retryButton.isHidden = !error.isRetryable && error.category != .other
    }

    var displayedTitle: String? {
        titleLabel.text
    }

    var isRetryVisible: Bool {
        !retryButton.isHidden
    }

    @objc
    private func retryTapped() {
        onRetry?()
    }
}
