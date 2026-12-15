import Combine
import HybridWebRuntime
import UIKit

/// Keeps a view controller's navigation item in sync with a session: title, back and close buttons,
/// and the swipe-back gesture.
///
/// The back button goes back in the page first; once the page has no history it pops or dismisses the
/// container. A close button appears while the page has history, so users can always leave in one tap.
@MainActor
public final class HybridWebNavigationItemCoordinator {
    /// The buttons the coordinator places on the left of the navigation bar.
    public enum ItemKind: Sendable {
        case back
        case close
    }

    /// Builds a bar button for `kind` that calls `action` when tapped, to match the app's own style.
    public typealias ItemProvider = @MainActor (
        _ kind: ItemKind,
        _ action: @escaping @MainActor () -> Void
    ) -> UIBarButtonItem

    /// Whether the navigation item's title follows `HybridWebState/title`.
    public var updatesTitle = true
    /// When set, back taps call this instead of acting, so the page can decide (see ``HybridWebBackAction/notifyPage``).
    public var backInterceptionHandler: (@MainActor () -> Void)? {
        didSet { refreshItems() }
    }

    private weak var viewController: UIViewController?
    private weak var session: HybridWebSession?
    private var subscription: AnyCancellable?
    private var showsCloseButton = false
    private weak var disabledPopGesture: UIGestureRecognizer?
    private let itemProvider: ItemProvider?
    /// Whether the coordinator owns the left bar button items. A popup's controller places its own close
    /// button instead.
    private let managesBarButtonItems: Bool

    private lazy var backItem: UIBarButtonItem = {
        if let itemProvider {
            return itemProvider(.back) { [weak self] in self?.performBack() }
        }
        let item = UIBarButtonItem(
            image: UIImage(systemName: "chevron.backward"),
            style: .plain,
            target: self,
            action: #selector(backTapped)
        )
        item.accessibilityLabel = HybridWebUIStrings.string("toolbar.back")
        return item
    }()

    private lazy var closeItem: UIBarButtonItem = {
        if let itemProvider {
            return itemProvider(.close) { [weak self] in self?.performClose() }
        }
        let item = UIBarButtonItem(
            image: UIImage(systemName: "xmark"),
            style: .plain,
            target: self,
            action: #selector(closeTapped)
        )
        item.accessibilityLabel = HybridWebUIStrings.close
        return item
    }()

    /// - Parameters:
    ///   - viewController: The page whose navigation item and back gesture the coordinator manages; held weakly.
    ///   - session: The session whose history decides whether back goes to the previous web page; held weakly.
    ///   - itemProvider: Builds the back and close buttons; `nil` uses SF Symbols.
    public convenience init(
        viewController: UIViewController,
        session: HybridWebSession,
        itemProvider: ItemProvider? = nil
    ) {
        self.init(
            viewController: viewController,
            session: session,
            itemProvider: itemProvider,
            managesBarButtonItems: true
        )
    }

    init(
        viewController: UIViewController,
        session: HybridWebSession,
        itemProvider: ItemProvider?,
        managesBarButtonItems: Bool
    ) {
        self.viewController = viewController
        self.session = session
        self.itemProvider = itemProvider
        self.managesBarButtonItems = managesBarButtonItems
        subscription = session.statePublisher.sink { [weak self] state in
            MainActor.assumeIsolated { self?.update(with: state) }
        }
    }

    /// The action a back tap performs right now.
    public var currentBackAction: HybridWebBackAction {
        HybridWebBackAction.resolve(
            canGoBackInPage: session?.state.canGoBack ?? false,
            isInterceptedByPage: backInterceptionHandler != nil,
            canPop: canPop,
            isPresented: isPresented
        )
    }

    /// Performs the back action, as if the back button was tapped.
    public func performBack() {
        perform(currentBackAction)
    }

    /// Leaves the container, as if the close button was tapped.
    public func performClose() {
        perform(HybridWebBackAction.resolveClose(canPop: canPop, isPresented: isPresented))
    }

    /// Re-enables the navigation controller's swipe-back gesture. Call when the container disappears.
    public func restoreInteractivePopGesture() {
        disabledPopGesture?.isEnabled = true
        disabledPopGesture = nil
    }

    // MARK: - Private

    private var canPop: Bool {
        guard let viewController, let stack = viewController.navigationController?.viewControllers else { return false }
        return stack.count > 1 && stack.first !== viewController
    }

    private var isPresented: Bool {
        guard let viewController else { return false }
        let container = viewController.navigationController ?? viewController
        return container.presentingViewController != nil
    }

    private func update(with state: HybridWebState) {
        if updatesTitle {
            viewController?.navigationItem.title = state.title
        }
        showsCloseButton = state.canGoBack && (canPop || isPresented)
        // While the page has history, a swipe goes back in the page instead of popping the container.
        session?.webView.allowsBackForwardNavigationGestures = true
        if let gesture = viewController?.navigationController?.interactivePopGestureRecognizer {
            if state.canGoBack || backInterceptionHandler != nil {
                gesture.isEnabled = false
                disabledPopGesture = gesture
            } else {
                restoreInteractivePopGesture()
            }
        }
        refreshItems()
    }

    private func refreshItems() {
        guard managesBarButtonItems, let item = viewController?.navigationItem else { return }
        let hasBackTarget = currentBackAction != .none
        var items: [UIBarButtonItem] = []
        if hasBackTarget {
            items.append(backItem)
        }
        if showsCloseButton {
            items.append(closeItem)
        }
        item.hidesBackButton = true
        item.leftItemsSupplementBackButton = false
        item.leftBarButtonItems = items
    }

    private func perform(_ action: HybridWebBackAction) {
        switch action {
        case .notifyPage:
            backInterceptionHandler?()
        case .goBackInPage:
            session?.goBack()
        case .popViewController:
            viewController?.navigationController?.popViewController(animated: true)
        case .dismiss:
            let container = viewController?.navigationController ?? viewController
            container?.dismiss(animated: true)
        case .none:
            break
        }
    }

    @objc private func backTapped() { performBack() }
    @objc private func closeTapped() { performClose() }
}
