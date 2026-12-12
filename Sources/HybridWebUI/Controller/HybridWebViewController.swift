import Combine
import HybridWebCore
import HybridWebRuntime
import UIKit

/// A ready-made full-screen web page container built from the module's parts: web view, progress bar,
/// failure view, navigation item coordinator, system dialogs and Quick Look downloads.
///
/// Apps with their own base view controller can compose the same parts instead; this class is meant
/// for simple hosts, samples and debugging tools.
///
/// The controller loads its session when its view loads and closes it when it is popped or dismissed.
@MainActor
public final class HybridWebViewController: UIViewController {
    public let session: HybridWebSession
    public let webContentView: HybridWebView
    public let progressBar = HybridWebProgressBar()
    public let failureView = HybridWebPageStateView()
    public let dialogPresenter: HybridWebSystemDialogPresenter
    public private(set) lazy var navigationItemCoordinator = HybridWebNavigationItemCoordinator(
        viewController: self,
        session: session
    )

    /// Whether a bottom toolbar with back, forward, reload, share and open-in-browser is shown.
    /// Set before the view loads.
    public var showsToolbar = false
    /// Whether the built-in failure view covers the page when loading fails.
    public var showsFailureView = true
    /// Whether the session is closed when the controller leaves the screen for good.
    public var closesSessionOnRemoval = true

    private var toolbar: HybridWebBrowserToolbar?
    private var downloadHandler: HybridWebFilePreviewDownloadHandler?
    private var subscriptions: Set<AnyCancellable> = []

    /// Creates a controller for an existing session.
    public init(session: HybridWebSession) {
        self.session = session
        webContentView = HybridWebView(session: session)
        dialogPresenter = HybridWebSystemDialogPresenter(presentingViewController: nil)
        super.init(nibName: nil, bundle: nil)
        dialogPresenter.presentingViewController = self
        hidesBottomBarWhenPushed = true
    }

    /// Creates a controller and its session.
    public convenience init(configuration: HybridWebSessionConfiguration) throws(HybridWebConfigurationError) {
        self.init(session: try HybridWebSession(configuration: configuration))
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        layoutParts()

        session.dialogPresenter = dialogPresenter
        if session.configuration.downloads.isEnabled, session.downloadHandler == nil {
            let handler = HybridWebFilePreviewDownloadHandler(presentingViewController: self)
            downloadHandler = handler
            session.downloadHandler = handler
        }
        progressBar.session = session
        failureView.onRetry = { [weak self] in self?.session.reload() }
        _ = navigationItemCoordinator
        session.statePublisher
            .sink { [weak self] state in
                MainActor.assumeIsolated { self?.render(state) }
            }
            .store(in: &subscriptions)
        // `window.close()` and bridge close requests leave the container like the close button.
        session.activityPublisher
            .sink { [weak self] activity in
                MainActor.assumeIsolated {
                    if activity == .closeRequested {
                        self?.navigationItemCoordinator.performClose()
                    }
                }
            }
            .store(in: &subscriptions)
        if session.state.phase == .idle {
            session.load()
        }
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        navigationItemCoordinator.restoreInteractivePopGesture()
        if closesSessionOnRemoval, isBeingRemoved {
            session.close()
            downloadHandler?.removeDownloadedFiles()
        }
    }

    /// Whether the controller is leaving its container for good, as opposed to being covered.
    private var isBeingRemoved: Bool {
        isMovingFromParent || isBeingDismissed || navigationController?.isBeingDismissed == true
    }

    private func layoutParts() {
        let toolbar = showsToolbar ? makeToolbar() : nil
        self.toolbar = toolbar
        [webContentView, progressBar, failureView, toolbar].compactMap { $0 }.forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        failureView.isHidden = true
        let safeArea = view.safeAreaLayoutGuide
        let contentBottom = toolbar?.topAnchor ?? view.bottomAnchor
        var constraints = [
            webContentView.topAnchor.constraint(equalTo: safeArea.topAnchor),
            webContentView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webContentView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webContentView.bottomAnchor.constraint(equalTo: contentBottom),
            progressBar.topAnchor.constraint(equalTo: safeArea.topAnchor),
            progressBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            failureView.topAnchor.constraint(equalTo: webContentView.topAnchor),
            failureView.leadingAnchor.constraint(equalTo: webContentView.leadingAnchor),
            failureView.trailingAnchor.constraint(equalTo: webContentView.trailingAnchor),
            failureView.bottomAnchor.constraint(equalTo: webContentView.bottomAnchor),
        ]
        if let toolbar {
            constraints += [
                toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                toolbar.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor),
            ]
        }
        NSLayoutConstraint.activate(constraints)
    }

    private func makeToolbar() -> HybridWebBrowserToolbar {
        let toolbar = HybridWebBrowserToolbar()
        toolbar.session = session
        toolbar.onShare = { [weak self] url in self?.share(url) }
        toolbar.onOpenInBrowser = { [weak self] url in
            guard let opener = self?.session.externalURLOpener else { return }
            Task { _ = await opener.open(url) }
        }
        return toolbar
    }

    private func share(_ url: URL) {
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = toolbar ?? view
        present(activity, animated: true)
    }

    private func render(_ state: HybridWebState) {
        if case .failed(let error) = state.phase, showsFailureView {
            failureView.show(error)
            failureView.isHidden = false
        } else if state.phase == .terminated, showsFailureView {
            failureView.show(HybridWebError(category: .contentProcessTerminated, domain: "WKErrorDomain", code: 2))
            failureView.isHidden = false
        } else {
            failureView.isHidden = true
        }
    }
}
