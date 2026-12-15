import Combine
import HybridWebCore
import HybridWebRuntime
import UIKit
import WebKit

/// A view that shows a `HybridWebSession`, full-size or sized to its document.
///
/// The view owns the session it displays: replacing ``session`` closes the previous one unless
/// ``closesReplacedSession`` is `false`, which makes the view usable in reusable cells.
@MainActor
public final class HybridWebView: UIView {
    /// The displayed session.
    public var session: HybridWebSession? {
        didSet {
            guard session !== oldValue else { return }
            detach(oldValue)
            attach(session)
        }
    }

    /// Whether assigning a new ``session`` closes the previous one.
    public var closesReplacedSession = true

    /// Sizing behavior. Changing it re-applies scrolling and measurement.
    public var layoutMode: HybridWebLayoutMode = .fill {
        didSet {
            guard layoutMode != oldValue else { return }
            configureLayout()
        }
    }

    /// Page scrolling in ``HybridWebLayoutMode/fill`` mode. Self-sizing views never scroll.
    public var scrollBehavior: HybridWebScrollBehavior = .scrollable(bounces: true) {
        didSet { configureScrolling() }
    }

    /// Whether the page background shows through to the views behind it (for HTML without a background).
    public var isTransparent = false {
        didSet { configureTransparency() }
    }

    /// Whether pulling down reloads the page.
    public var isRefreshControlEnabled = false {
        didSet { configureRefreshControl() }
    }

    /// Called with the document height whenever it changes in ``HybridWebLayoutMode/selfSizing(_:)`` mode.
    public var onContentHeightChange: ((CGFloat) -> Void)?

    /// The last measured document height, in points. `0` before the first measurement.
    public private(set) var contentHeight: CGFloat = 0

    private var stateSubscription: AnyCancellable?
    private var contentSizeObservation: NSKeyValueObservation?
    private var refreshControl: UIRefreshControl?
    private var heightMonitorInstalled = false

