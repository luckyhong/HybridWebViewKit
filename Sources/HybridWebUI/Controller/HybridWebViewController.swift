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
///
/// It is also the default `HybridWebPopupPresenting` of its session: when its view loads it becomes the
/// session's `HybridWebSession/popupPresenter`, unless the host set one before. With
/// `HybridWebNewWindowBehavior/popup`, each window the page opens is shown in a new controller inside a
/// `UINavigationController`, presented as a page sheet from the topmost view controller above this one.
/// The sheet's close button and swiping it down close the popup, as `HybridWebSession/close()` does.
/// A popup's own controller never loads its session (WebKit loads the popup's page) and leaves closing on
/// `window.close()` to its presenter. Popups do not present further popups: windows they open load in place.
@MainActor
public final class HybridWebViewController: UIViewController {
    public let session: HybridWebSession
    public let webContentView: HybridWebView
    public let progressBar = HybridWebProgressBar()
    public let failureView = HybridWebPageStateView()
    public let dialogPresenter: HybridWebSystemDialogPresenter
    public private(set) lazy var navigationItemCoordinator: HybridWebNavigationItemCoordinator = {
        // A popup's controller shows its own close button and the page's title or host.
        let coordinator = HybridWebNavigationItemCoordinator(
            viewController: self,
            session: session,
            itemProvider: nil,
            managesBarButtonItems: !session.isPopup
        )
        coordinator.updatesTitle = !session.isPopup
        return coordinator
    }()

    /// Whether a bottom toolbar with back, forward, reload, share and open-in-browser is shown.
    /// Set before the view loads.
    public var showsToolbar = false
    /// Whether the built-in failure view covers the page when loading fails.
    public var showsFailureView = true
    /// Whether the session is closed when the controller leaves the screen for good.
    public var closesSessionOnRemoval = true
    /// Whether the controller manages its `navigationItem`: the title, the back and close buttons and the
    /// swipe-back gesture. Set to `false` when a host such as SwiftUI owns the navigation bar; the
    /// controller then neither writes the navigation item nor creates the coordinator on its own, and
    /// `HybridWebNavigationBarHosting.setBackInterception(_:)` (in HybridWebCapabilities) does nothing.
    /// A popup's controller then has no close button either, so the host provides its own close control.
    /// Set before the view loads.
    public var managesNavigationItem = true
    /// Called instead of leaving the container when the page asks to close, for example with
    /// `window.close()`. Without a handler the controller pops or dismisses itself. A popup's controller
    /// never calls it.
    public var closeRequestHandler: (@MainActor () -> Void)?
    /// Whether SwiftUI shows this controller: every time it appears, it takes back the web view and the
    /// presenters from the controller that showed the session before it.
    package var isHostedBySwiftUI = false

