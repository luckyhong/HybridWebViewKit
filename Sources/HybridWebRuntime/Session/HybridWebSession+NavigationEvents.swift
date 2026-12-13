import Foundation
import HybridWebCore
import WebKit

// Navigation, recovery and hand-off callbacks. Called by the session's delegate coordinators only.
extension HybridWebSession {
    /// Converts a WebKit action into a policy request, consuming the pending initial-load flag.
    func makeNavigationRequest(for action: WKNavigationAction) -> HybridWebNavigationRequest {
        let isMainFrame = action.targetsMainFrame
        var isInitialLoad = false
        if isMainFrame, action.targetFrame != nil, initialNavigationPending {
            initialNavigationPending = false
            isInitialLoad = true
        }
        return HybridWebNavigationRequest(
            url: action.request.url,
            isMainFrame: isMainFrame,
            targetsNewWindow: action.targetFrame == nil,
            kind: HybridWebNavigationKind(action.navigationType),
            sourceOrigin: HybridWebOrigin(action.sourceFrame.securityOrigin),
            httpMethod: action.request.httpMethod ?? "GET",
            isInitialLoad: isInitialLoad,
            isDownloadRequest: action.shouldPerformDownload
        )
    }

    /// Whether page scripts may run in the document a navigation loads.
    func allowsContentJavaScript(for request: HybridWebNavigationRequest) -> Bool {
        guard case .localDocument(let options) = configuration.mode, request.isMainFrame else { return true }
        // The initial local document honors the option; pages reached by links behave like the web.
        let reloadsContentSource = request.kind == .reload && isShowingContentSource
        return (request.isInitialLoad || reloadsContentSource) ? options.allowsContentJavaScript : true
    }

    /// Carries out a verdict and returns the policy for WebKit.
    func apply(
        _ verdict: HybridWebNavigationVerdict,
        to request: HybridWebNavigationRequest,
        urlRequest: URLRequest
    ) -> WKNavigationActionPolicy {
        record(verdict, for: request)
        guard !isClosed else { return .cancel }
        if request.isMainFrame, !request.targetsNewWindow, verdict.decision != .allow {
            mainFrameNavigationWasRefused(request, decision: verdict.decision)
        }
        switch verdict.decision {
        case .allow:
            if request.targetsNewWindow {
                // WebKit asks about a `target="_blank"` link before it asks for the window. Allowing it
                // lets WebKit call `createWebViewWith`, which opens the popup.
                if configuration.navigation.newWindowBehavior == .popup, popupPresenter != nil {
                    return .allow
                }
                openNewWindow(urlRequest)
                return .cancel
            }
            if request.isMainFrame {
                pendingMainFrameMethod = request.httpMethod
                popupNavigationWasAllowed(to: request.url)
            }
            return .allow
        case .cancel:
            return .cancel
        case .openExternally(let url):
            openExternally(url)
            return .cancel
        case .route(let url):
            let succeeded = routeHandler?.route(url, from: self) ?? false
            activitySubject.send(.handedOff(url: url, decision: .route, succeeded: succeeded))
            return .cancel
        case .download:
            return canDownload ? .download : .cancel
        case .replace(let replacement):
            loadAfterCurrentDecision(replacement)
            return .cancel
        }
    }

    /// Records a navigation decision for diagnostics.
    func record(_ verdict: HybridWebNavigationVerdict, for request: HybridWebNavigationRequest) {
        record(.navigationDecided(
            url: HybridWebRedactedURL(request.url),
            isMainFrame: request.isMainFrame,
            decision: verdict.decision.kind,
            rule: verdict.rule
        ))
    }

    var canDownload: Bool {
        configuration.downloads.isEnabled && downloadHandler != nil && !isClosed
    }

    private func openNewWindow(_ request: URLRequest) {
        switch configuration.navigation.newWindowBehavior {
        case .loadInCurrentView:
            loadAfterCurrentDecision(request)
        case .popup:
            // Reached only without a popup presenter; see `webViewForNewWindow(_:configuration:)`.
            loadInsteadOfPopup(request)
        case .openExternally:
            if let url = request.url {
                openExternally(url)
            }
        case .ignore:
            break
        }
    }

    /// Starts a load once the policy decision in progress has been answered.
    func loadAfterCurrentDecision(_ request: URLRequest) {
        Task { [weak self] in
            guard let self, !self.isClosed else { return }
            self.webView.load(request)
        }
    }

    private func openExternally(_ url: URL) {
        let opener = externalURLOpener
        Task { [weak self] in
            let succeeded = await opener.open(url)
            self?.activitySubject.send(.handedOff(url: url, decision: .openExternally, succeeded: succeeded))
        }
    }

