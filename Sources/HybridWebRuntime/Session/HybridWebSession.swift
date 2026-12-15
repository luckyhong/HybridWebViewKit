import Combine
import HybridWebCore
import UIKit
import WebKit

/// A web page and everything around it: navigation policy, state, dialogs, downloads and recovery.
///
/// A session owns its `WKWebView`. Embed ``webView`` directly or through the UI module, call
/// ``load()`` once, and call ``close()`` when the page goes away; a closed session cannot be reused.
///
/// The session never retains its host: dialog presenter, router and download handler are weak. The
/// ``authenticationHandler`` is the exception.
@MainActor
public final class HybridWebSession {
    /// Identifies the session in diagnostics.
    public let id = UUID()
    /// The validated configuration the session was created with.
    public let configuration: HybridWebSessionConfiguration
    /// The web view showing the content. Do not replace its delegates.
    public let webView: WKWebView

    /// The current state.
    public internal(set) var state = HybridWebState() {
        didSet {
            if state != oldValue {
                stateSubject.send(state)
            }
        }
    }

    /// Emits the current state on subscription and every change after it, on the main thread.
    public var statePublisher: AnyPublisher<HybridWebState, Never> {
        stateSubject.eraseToAnyPublisher()
    }

    /// Emits one-off activities such as `window.close()` requests.
    public var activityPublisher: AnyPublisher<HybridWebSessionActivity, Never> {
        activitySubject.eraseToAnyPublisher()
    }

    /// Presents `alert`, `confirm` and `prompt`. Without one, dialogs complete with default answers.
    public weak var dialogPresenter: (any HybridWebDialogPresenting)?
    /// Handles `HybridWebNavigationDecision/route(_:)` decisions.
    public weak var routeHandler: (any HybridWebRouteHandling)?
    /// Receives downloads. Without one, downloads are cancelled.
    public weak var downloadHandler: (any HybridWebDownloadHandling)?
    /// Opens URLs for `HybridWebNavigationDecision/openExternally(_:)`.
    public var externalURLOpener: any HybridWebExternalURLOpening = HybridWebSystemURLOpener()
    /// Answers authentication challenges. Without one, challenges get default handling, except
    /// public key pin checks, which apply either way.
    ///
    /// Unlike the presenter and handlers above, the session retains this handler, so an authentication
    /// policy cannot silently disappear. Do not retain the session from the handler. ``close()`` sets it
    /// to `nil`: a closed session cancels every challenge.
    public var authenticationHandler: (any HybridWebAuthenticationChallengeHandling)?

    // MARK: Popups

    /// Shows windows the page opens while `HybridWebNavigationConfiguration/newWindowBehavior` is
    /// `HybridWebNewWindowBehavior/popup`. Without one, such windows load in this session's web view.
    ///
    /// Popups do not inherit it: a popup opens further windows in its own web view.
    public weak var popupPresenter: (any HybridWebPopupPresenting)?
    /// The session whose page opened this popup; `nil` for other sessions and once the opener is released.
    public private(set) weak var opener: HybridWebSession?
    /// Open popups of this session, oldest first. The session retains each popup until the popup closes.
    public internal(set) var popups: [HybridWebSession] = []
    /// Whether the session shows a window that another session's page opened. Stays `true` after the
    /// opener is released or closed.
    public let isPopup: Bool
    /// The opener's presenter when this popup opened, kept to dismiss the popup even after the opener is gone.
    weak var popupDismisser: (any HybridWebPopupPresenting)?
    /// A popup whose first real page (anything but `about:blank`) has not committed yet.
    var awaitsFirstPopupNavigation = false
    /// Set once the session started ending this popup, so the presenter is asked to dismiss it only once.
    var isDismissingPopup = false
    /// Set while the session ends its popups during ``close()``, so a re-entrant `close()` does nothing.
    var isClosingPopups = false

