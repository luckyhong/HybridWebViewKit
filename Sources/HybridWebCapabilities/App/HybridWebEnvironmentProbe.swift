import HybridWebCore
import UIKit

/// An invisible view inside the web view that reports what the page cannot observe reliably itself:
/// whether the web view is in a window, the color scheme it is shown in and the safe area.
///
/// It is hidden, ignores touches and resizes with the web view, so it never affects layout or input.
@MainActor
final class HybridWebEnvironmentProbe: UIView {
    enum Change: Equatable {
        case attachedToWindow(Bool)
        case colorScheme(HybridWebColorScheme)
        case safeArea(UIEdgeInsets)
    }

    var onChange: ((Change) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        isUserInteractionEnabled = false
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// The color scheme the web view is shown in: forced by the session's appearance policy, otherwise the host's.
    var colorScheme: HybridWebColorScheme {
        traitCollection.userInterfaceStyle == .dark ? .dark : .light
    }

    /// The safe area of the web view the probe lives in.
    var hostSafeArea: UIEdgeInsets {
        superview?.safeAreaInsets ?? safeAreaInsets
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onChange?(.attachedToWindow(window != nil))
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.userInterfaceStyle != previousTraitCollection?.userInterfaceStyle {
            onChange?(.colorScheme(colorScheme))
        }
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        onChange?(.safeArea(hostSafeArea))
    }
}