    /// A refused main-frame navigation produces no WebKit callbacks, so the phase is settled here.
    private func mainFrameNavigationWasRefused(
        _ request: HybridWebNavigationRequest,
        decision: HybridWebNavigationDecision
    ) {
        if popupNavigationWasRefused(decision) {
            return
        }
        if request.isInitialLoad, decision == .cancel {
            fail(with: .blockedByPolicy(url: request.url))
            return
        }
        // Let WebKit drop the refused navigation, then derive the phase from what is still loading.
        Task { [weak self] in
            self?.refreshPhaseAfterInterruption()
        }
    }

    func mainFrameNavigationDidStart() {
        guard !isContentUnloaded else { return }
        loadStartedAt = Date()
        state.phase = .loading
    }

    func mainFrameNavigationDidCommit(_ navigation: WKNavigation?) {
        isShowingContentSource = navigation != nil && navigation === contentSourceNavigation
        committedMainFrameMethod = pendingMainFrameMethod
        lastCommittedURL = webView.url
        bridgeTitleOverride = nil
        bridgeDocumentDidChange()
        guard !isContentUnloaded else { return }
        state.phase = .interactive
        refreshWebViewState()
    }

    func mainFrameDidReceive(httpStatusCode: Int?) {
        state.httpStatusCode = httpStatusCode
    }

    func mainFrameNavigationDidFinish() {
        guard !isContentUnloaded else { return }
        state.phase = .finished
        let duration = loadStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        record(.loadFinished(url: HybridWebRedactedURL(webView.url), duration: duration))
        if let hostColorScheme {
            applyHostColorScheme(hostColorScheme)
        }
        refreshWebViewState()
    }

    func mainFrameNavigationDidFail(_ error: any Error) {
        if HybridWebError.isCancellation(error) {
            refreshPhaseAfterInterruption()
        } else {
            fail(with: HybridWebError(error))
        }
    }

    func fail(with error: HybridWebError) {
        state.phase = .failed(error)
        record(.loadFailed(url: error.failingURL ?? HybridWebRedactedURL(webView.url), error: error))
    }

    func refreshPhaseAfterInterruption() {
        guard !isClosed else { return }
        if webView.isLoading {
            state.phase = .loading
        } else if state.phase == .loading || state.phase == .interactive {
            state.phase = webView.url == nil ? .idle : .finished
        }
    }

    /// Reloads after the web content process died, unless that could repeat a side effect.
    /// Package-visible so tests can simulate a termination.
    package func contentProcessDidTerminate() {
        guard !isClosed else { return }
        bridgeDocumentDidChange()
        let now = Date()
        let recovery = configuration.recovery
        automaticReloadDates.removeAll { now.timeIntervalSince($0) > recovery.automaticReloadWindow }
        let isIdempotent = ["GET", "HEAD"].contains(committedMainFrameMethod)
            && (!isShowingContentSource || configuration.content.isIdempotent)
        let willReload = recovery.reloadsAutomatically
            && isIdempotent
            && automaticReloadDates.count < recovery.maxAutomaticReloads
        record(.contentProcessTerminated(url: HybridWebRedactedURL(webView.url), willReload: willReload))
        guard willReload else {
            state.phase = .terminated
            return
        }
        automaticReloadDates.append(now)
        reloadAfterTermination()
    }

    func adopt(_ download: WKDownload) {
        downloadCoordinator.adopt(download)
    }

    /// Whether ``startDownload(from:)`` can start: downloads are enabled and a handler is set.
    package var acceptsDownloads: Bool {
        canDownload
    }

    /// Downloads `url` with the session's data store and hands the file to the download handler,
    /// bypassing navigation. Callers check the URL against their own rules first.
    ///
    /// - Returns: Whether the download started.
    package func startDownload(from url: URL) async -> Bool {
        guard canDownload else { return false }
        let download = await webView.startDownload(using: URLRequest(url: url))
        guard canDownload else {
            _ = await download.cancel()
            return false
        }
        adopt(download)
        return true
    }

    /// Asks the host to close the page, as `window.close()` does.
    ///
    /// A popup is not asked: the session dismisses it through its presenter and closes it, without
    /// emitting ``HybridWebSessionActivity/closeRequested``.
    package func requestClose() {
        guard !isClosed else { return }
        if isPopup {
            endPopup()
            return
        }
        activitySubject.send(.closeRequested)
    }

    /// Sets or clears the title a page chose through the bridge, when the title policy allows it.
    /// Cleared automatically on every main-frame commit.
    ///
    /// - Returns: Whether the title policy accepted it.
    @discardableResult
    package func setPageTitleOverride(_ title: String?) -> Bool {
        guard !isClosed, configuration.title.acceptsBridgeOverride else { return false }
        bridgeTitleOverride = title
        refreshWebViewState()
        return true
    }
}