    let policyChain: HybridWebNavigationPolicyChain
    private let titleResolver: HybridWebTitleResolver
    private let stateSubject: CurrentValueSubject<HybridWebState, Never>
    let activitySubject = PassthroughSubject<HybridWebSessionActivity, Never>()
    let navigationCoordinator: HybridWebNavigationCoordinator
    /// Replaces the navigation coordinator when the session closes; see ``close()``.
    private var closedSessionDelegate: HybridWebClosedSessionDelegate?
    private let uiCoordinator: HybridWebUIDelegateCoordinator
    let downloadCoordinator: HybridWebDownloadCoordinator
    /// Authentication challenges waiting for an answer; cancelled when the session closes.
    let pendingChallenges = HybridWebPendingChallenges()
    private var observer: HybridWebWebViewObserver?

    /// The next main-frame navigation loads the content source.
    var initialNavigationPending = false
    /// The WKNavigation returned when the content source was loaded, to recognize its commit.
    var contentSourceNavigation: WKNavigation?
    /// Whether the committed main-frame document is the content source.
    var isShowingContentSource = false
    /// HTTP method of the main-frame navigation most recently allowed, and of the committed one.
    var pendingMainFrameMethod = "GET"
    var committedMainFrameMethod = "GET"
    var loadStartedAt: Date?
    var automaticReloadDates: [Date] = []
    /// The URL of the most recently committed main-frame document, kept to recover a page the web view forgot.
    var lastCommittedURL: URL?
    private var foregroundObservation: AnyCancellable?
    private var contentLoadTask: Task<Void, Never>?
    /// How many times the remote content source was requested; the first request is the initial load.
    private var remoteContentLoadCount = 0
    var hostColorScheme: HybridWebColorScheme?
    /// A title set by the page through the bridge. Cleared on every main-frame commit.
    var bridgeTitleOverride: String?
    /// The bridge of a hybrid session; `nil` in other modes.
    package let bridgeKernel: HybridWebBridgeKernel?
    /// Told about every `emit(_:)` of an open session, with whether the event would reach the page.
    /// While set, events are not sent to the web view; the plugin test harness uses this.
    package var bridgeEventObserver: (@MainActor (HybridWebBridgeEvent, _ wasDelivered: Bool) -> Void)?
    /// The SDK user script, injected only while the main frame's origin is trusted.
    let bridgeUserScript: WKUserScript?
    var isBridgeUserScriptInstalled = false
    /// Scripts added through `addInternalUserScript`, re-added when the SDK is removed.
    var internalUserScripts: [WKUserScript] = []
    /// Bridge plugins, retained until the session closes.
    private(set) var bridgePlugins: [any HybridWebBridgePlugin]

    /// Creates a session. The configuration is validated first.
    ///
    /// - Parameters:
    ///   - configuration: What the session loads and how; fixed for the session's lifetime.
    ///   - plugins: Bridge plugins; only allowed in `HybridWebMode/hybrid(_:)` sessions.
    /// - Throws: Configuration problems, including `HybridWebConfigurationError/bridgePluginsRequireHybridMode`,
    ///   `HybridWebConfigurationError/invalidBridgeRegistration(_:)`, and
    ///   `HybridWebConfigurationError/conflictingPublicKeyPins` when the same identified data store was used
    ///   with different public key pins earlier in the process, even by a session that has closed since.
    public convenience init(
        configuration: HybridWebSessionConfiguration,
        plugins: [any HybridWebBridgePlugin] = []
    ) throws(HybridWebConfigurationError) {
        try self.init(configuration: configuration, plugins: plugins, popup: nil)
    }