    public init(session: HybridWebSession? = nil, layoutMode: HybridWebLayoutMode = .fill) {
        self.layoutMode = layoutMode
        super.init(frame: .zero)
        backgroundColor = .systemBackground
        self.session = session
        attach(session)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override public var intrinsicContentSize: CGSize {
        guard case .selfSizing = layoutMode else {
            return CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
        }
        return CGSize(width: UIView.noIntrinsicMetric, height: contentHeight)
    }

    override public func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.userInterfaceStyle != previousTraitCollection?.userInterfaceStyle {
            applyHostAppearance()
        }
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            applyHostAppearance()
        }
    }

    // MARK: - Memory

    /// Releases the page while keeping the session, for example when an embedded view scrolls off screen.
    public func unloadContentKeepingSource() {
        session?.unloadContent()
    }

    /// Reloads the page released by ``unloadContentKeepingSource()``.
    public func restoreContentIfNeeded() {
        session?.restoreContentIfNeeded()
    }

    // MARK: - Session attachment

    private func attach(_ session: HybridWebSession?) {
        guard let session else { return }
        let webView = session.webView
        webView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        heightMonitorInstalled = false
        stateSubscription = session.statePublisher.sink { [weak self] state in
            MainActor.assumeIsolated { self?.sessionStateDidChange(state) }
        }
        configureLayout()
        configureTransparency()
        configureRefreshControl()
        applyHostAppearance()
    }

    /// Takes the session's web view back when another view moved it away.
    package func reclaimWebView() {
        guard let session, session.webView.superview !== self else { return }
        attach(session)
    }

    private func detach(_ session: HybridWebSession?) {
        stateSubscription = nil
        contentSizeObservation = nil
        refreshControl?.removeFromSuperview()
        refreshControl = nil
        guard let session else { return }
        session.webView.removeFromSuperview()
        if closesReplacedSession {
            session.close()
        }
        updateContentHeight(0)
    }

    private func sessionStateDidChange(_ state: HybridWebState) {
        if refreshControl?.isRefreshing == true, !state.isLoading {
            refreshControl?.endRefreshing()
        }
        if state.phase == .finished, case .selfSizing(.documentHeightAfterLoad) = layoutMode {
            measureDocumentHeight()
        }
    }

    // MARK: - Configuration

    private func configureLayout() {
        contentSizeObservation = nil
        configureScrolling()
        guard let session, case .selfSizing(let measurement) = layoutMode else {
            invalidateIntrinsicContentSize()
            return
        }
        switch measurement {
        case .contentSize:
            let scrollView = session.webView.scrollView
            contentSizeObservation = scrollView.observe(\.contentSize, options: [.new]) { [weak self] scrollView, _ in
                MainActor.assumeIsolated { self?.updateContentHeight(scrollView.contentSize.height) }
            }
        case .documentHeightAfterLoad:
            if session.state.phase == .finished {
                measureDocumentHeight()
            }
        case .resizeObserver:
            installResizeObserver(in: session)
        }
    }

    private func configureScrolling() {
        guard let scrollView = session?.webView.scrollView else { return }
        switch (layoutMode, scrollBehavior) {
        case (.selfSizing, _):
            scrollView.isScrollEnabled = false
            scrollView.bounces = false
            // A self-sizing view sits inside the host's own scrolling content; safe-area insets would
            // shrink the web viewport and make the measured height depend on where the view is placed.
            scrollView.contentInsetAdjustmentBehavior = .never
        case (.fill, .disabled):
            scrollView.isScrollEnabled = false
            scrollView.bounces = false
            scrollView.contentInsetAdjustmentBehavior = .automatic
        case (.fill, .scrollable(let bounces)):
            scrollView.isScrollEnabled = true
            scrollView.bounces = bounces
            scrollView.contentInsetAdjustmentBehavior = .automatic
        }
    }

    private func configureTransparency() {
        // The view itself shows before a session is attached and after it is removed.
        backgroundColor = isTransparent ? .clear : .systemBackground
        guard let webView = session?.webView else { return }
        webView.isOpaque = !isTransparent
        webView.backgroundColor = isTransparent ? .clear : .systemBackground
        // Behind a page shorter than the view, for example over the home indicator in a sheet, WebKit paints
        // the scroll view with a color derived from the page's background. A color set here would override
        // it; nil hands the area back to WebKit after transparency ends.
        webView.scrollView.backgroundColor = isTransparent ? .clear : nil
    }

    private func configureRefreshControl() {
        refreshControl?.removeFromSuperview()
        refreshControl = nil
        guard isRefreshControlEnabled, case .fill = layoutMode, let scrollView = session?.webView.scrollView else {
            return
        }
        let control = UIRefreshControl()
        control.addTarget(self, action: #selector(refreshControlDidTrigger), for: .valueChanged)
        scrollView.refreshControl = control
        refreshControl = control
    }

    @objc
    private func refreshControlDidTrigger() {
        session?.reload()
    }

    private func applyHostAppearance() {
        session?.applyHostColorScheme(traitCollection.userInterfaceStyle == .dark ? .dark : .light)
    }

    // MARK: - Height measurement

    private static let heightMessageName = "hybridWebContentHeight"

    /// Height of the root element's box. Unlike `scrollHeight` it is not clamped to the viewport,
    /// so the view can shrink when content gets shorter. Pages that give `html` a percentage height
    /// measure as the viewport.
    private static let documentHeightExpression = "Math.ceil(document.documentElement.getBoundingClientRect().height)"

    /// Posts the document height on every size change. Runs in the package's internal content world.
    private static let resizeObserverScript = """
    (function () {
      if (window.__hybridWebHeightObserver) { return; }
      window.__hybridWebHeightObserver = true;
      var root = document.documentElement;
      var last = -1;
      function report() {
        var height = \(documentHeightExpression);
        if (height !== last) {
          last = height;
          window.webkit.messageHandlers.\(heightMessageName).postMessage(height);
        }
      }
      if (window.ResizeObserver) {
        new ResizeObserver(report).observe(root);
      }
      window.addEventListener('load', report);
      report();
    })();
    """

    private func installResizeObserver(in session: HybridWebSession) {
        guard !heightMonitorInstalled else { return }
        heightMonitorInstalled = true
        session.addInternalMessageHandler(name: Self.heightMessageName) { [weak self, weak session] body in
            // A session kept alive after replacement (`closesReplacedSession == false`) still reports.
            guard let self, let session, self.session === session, let height = body.numberValue else { return }
            self.updateContentHeight(CGFloat(height))
        }
        session.addInternalUserScript(Self.resizeObserverScript)
        // The user script only reaches documents loaded from now on; cover the current one too.
        if session.state.phase != .idle {
            Task { [weak session] in
                _ = try? await session?.evaluateInternalScript(Self.resizeObserverScript)
            }
        }
    }

    private func measureDocumentHeight() {
        guard let session else { return }
        Task { [weak self, weak session] in
            guard
                let value = try? await session?.evaluateInternalScript(Self.documentHeightExpression),
                let height = value.numberValue,
                let self, let session,
                // A late answer from a session that was replaced meanwhile describes another document.
                self.session === session
            else {
                return
            }
            self.updateContentHeight(CGFloat(height))
        }
    }

    private func updateContentHeight(_ height: CGFloat) {
        guard height != contentHeight else { return }
        contentHeight = height
        invalidateIntrinsicContentSize()
        if case .selfSizing = layoutMode {
            onContentHeightChange?(height)
        }
    }
}
