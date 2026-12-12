import Combine
import HybridWebRuntime
import UIKit

/// A toolbar with back, forward, reload/stop and optional share and open-in-browser buttons,
/// kept in sync with a session.
@MainActor
public final class HybridWebBrowserToolbar: UIToolbar {
    /// The session the buttons control.
    public weak var session: HybridWebSession? {
        didSet { bind() }
    }

    /// Called with the current URL when the share button is tapped. The button is hidden when `nil`.
    public var onShare: ((URL) -> Void)? {
        didSet { rebuildItems() }
    }

    /// Called with the current URL when the open-in-browser button is tapped. Hidden when `nil`.
    public var onOpenInBrowser: ((URL) -> Void)? {
        didSet { rebuildItems() }
    }

    private lazy var backItem = makeItem("chevron.backward", "toolbar.back", #selector(backTapped))
    private lazy var forwardItem = makeItem("chevron.forward", "toolbar.forward", #selector(forwardTapped))
    private lazy var reloadItem = makeItem("arrow.clockwise", "toolbar.reload", #selector(reloadTapped))
    private lazy var stopItem = makeItem("xmark", "toolbar.stop", #selector(stopTapped))
    private lazy var shareItem = makeItem("square.and.arrow.up", "toolbar.share", #selector(shareTapped))
    private lazy var browserItem = makeItem("safari", "toolbar.openInBrowser", #selector(browserTapped))
    private var subscription: AnyCancellable?
    private var isLoading = false

    override public init(frame: CGRect) {
        super.init(frame: frame)
        rebuildItems()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func bind() {
        subscription = session?.statePublisher.sink { [weak self] state in
            MainActor.assumeIsolated { self?.update(with: state) }
        }
    }

    private func update(with state: HybridWebState) {
        backItem.isEnabled = state.canGoBack
        forwardItem.isEnabled = state.canGoForward
        shareItem.isEnabled = state.url != nil
        browserItem.isEnabled = state.url.map { ["http", "https"].contains($0.scheme?.lowercased() ?? "") } ?? false
        if isLoading != state.isLoading {
            isLoading = state.isLoading
            rebuildItems()
        }
    }

    private func rebuildItems() {
        let space = { UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil) }
        var items = [backItem, space(), forwardItem, space(), isLoading ? stopItem : reloadItem]
        if onShare != nil {
            items += [space(), shareItem]
        }
        if onOpenInBrowser != nil {
            items += [space(), browserItem]
        }
        setItems(items, animated: false)
    }

    private func makeItem(_ symbol: String, _ titleKey: String, _ action: Selector) -> UIBarButtonItem {
        let item = UIBarButtonItem(image: UIImage(systemName: symbol), style: .plain, target: self, action: action)
        item.accessibilityLabel = HybridWebUIStrings.string(titleKey)
        return item
    }

    @objc private func backTapped() { session?.goBack() }
    @objc private func forwardTapped() { session?.goForward() }
    @objc private func reloadTapped() { session?.reload() }
    @objc private func stopTapped() { session?.stopLoading() }

    @objc
    private func shareTapped() {
        if let url = session?.state.url {
            onShare?(url)
        }
    }

    @objc
    private func browserTapped() {
        if let url = session?.state.url {
            onOpenInBrowser?(url)
        }
    }
}
