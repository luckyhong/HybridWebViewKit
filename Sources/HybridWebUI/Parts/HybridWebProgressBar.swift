import Combine
import HybridWebRuntime
import UIKit

/// A thin progress bar that follows a session's load progress and fades out when loading ends.
///
/// The bar uses its `tintColor` for the progress and has no track.
@MainActor
public final class HybridWebProgressBar: UIView {
    /// The session whose progress is shown.
    public weak var session: HybridWebSession? {
        didSet { bind() }
    }

    private let fill = UIView()
    private var progress: CGFloat = 0
    private var subscription: AnyCancellable?

    override public init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        fill.backgroundColor = tintColor
        addSubview(fill)
        alpha = 0
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override public var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 2)
    }

    override public func tintColorDidChange() {
        super.tintColorDidChange()
        fill.backgroundColor = tintColor
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        fill.frame = CGRect(x: 0, y: 0, width: bounds.width * progress, height: bounds.height)
    }

    /// Shows `value` (0...1). Visible only while `isLoading` is `true`.
    public func setProgress(_ value: Double, isLoading: Bool, animated: Bool = true) {
        let clamped = CGFloat(min(max(value, 0), 1))
        let wasVisible = alpha > 0
        // Never animate backwards: a new load starts from zero instantly.
        let shouldAnimate = animated && wasVisible && clamped >= progress
        progress = isLoading ? max(clamped, 0.05) : clamped
        let apply = {
            self.layoutIfNeeded()
            self.alpha = isLoading ? 1 : 0
        }
        setNeedsLayout()
        if shouldAnimate {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState], animations: apply)
        } else {
            apply()
        }
    }

    /// Current fraction shown by the bar, for tests.
    var displayedProgress: CGFloat {
        progress
    }

    private func bind() {
        subscription = session?.statePublisher.sink { [weak self] state in
            MainActor.assumeIsolated {
                self?.setProgress(state.progress, isLoading: state.isLoading)
            }
        }
    }
}
