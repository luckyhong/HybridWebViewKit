import HybridWebCore
import WebKit

/// The session's `WKUIDelegate`: new windows, JavaScript dialogs, `window.close()` and media capture.
///
/// Dialog completion handlers are called exactly once — with the presenter's answer, or with the
/// default answer when there is no presenter or the session closes first.
@MainActor
final class HybridWebUIDelegateCoordinator: NSObject, WKUIDelegate {
    weak var session: HybridWebSession?
    private var pendingDialogs: [UUID: () -> Void] = [:]

    /// Answers every dialog still on screen with its default answer.
    func completePendingDialogs() {
        let pending = pendingDialogs
        pendingDialogs.removeAll()
        pending.values.forEach { $0() }
    }

    // MARK: - Windows

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // `window.open` arrives here without a prior navigation policy check; run the chain for it.
        guard let session, !session.isClosed else { return nil }
        var request = session.makeNavigationRequest(for: navigationAction)
        request.targetsNewWindow = true
        let urlRequest = navigationAction.request
        Task { @MainActor [weak session] in
            guard let chain = session?.policyChain else { return }
            let verdict = await chain.evaluate(request)
            _ = session?.apply(verdict, to: request, urlRequest: urlRequest)
        }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        session?.requestClose()
    }

    // MARK: - Dialogs

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable () -> Void
    ) {
        present(default: (), completion: completionHandler) { presenter, origin in
            await presenter.presentAlert(message: message, from: origin)
        } origin: { HybridWebOrigin(frame.securityOrigin) }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        present(default: false, completion: completionHandler) { presenter, origin in
            await presenter.presentConfirm(message: message, from: origin)
        } origin: { HybridWebOrigin(frame.securityOrigin) }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        present(default: nil, completion: completionHandler) { presenter, origin in
            await presenter.presentPrompt(message: prompt, defaultText: defaultText, from: origin)
        } origin: { HybridWebOrigin(frame.securityOrigin) }
    }

    private func present<Answer: Sendable>(
        default defaultAnswer: Answer,
        completion: @escaping @MainActor @Sendable (Answer) -> Void,
        ask: @escaping @MainActor (any HybridWebDialogPresenting, HybridWebOrigin?) async -> Answer,
        origin: () -> HybridWebOrigin?
    ) {
        guard let session, !session.isClosed, let presenter = session.dialogPresenter else {
            completion(defaultAnswer)
            return
        }
        let ticket = UUID()
        pendingDialogs[ticket] = { completion(defaultAnswer) }
        let frameOrigin = origin()
        Task { @MainActor [weak self, weak presenter] in
            let answer: Answer
            if let presenter {
                answer = await ask(presenter, frameOrigin)
            } else {
                answer = defaultAnswer
            }
            // The session may have closed and answered already.
            guard self?.pendingDialogs.removeValue(forKey: ticket) != nil else { return }
            completion(answer)
        }
    }

    // MARK: - Media capture

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
    ) {
        guard let decision = session?.configuration.media.captureRequests else {
            decisionHandler(.deny)
            return
        }
        // WebKit's origins decide, never anything the page says about itself. A grant needs both the
        // requesting origin and the calling frame to match.
        switch decision.permission(for: HybridWebOrigin(frame.securityOrigin)) {
        case .grant:
            let requesterIsGranted = decision.permission(for: HybridWebOrigin(origin)) == .grant
            decisionHandler(requesterIsGranted ? .grant : .deny)
        case .prompt:
            decisionHandler(.prompt)
        case .deny:
            decisionHandler(.deny)
        }
    }
}