    private var toolbar: HybridWebBrowserToolbar?
    private var downloadHandler: HybridWebFilePreviewDownloadHandler?
    private var subscriptions: Set<AnyCancellable> = []
    /// The popups this controller presented and their containers, to dismiss the right one.
    private(set) var presentedPopups: [PresentedPopup] = []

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
            installBuiltInDownloadHandler()
        }
        if session.isPopup {
            if managesNavigationItem {
                navigationItem.leftBarButtonItems = [
                    UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(closePopupTapped)),
                ]
            }
        } else if session.popupPresenter == nil {
            session.popupPresenter = self
        }
        progressBar.session = session
        failureView.onRetry = { [weak self] in self?.session.reload() }
        if managesNavigationItem {
            _ = navigationItemCoordinator
        }
        session.statePublisher
            .sink { [weak self] state in
                MainActor.assumeIsolated { self?.render(state) }
            }
            .store(in: &subscriptions)
        // `window.close()` and bridge close requests leave the container like the close button. A popup's
        // presenter removes it instead, so its controller ignores them.
        session.activityPublisher
            .sink { [weak self] activity in
                MainActor.assumeIsolated {
                    guard let self, activity == .closeRequested, !self.session.isPopup else { return }
                    if let handler = self.closeRequestHandler {
                        handler()
                    } else {
                        self.leaveContainer()
                    }
                }
            }
            .store(in: &subscriptions)
        // WebKit loads a popup's page itself; loading the content source would request it again.
        if session.state.phase == .idle, !session.isPopup {
            session.load()
        }
    }

    override public func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard isHostedBySwiftUI else { return }
        // SwiftUI may show a new controller for the same session before this one disappears, or show this
        // one again after another took the web view: the visible controller serves the session.
        webContentView.reclaimWebView()
        // Dialogs apply to popups too. A presenter the host set is left alone.
        let currentDialogPresenter = session.dialogPresenter
        if currentDialogPresenter == nil
            || (currentDialogPresenter !== dialogPresenter
                && (currentDialogPresenter as? HybridWebSystemDialogPresenter)?.presentingViewController
                    is HybridWebViewController) {
            session.dialogPresenter = dialogPresenter
        }
        guard !session.isPopup else { return }
        let current = session.popupPresenter as? HybridWebViewController
        if session.popupPresenter == nil || (current != nil && current !== self && current?.session === session) {
            session.popupPresenter = self
        }
        if session.configuration.downloads.isEnabled, canTakeOverDownloadHandler {
            installBuiltInDownloadHandler()
        }
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if managesNavigationItem {
            navigationItemCoordinator.restoreInteractivePopGesture()
        }
        if closesSessionOnRemoval, isBeingRemoved {
            session.close()
            downloadHandler?.removeDownloadedFiles()
        }
    }

    private func installBuiltInDownloadHandler() {
        let handler: HybridWebFilePreviewDownloadHandler
        if let existing = downloadHandler {
            handler = existing
        } else {
            handler = HybridWebFilePreviewDownloadHandler(presentingViewController: self)
            handler.owningController = self
            downloadHandler = handler
        }
        session.downloadHandler = handler
    }

    /// Whether the session has no download handler, or only one another controller created itself.
    private var canTakeOverDownloadHandler: Bool {
        guard let current = session.downloadHandler else { return true }
        guard let builtIn = current as? HybridWebFilePreviewDownloadHandler, builtIn.isCreatedByController else {
            return false
        }
        return builtIn.owningController !== self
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

    /// Closes the popup, then leaves its container, as a user who closes the window expects.
    @objc private func closePopupTapped() {
        session.close()
        leaveContainer()
    }

    /// Leaves the container like the close button. Without `managesNavigationItem` the navigation item
    /// coordinator is never created, so the decision is made here the way it makes it.
    private func leaveContainer() {
        if managesNavigationItem {
            navigationItemCoordinator.performClose()
            return
        }
        let stack = navigationController?.viewControllers ?? []
        let canPop = stack.count > 1 && stack.first !== self
        let container: UIViewController = navigationController ?? self
        let isPresented = container.presentingViewController != nil
        switch HybridWebBackAction.resolveClose(canPop: canPop, isPresented: isPresented) {
        case .popViewController:
            navigationController?.popViewController(animated: true)
        case .dismiss:
            container.dismiss(animated: true)
        default:
            break
        }
    }

    private func render(_ state: HybridWebState) {
        if session.isPopup, managesNavigationItem {
            // A popup shows another site's page: its title, or the host while it has none.
            let pageTitle = state.pageTitle.flatMap { $0.isEmpty ? nil : $0 }
            navigationItem.title = pageTitle ?? state.url?.host
        }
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

// MARK: - HybridWebPopupPresenting

extension HybridWebViewController: HybridWebPopupPresenting {
    /// Presents `popup` in a new ``HybridWebViewController`` inside a `UINavigationController`, as a page
    /// sheet from the topmost view controller presented above this one.
    ///
    /// If the popup uses this controller's built-in download handler, the popup's controller gets its own,
    /// because the sheet covers this controller.
    ///
    /// When UIKit refuses the presentation, for example because this controller is not in a window, the
    /// popup is closed instead of living on unseen, and the page's `window.open` returns `null`.
    public func present(popup: HybridWebSession, openedBy opener: HybridWebSession) {
        if let downloadHandler, popup.downloadHandler === downloadHandler {
            popup.downloadHandler = nil
        }
        let controller = HybridWebViewController(session: popup)
        let container = UINavigationController(rootViewController: controller)
        container.modalPresentationStyle = .pageSheet
        presentedPopups.removeAll { $0.popup == nil || $0.container == nil }
        let record = PresentedPopup(popup: popup, container: container)
        presentedPopups.append(record)
        HybridWebAlertPresentation.topmost(from: self).present(container, animated: true) { [weak self] in
            self?.popupPresentationDidFinish(record)
        }
        // UIKit sets the presenting controller as soon as a presentation starts, and never when it refuses one.
        guard container.presentingViewController == nil else { return }
        presentedPopups.removeAll { $0 === record }
        // Closed like the sheet's close button would: no dismissal, since nothing was shown.
        popup.close()
    }

    /// Dismisses the sheet that shows `popup`, with anything presented above it. Does nothing when the
    /// sheet is no longer on screen, for example because the user swiped it down.
    ///
    /// UIKit ignores a dismissal while the sheet is still being presented, which happens when a popup
    /// closes itself right after it opens. The dismissal then waits until the presentation finishes.
    public func dismiss(popup: HybridWebSession) {
        guard let record = presentedPopups.first(where: { $0.popup === popup }) else { return }
        guard record.isPresented else {
            record.dismissesWhenPresented = true
            return
        }
        dismissContainer(of: record)
    }

    /// Called when UIKit finished presenting a popup's sheet; carries out a dismissal requested meanwhile.
    func popupPresentationDidFinish(_ record: PresentedPopup) {
        record.isPresented = true
        if record.dismissesWhenPresented {
            dismissContainer(of: record)
        }
    }

    private func dismissContainer(of record: PresentedPopup) {
        presentedPopups.removeAll { $0 === record }
        guard
            let container = record.container,
            let presenting = container.presentingViewController,
            !container.isBeingDismissed
        else { return }
        presenting.dismiss(animated: true)
    }
}

/// A popup and the container that shows it, both held weakly, and the state of its presentation.
@MainActor
final class PresentedPopup {
    weak var popup: HybridWebSession?
    weak var container: UIViewController?
    /// Whether UIKit finished presenting the container.
    var isPresented = false
    /// Whether the popup ended before the presentation finished, so the container is dismissed then.
    var dismissesWhenPresented = false

    init(popup: HybridWebSession, container: UIViewController) {
        self.popup = popup
        self.container = container
    }
}
