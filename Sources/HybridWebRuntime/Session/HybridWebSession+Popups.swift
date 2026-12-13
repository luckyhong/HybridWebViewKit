import Foundation
import HybridWebCore
import WebKit

/// What a popup session is created from: its opener and the configuration WebKit passed for the window.
struct HybridWebPopupOrigin {
    let opener: HybridWebSession
    let webKitConfiguration: WKWebViewConfiguration
}

// Popup windows: child sessions for `window.open` and `target="_blank"` while the new-window behavior is
// `.popup`. The session ends a popup it started in one place, `endPopup`, which dismisses it through the
// presenter exactly once and then closes it; a popup the host closes itself is never dismissed.
extension HybridWebSession {
    /// Creates the child session for a window that `opener`'s page asked to open with `request`.
    ///
    /// The child uses `opener.configuration.popupConfiguration(for:)` and a web view built from
    /// `webKitConfiguration`, the configuration WebKit passed to `createWebViewWith`. WebKit requires that
    /// configuration; it ties the window to its opener (`window.opener`) and to the opener's data store.
    /// The child starts in ``HybridWebPhase/loading`` because WebKit loads the request into it, and takes
    /// the opener's dialog presenter, download, route and authentication handlers and external URL opener.
    ///
    /// - Throws: Problems found by `HybridWebSessionConfiguration/validated()`.
    package convenience init(
        popupFrom opener: HybridWebSession,
        webKitConfiguration: WKWebViewConfiguration,
        request: URLRequest
    ) throws(HybridWebConfigurationError) {
        try self.init(
            configuration: opener.configuration.popupConfiguration(for: request),
            plugins: [],
            popup: HybridWebPopupOrigin(opener: opener, webKitConfiguration: webKitConfiguration)
        )
        dialogPresenter = opener.dialogPresenter
        downloadHandler = opener.downloadHandler
        routeHandler = opener.routeHandler
        externalURLOpener = opener.externalURLOpener
        authenticationHandler = opener.authenticationHandler
        popupDismisser = opener.popupPresenter
        awaitsFirstPopupNavigation = true
    }

    /// Builds a popup's web view from the configuration WebKit passed for it.
    static func makePopupWebView(
        configuration webKitConfiguration: WKWebViewConfiguration,
        for configuration: HybridWebSessionConfiguration
    ) -> WKWebView {
        // The passed configuration shares the opener's user content controller, which holds the bridge's
        // SDK script and message handler. A fresh controller keeps both out of the popup, and keeps the
        // popup's `close()` from removing the opener's scripts and handlers.
        webKitConfiguration.userContentController = WKUserContentController()
        return HybridWebWebViewFactory.makeWebView(configuration: webKitConfiguration, for: configuration)
    }

    // MARK: - Opening

    /// Answers WebKit's request for a new window: the popup's web view, or `nil` when no window opens here.
    ///
    /// WebKit runs no navigation policy check for `window.open` first, so the opener's rule chain runs here.
    /// A `target="_blank"` link was already allowed by the chain; it runs again, with the same result for
    /// synchronous rules.
    /// Only `.popup` with a presenter needs a decision before returning; every other case keeps the
    /// asynchronous evaluation used for the other new-window behaviors.
    func webViewForNewWindow(
        _ action: WKNavigationAction,
        configuration webKitConfiguration: WKWebViewConfiguration
    ) -> WKWebView? {
        guard !isClosed else { return nil }
        var request = makeNavigationRequest(for: action)
        request.targetsNewWindow = true
        var urlRequest = action.request
        guard configuration.navigation.newWindowBehavior == .popup, let presenter = popupPresenter else {
            evaluateNewWindowRequest(request, urlRequest: urlRequest)
            return nil
        }
        // `window.open()` and `window.open('')` ask for an empty window; it starts at `about:blank`.
        if urlRequest.url?.absoluteString.isEmpty ?? true {
            let blank = URL(string: "about:blank")
            request.url = blank
            urlRequest.url = blank
        }
        // An asynchronous host rule cannot be awaited here. The popup's first navigation runs the whole
        // chain again, and a refusal there ends the popup.
        let verdict = policyChain.synchronousVerdict(for: request)
            ?? (policyChain.needsAsynchronousEvaluation ? nil : policyChain.trailingVerdict(for: request))
        if let verdict {
            guard verdict.decision == .allow else {
                _ = apply(verdict, to: request, urlRequest: urlRequest)
                return nil
            }
            record(verdict, for: request)
        }
        return openPopup(request: urlRequest, webKitConfiguration: webKitConfiguration, presenter: presenter)
    }