    /// Creates a session, or a popup when `popup` is set; see `init(popupFrom:webKitConfiguration:request:)`.
    init(
        configuration: HybridWebSessionConfiguration,
        plugins: [any HybridWebBridgePlugin],
        popup: HybridWebPopupOrigin?
    ) throws(HybridWebConfigurationError) {
        let configuration = try configuration.validated()
        self.configuration = configuration
        titleResolver = HybridWebTitleResolver(policy: configuration.title)
        if case .hybrid(let bridge) = configuration.mode {
            let registry = try HybridWebBridgeRegistry(plugins: plugins)
            let kernel = HybridWebBridgeKernel(configuration: bridge, registry: registry)
            bridgeKernel = kernel
            bridgeUserScript = HybridWebBridgeScript.sdk(for: bridge).map { source in
                WKUserScript(
                    source: source,
                    injectionTime: .atDocumentStart,
                    forMainFrameOnly: !bridge.accessRules.contains { $0.frames == .allFrames },
                    in: .page
                )
            }
        } else {
            guard plugins.isEmpty else { throw .bridgePluginsRequireHybridMode }
            bridgeKernel = nil
            bridgeUserScript = nil
        }
        bridgePlugins = plugins
        // Last step that can throw, so a failed initializer never leaves a registration behind.
        try Self.registerPins(of: configuration)

        (policyChain, webView) = Self.makePolicyChainAndWebView(for: configuration, popup: popup)
        isPopup = popup != nil
        opener = popup?.opener

        var initialState = HybridWebState(title: titleResolver.resolve(pageTitle: nil))
        if popup != nil {
            // WebKit loads the popup's page itself; `.idle` would invite a host to call `load()`.
            initialState.phase = .loading
        }
        state = initialState
        stateSubject = CurrentValueSubject(initialState)
        navigationCoordinator = HybridWebNavigationCoordinator()
        uiCoordinator = HybridWebUIDelegateCoordinator()
        downloadCoordinator = HybridWebDownloadCoordinator()

        navigationCoordinator.session = self
        uiCoordinator.session = self
        downloadCoordinator.session = self
        webView.navigationDelegate = navigationCoordinator
        webView.uiDelegate = uiCoordinator
        observer = HybridWebWebViewObserver(webView: webView) { [weak self] in
            self?.refreshWebViewState()
        }
        installBridge()
        for plugin in bridgePlugins {
            plugin.didAttach(to: self)
        }
        if configuration.recovery.checksContentOnForeground {
            foregroundObservation = NotificationCenter.default
                .publisher(for: UIApplication.didBecomeActiveNotification)
                .sink { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.scheduleForegroundCheck()
                    }
                }
        }
    }

    /// The navigation rules and the web view of a new session, or of a popup built from WebKit's configuration.
    private static func makePolicyChainAndWebView(
        for configuration: HybridWebSessionConfiguration,
        popup: HybridWebPopupOrigin?
    ) -> (HybridWebNavigationPolicyChain, WKWebView) {
        if let popup {
            // WebKit's popup configuration already carries the opener's scheme handlers. A hybrid opener's
            // trusted origins keep applying to the popup's main frame, which has no bridge of its own.
            let openerChain = popup.opener.policyChain
            let chain = HybridWebNavigationPolicyChain(
                mode: configuration.mode,
                configuration: configuration.navigation,
                internalSchemes: openerChain.internalSchemes,
                openerBridge: openerChain.trustedOriginsBridge
            )
            return (chain, makePopupWebView(configuration: popup.webKitConfiguration, for: configuration))
        }
        var schemeHandlers: [String: any WKURLSchemeHandler] = [:]
        if let host = configuration.content.virtualHost {
            schemeHandlers[host.scheme] = HybridWebVirtualHostSchemeHandler(hosts: [host])
        }
        let chain = HybridWebNavigationPolicyChain(
            mode: configuration.mode,
            configuration: configuration.navigation,
            internalSchemes: Set(schemeHandlers.keys)
        )
        return (chain, HybridWebWebViewFactory.makeWebView(for: configuration, schemeHandlers: schemeHandlers))
    }

    /// Checks this session's pins against the ones its identified data store was first used with.
    private static func registerPins(
        of configuration: HybridWebSessionConfiguration
    ) throws(HybridWebConfigurationError) {
        if case .identified(let store) = configuration.dataStore {
            try HybridWebPinRegistry.register(store: store, pins: Set(configuration.navigation.publicKeyPins))
        }
    }

    private func scheduleForegroundCheck() {
        Task { [weak self] in
            await self?.checkContentAfterForeground()
        }
    }

    // MARK: - User intents

    /// Loads the content source. Calling it again restarts the content source from scratch.
    public func load() {
        guard !isClosed else { return }
        loadContentSource()
    }

    /// Reloads the current page. Before anything was committed, loads the content source.
    ///
    /// Reloading the content source asks header and cookie providers again.
    public func reload() {
        guard !isClosed else { return }
        if webView.url == nil || isShowingContentSource {
            loadContentSource()
        } else {
            webView.reload()
        }
    }

    public func stopLoading() {
        guard !isClosed else { return }
        contentLoadTask?.cancel()
        webView.stopLoading()
        refreshPhaseAfterInterruption()
    }

    public func goBack() {
        guard !isClosed, webView.canGoBack else { return }
        webView.goBack()
    }

    public func goForward() {
        guard !isClosed, webView.canGoForward else { return }
        webView.goForward()
    }

    /// Whether ``unloadContent()`` released the page and ``restoreContentIfNeeded()`` has not run yet.
    public private(set) var isContentUnloaded = false

    /// Replaces the page with an empty document to free memory, keeping the session usable.
    ///
    /// Intended for off-screen embedded pages without navigation controls (for example in a
    /// scrolled-away cell): the empty document becomes a history entry, and page state such as scroll
    /// position and form input is lost. The phase stays ``HybridWebPhase/idle`` until restored.
    public func unloadContent() {
        guard !isClosed, !isContentUnloaded else { return }
        contentLoadTask?.cancel()
        webView.stopLoading()
        isContentUnloaded = true
        webView.loadHTMLString("", baseURL: nil)
        state.phase = .idle
        state.progress = 0
    }

    /// Loads the content source again after ``unloadContent()``. Does nothing otherwise.
    public func restoreContentIfNeeded() {
        guard !isClosed, isContentUnloaded else { return }
        isContentUnloaded = false
        loadContentSource()
    }

    /// Ends the session. Idempotent; a closed session cannot be reused.
    ///
    /// Closing stops loading, answers pending dialogs, answers every pending authentication challenge with
    /// `.cancelAuthenticationChallenge`, cancels downloads, detaches bridge plugins and scripts, sets
    /// ``authenticationHandler`` to `nil`, and replaces the web view's navigation delegate with an internal
    /// one that cancels every navigation action, navigation response and authentication challenge, so a
    /// load started on the web view later cannot skip the session's public key pins.
    ///
    /// Each download still in progress has its partial file removed and is reported to the
    /// ``downloadHandler`` through `downloadDidFail(_:session:)` before `close()` returns.
    ///
    /// The web view stays in whatever view hierarchy the host put it in, but that cancelling delegate lives
    /// only as long as the session: keep the session for as long as you keep its web view.
    ///
    /// Before anything else, each of the session's ``popups`` is dismissed through the presenter that showed
    /// it and closed. Closing a popup yourself, for example when the user taps its close button, removes it
    /// from its opener's ``popups`` without calling `HybridWebPopupPresenting/dismiss(popup:)`.
    public func close() {
        guard !isClosed, !isClosingPopups else { return }
        endPopups()
        contentLoadTask?.cancel()
        webView.stopLoading()
        observer?.invalidate()
        observer = nil
        foregroundObservation = nil
        uiCoordinator.completePendingDialogs()
        pendingChallenges.cancelAll()
        downloadCoordinator.cancelAll()
        bridgeKernel?.close()
        let plugins = bridgePlugins
        bridgePlugins = []
        for plugin in plugins {
            plugin.didDetach(from: self)
        }
        let closedSessionDelegate = HybridWebClosedSessionDelegate()
        self.closedSessionDelegate = closedSessionDelegate
        webView.navigationDelegate = closedSessionDelegate
        webView.uiDelegate = nil
        authenticationHandler = nil
        webView.configuration.userContentController.removeAllUserScripts()
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        state.phase = .closed
        state.progress = 0
        record(.sessionClosed)
        stateSubject.send(completion: .finished)
        activitySubject.send(completion: .finished)
        opener?.popupDidClose(self)
    }

    /// Tells a session that follows the host's appearance about the current color scheme.
    ///
    /// Sessions with a forced appearance ignore the call.
    public func applyHostColorScheme(_ colorScheme: HybridWebColorScheme) {
        guard !isClosed, case .followsHost(let adapter) = configuration.appearance else { return }
        hostColorScheme = colorScheme
        webView.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        if let script = adapter?.script(applying: colorScheme) {
            webView.evaluateJavaScript(script, in: nil, in: HybridWebWebViewFactory.internalContentWorld)
        }
    }

    /// Evaluates script in the page's content world. Not part of the stable API: pages should be
    /// driven through the bridge. Intended for tests and for migrating legacy components.
    ///
    /// - Returns: The JSON-compatible result; `.null` for `undefined` and non-JSON results.
    @_spi(HybridWebUnsafe)
    public func evaluateJavaScript(_ script: String) async throws -> HybridWebJSONValue {
        try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(script, in: nil, in: .page) { result in
                switch result {
                case .success(let value):
                    let json = try? HybridWebJSONValue(foundationObject: value, maxDepth: 64)
                    continuation.resume(returning: json ?? .null)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Content loading

    var isClosed: Bool {
        state.phase == .closed
    }

    func loadContentSource() {
        contentLoadTask?.cancel()
        contentLoadTask = nil
        initialNavigationPending = true
        bridgeTitleOverride = nil
        state.phase = .loading
        state.httpStatusCode = nil
        record(.loadStarted(url: HybridWebRedactedURL(configuration.content.initialURL)))

        switch configuration.content {
        case .request(let request):
            contentLoadTask = Task { [weak self] in
                await self?.loadRemoteContent(request)
            }
        case .html(let html, let baseURL):
            contentSourceNavigation = webView.loadHTMLString(html, baseURL: baseURL)
        case .fileURL(let url, let readAccessURL):
            contentSourceNavigation = webView.loadFileURL(url, allowingReadAccessTo: readAccessURL)
        case .data(let data, let mimeType, let encoding, let baseURL):
            contentSourceNavigation = webView.load(
                data,
                mimeType: mimeType,
                characterEncodingName: encoding,
                baseURL: baseURL
            )
        case .virtualHost(let host, let path):
            guard let url = host.url(forPath: path) else {
                fail(with: HybridWebError(URLError(.badURL)))
                return
            }
            contentSourceNavigation = webView.load(URLRequest(url: url))
        }
    }

    /// Applies cookie and header providers, then loads the request.
    private func loadRemoteContent(_ original: URLRequest) async {
        guard let url = original.url else {
            fail(with: HybridWebError(URLError(.badURL)))
            return
        }
        let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
        for provider in configuration.cookies {
            for cookie in await provider.cookies(for: url) {
                if let httpCookie = cookie.httpCookie {
                    await cookieStore.setCookie(httpCookie)
                }
            }
        }
        var request = original
        let isInitialLoad = remoteContentLoadCount == 0
        remoteContentLoadCount += 1
        for provider in configuration.requestHeaders {
            for (name, value) in await provider.headerFields(for: url, isInitialLoad: isInitialLoad) {
                request.setValue(value, forHTTPHeaderField: name)
            }
        }
        guard !Task.isCancelled, !isClosed else { return }
        contentSourceNavigation = webView.load(request)
    }

    // MARK: - State

    func refreshWebViewState() {
        guard !isClosed else { return }
        var next = state
        next.url = webView.url
        next.pageTitle = webView.title
        next.title = titleResolver.resolve(pageTitle: webView.title, bridgeOverride: bridgeTitleOverride)
        next.progress = webView.estimatedProgress
        next.canGoBack = webView.canGoBack
        next.canGoForward = webView.canGoForward
        // WebKit updates `url` and `isLoading` before it calls `didStartProvisionalNavigation`;
        // keep the phase consistent with them so a new URL is never reported as finished.
        if isContentUnloaded {
            next.phase = .idle
        } else if webView.isLoading, next.phase == .finished || next.phase == .idle {
            next.phase = .loading
        } else if !webView.isLoading, next.phase == .loading, webView.url != nil, !initialNavigationPending {
            // Loading stopped without a commit (for example a refused link); keep showing the old page.
            next.phase = .finished
        }
        next.isTrusted = isTrustedForBridge(webView.url)
        state = next
    }

    private func isTrustedForBridge(_ url: URL?) -> Bool {
        guard case .hybrid(let bridge) = configuration.mode, let url, let origin = HybridWebOrigin(url: url) else {
            return false
        }
        return bridge.trusts(origin, isMainFrame: true)
    }

    package func record(_ event: HybridWebEvent) {
        configuration.observability?.record(
            HybridWebEventRecord(sessionID: id, mode: configuration.mode.kind, event: event)
        )
    }
}
