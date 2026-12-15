import HybridWebRuntime
import HybridWebUI
import SwiftUI

/// Shows a session that the host created and owns, in a `HybridWebViewController`.
///
/// The container never creates or closes the session. Its controller loads the session the first time
/// it appears while the session is still idle, as in UIKit; call `load()` yourself to start earlier.
/// Removing the container, or passing it another session, leaves the previous session open: close it
/// when you no longer need it. Do not call `unloadContent()` on a session that a container shows.
///
/// The controller provides the progress bar, the failure view, JavaScript dialogs, download previews
/// and popups. Configure it in `prepare`, which runs once for each controller the container creates,
/// for example to show the bottom toolbar or to install the built-in plugins' system UI. Do not change
/// `closesSessionOnRemoval` or `managesNavigationItem` there.
///
/// Showing one session in two containers at once is not supported: the container that appears last
/// shows the page, and the other one stays blank.
public struct HybridWebContainer: View {
    private let session: HybridWebSession
    private let navigationBar: HybridWebContainerNavigationBar
    private let prepare: (@MainActor (HybridWebViewController) -> Void)?
    private var closeAction: (@MainActor () -> Void)?
    private var backInterceptionHandler: (@MainActor () -> Void)?

    /// - Parameters:
    ///   - session: The session to show. The host keeps it alive and closes it.
    ///   - navigationBar: Whether the container shows the page title and its back and close buttons.
    ///   - prepare: Called once for each controller the container creates, before its view loads.
    public init(
        session: HybridWebSession,
        navigationBar: HybridWebContainerNavigationBar = .automatic,
        prepare: (@MainActor (HybridWebViewController) -> Void)? = nil
    ) {
        self.session = session
        self.navigationBar = navigationBar
        self.prepare = prepare
    }

    public var body: some View {
        // A new session gets a new controller and a new state object; the previous session stays open.
        HybridWebContainerContent(
            session: session,
            navigationBar: navigationBar,
            prepare: prepare,
            closeAction: closeAction,
            backInterceptionHandler: backInterceptionHandler
        )
        .id(ObjectIdentifier(session))
    }

    /// Calls `action` when the page asks to close, for example with `window.close()`.
    ///
    /// Without an action the container calls the environment's `dismiss`: it pops a pushed container,
    /// dismisses a presented one, and does nothing at the root.
    public func onCloseRequest(_ action: @escaping @MainActor () -> Void) -> Self {
        var copy = self
        copy.closeAction = action
        return copy
    }

    /// Hands the back button to the page: while `handler` is set, tapping back calls it instead of going
    /// back. Pass `nil` to stop intercepting. Meant for an adapter that serves
    /// `navigation.setBackInterception` with the `.automatic` navigation bar.
    public func backInterception(_ handler: (@MainActor () -> Void)?) -> Self {
        var copy = self
        copy.backInterceptionHandler = handler
        return copy
    }
}

/// The container for one session: it follows that session's state for the navigation bar.
private struct HybridWebContainerContent: View {
    let session: HybridWebSession
    let navigationBar: HybridWebContainerNavigationBar
    let prepare: (@MainActor (HybridWebViewController) -> Void)?
    let closeAction: (@MainActor () -> Void)?
    let backInterceptionHandler: (@MainActor () -> Void)?

    @StateObject private var sessionObject: HybridWebSessionObject
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented

    init(
        session: HybridWebSession,
        navigationBar: HybridWebContainerNavigationBar,
        prepare: (@MainActor (HybridWebViewController) -> Void)?,
        closeAction: (@MainActor () -> Void)?,
        backInterceptionHandler: (@MainActor () -> Void)?
    ) {
        self.session = session
        self.navigationBar = navigationBar
        self.prepare = prepare
        self.closeAction = closeAction
        self.backInterceptionHandler = backInterceptionHandler
        // The host owns the session: this object only follows its state.
        _sessionObject = StateObject(
            wrappedValue: HybridWebSessionObject(session: session, closesSessionOnRelease: false)
        )
    }

    var body: some View {
        switch navigationBar {
        case .automatic:
            representable
                .navigationTitle(sessionObject.state.title ?? "")
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden(backButtons.hidesSystemBackButton)
                .toolbar {
                    ToolbarItemGroup(placement: .navigationBarLeading) {
                        if backButtons.showsBack {
                            Button(action: goBack) {
                                Image(systemName: "chevron.backward")
                            }
                            .accessibilityLabel(Text(HybridWebUIStrings.string("toolbar.back")))
                        }
                        if backButtons.showsClose {
                            Button(action: close) {
                                Image(systemName: "xmark")
                            }
                            .accessibilityLabel(Text(HybridWebUIStrings.close))
                        }
                    }
                }
        case .none:
            representable
        }
    }

    private var representable: HybridWebControllerRepresentable {
        HybridWebControllerRepresentable(
            session: session,
            navigationBar: navigationBar,
            prepare: prepare,
            closeRequestHandler: close
        )
    }

    private var backButtons: HybridWebContainerBackButtons {
        .resolve(
            canGoBackInPage: sessionObject.state.canGoBack,
            isInterceptedByPage: backInterceptionHandler != nil,
            isPresented: isPresented
        )
    }

    private func goBack() {
        if let backInterceptionHandler {
            backInterceptionHandler()
        } else {
            session.goBack()
        }
    }

    private func close() {
        if let closeAction {
            closeAction()
        } else {
            dismiss()
        }
    }
}