    /// Runs the whole chain for a new-window request and carries out the verdict once it is known.
    private func evaluateNewWindowRequest(_ request: HybridWebNavigationRequest, urlRequest: URLRequest) {
        let chain = policyChain
        Task { [weak self] in
            let verdict = await chain.evaluate(request)
            _ = self?.apply(verdict, to: request, urlRequest: urlRequest)
        }
    }

    private func openPopup(
        request: URLRequest,
        webKitConfiguration: WKWebViewConfiguration,
        presenter: any HybridWebPopupPresenting
    ) -> WKWebView? {
        let popup: HybridWebSession
        do {
            popup = try HybridWebSession(popupFrom: self, webKitConfiguration: webKitConfiguration, request: request)
        } catch {
            // Only possible for a configuration that validated for the opener but not for the child.
            if let url = request.url, url.scheme?.lowercased() != "about" {
                loadInsteadOfPopup(request)
            }
            return nil
        }
        popups.append(popup)
        presenter.present(popup: popup, openedBy: self)
        // A presenter that could not show the popup closes it; the page then gets no window, and nothing
        // opened.
        guard !popup.isClosed else { return nil }
        record(.popup(.opened))
        return popup.webView
    }

    /// Loads a popup's request in this session's web view, after the policy decision in progress.
    func loadInsteadOfPopup(_ request: URLRequest) {
        record(.popup(.fellBackToCurrentView))
        loadAfterCurrentDecision(request)
    }

    // MARK: - First navigation

    /// A popup's main frame committed a document; once that is a real page, refusals no longer end it.
    ///
    /// Waiting for the commit rather than the first allowed decision also covers the redirects of the
    /// first navigation: a refused redirect still ends the popup instead of leaving it empty.
    func popupNavigationDidCommit(to url: URL?) {
        guard awaitsFirstPopupNavigation, let url, !url.absoluteString.lowercased().hasPrefix("about:blank") else {
            return
        }
        awaitsFirstPopupNavigation = false
    }

    /// Ends a popup whose first real navigation, or a redirect of it, was refused before anything committed,
    /// instead of leaving an empty window or a failure page. Returns whether it did.
    ///
    /// The popup ends after the current decision, so a `.route` or `.openExternally` hand-off still happens.
    func popupNavigationWasRefused(_ decision: HybridWebNavigationDecision) -> Bool {
        guard awaitsFirstPopupNavigation else { return false }
        switch decision {
        case .cancel, .openExternally, .route:
            break
        case .allow, .download, .replace:
            return false
        }
        Task { [weak self] in
            guard let self, self.awaitsFirstPopupNavigation else { return }
            self.endPopup(recording: .closedBeforeFirstNavigation)
        }
        return true
    }

    // MARK: - Closing

    /// Ends a popup on the session's own initiative: dismisses it through the presenter saved when it
    /// opened, once, even if the opener is gone, and then closes it.
    func endPopup(recording event: HybridWebPopupEvent? = nil) {
        guard isPopup, !isClosed, !isDismissingPopup else { return }
        isDismissingPopup = true
        if let event {
            record(.popup(event))
        }
        // The presenter may close the popup, or even the opener, from `dismiss`; `close()` tolerates both.
        popupDismisser?.dismiss(popup: self)
        close()
    }

    /// Ends every popup of a session that is closing, before the session itself closes.
    func endPopups() {
        guard !popups.isEmpty else { return }
        isClosingPopups = true
        defer { isClosingPopups = false }
        for popup in popups {
            popup.endPopup()
        }
        popups.removeAll()
    }

    /// A popup of this session closed, however that happened.
    func popupDidClose(_ popup: HybridWebSession) {
        popups.removeAll { $0 === popup }
    }
}
