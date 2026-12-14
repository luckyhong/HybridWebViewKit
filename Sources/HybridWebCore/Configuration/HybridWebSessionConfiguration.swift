import Foundation

/// Everything a session needs, fixed when the session is created.
///
/// Start from one of the presets — ``browser(_:title:)``, ``localDocument(html:baseURL:title:options:)`` or
/// ``hybrid(_:bridge:title:)`` — and adjust individual properties. Call ``validated()`` to catch
/// combinations that can never work; the runtime validates again before it creates a session.
public struct HybridWebSessionConfiguration: Sendable {
    public var mode: HybridWebMode
    public var content: HybridWebContentSource
    public var title: HybridWebTitlePolicy
    public var navigation: HybridWebNavigationConfiguration
    public var dataStore: HybridWebDataStorePolicy
    public var userAgent: HybridWebUserAgentPolicy
    public var appearance: HybridWebAppearancePolicy
    /// Applied in order; later providers win on duplicate header names.
    public var requestHeaders: [any HybridWebRequestHeaderProviding]
    public var cookies: [any HybridWebCookieProviding]
    public var recovery: HybridWebRecoveryPolicy
    public var media: HybridWebMediaPolicy
    public var downloads: HybridWebDownloadPolicy
    /// Find in Page, element full screen and Writing Tools.
    public var interaction: HybridWebInteractionPolicy
    public var debug: HybridWebDebugOptions
    /// Receives diagnostic events. URLs in events are always redacted.
    public var observability: (any HybridWebObservabilitySink)?

    public init(
        mode: HybridWebMode,
        content: HybridWebContentSource,
        title: HybridWebTitlePolicy = .page(placeholder: nil),
        navigation: HybridWebNavigationConfiguration = HybridWebNavigationConfiguration(),
        dataStore: HybridWebDataStorePolicy = .default,
        userAgent: HybridWebUserAgentPolicy = .system,
        appearance: HybridWebAppearancePolicy = .forcedLight,
        requestHeaders: [any HybridWebRequestHeaderProviding] = [],
        cookies: [any HybridWebCookieProviding] = [],
        recovery: HybridWebRecoveryPolicy = HybridWebRecoveryPolicy(),
        media: HybridWebMediaPolicy = HybridWebMediaPolicy(),
        downloads: HybridWebDownloadPolicy = .disabled,
        interaction: HybridWebInteractionPolicy = HybridWebInteractionPolicy(),
        debug: HybridWebDebugOptions = HybridWebDebugOptions(),
        observability: (any HybridWebObservabilitySink)? = nil
    ) {
        self.mode = mode
        self.content = content
        self.title = title
        self.navigation = navigation
        self.dataStore = dataStore
        self.userAgent = userAgent
        self.appearance = appearance
        self.requestHeaders = requestHeaders
        self.cookies = cookies
        self.recovery = recovery
        self.media = media
        self.downloads = downloads
        self.interaction = interaction
        self.debug = debug
        self.observability = observability
    }

    // MARK: - Presets

    /// A web page without bridge access, rendered light.
    public static func browser(_ url: URL, title: HybridWebTitlePolicy = .page(placeholder: nil)) -> Self {
        Self(mode: .browser, content: .url(url), title: title)
    }

    /// Local HTML such as an agreement, following the host's appearance and with page scripts off.
    ///
    /// - Parameters:
    ///   - html: The document markup.
    ///   - baseURL: Resolves relative links and images. `nil` gives the document an opaque origin.
    ///   - title: How the container shows a title; hidden by default.
    ///   - options: Local-document switches such as page scripts and link handling.
    public static func localDocument(
        html: String,
        baseURL: URL? = nil,
        title: HybridWebTitlePolicy = .hidden,
        options: HybridWebLocalDocumentOptions = HybridWebLocalDocumentOptions()
    ) -> Self {
        Self(
            mode: .localDocument(options),
            content: .html(html, baseURL: baseURL),
            title: title,
            appearance: .followsHost(documentAdapter: nil)
        )
    }

    /// A trusted page that may use the bridge within `bridge`'s rules.
    public static func hybrid(
        _ url: URL,
        bridge: HybridWebBridgeConfiguration,
        title: HybridWebTitlePolicy = .page(placeholder: nil)
    ) -> Self {
        Self(mode: .hybrid(bridge), content: .url(url), title: title)
    }

    // MARK: - Popups

    /// The configuration for a child session that shows a window the page opened with `request`.
    ///
    /// The child browses without a bridge and without the opener's header and cookie providers, shows its
    /// page's own title, and opens further windows in itself. Everything else, including public key pins,
    /// the data store and the observability sink, is the opener's, so the popup shares the opener's cookies.
    /// A hybrid opener's trusted origins still bound the popup's main frame; see
    /// `HybridWebNavigationPolicyChain/openerBridge`.
    package func popupConfiguration(for request: URLRequest) -> HybridWebSessionConfiguration {
        var child = self
        child.mode = .browser
        child.content = .request(request)
        child.title = .page(placeholder: nil)
        child.requestHeaders = []
        child.cookies = []
        child.navigation.newWindowBehavior = .loadInCurrentView
        return child
    }

    // MARK: - Validation

    /// Returns `self` when the configuration can work, or throws the first problem found.
    public func validated() throws(HybridWebConfigurationError) -> Self {
        try validateContent()
        guard navigation.asyncDecisionTimeout > 0 else { throw .nonPositiveValue("asyncDecisionTimeout") }
        guard recovery.maxAutomaticReloads >= 0 else { throw .nonPositiveValue("maxAutomaticReloads") }
        guard recovery.automaticReloadWindow > 0 else { throw .nonPositiveValue("automaticReloadWindow") }
        if let maxBytes = downloads.maxBytes, maxBytes <= 0 {
            throw .nonPositiveValue("downloads.maxBytes")
        }
        for scheme in navigation.allowedExternalSchemes where Self.webKitSchemes.contains(scheme) {
            throw .invalidScheme(scheme)
        }
        if case .identified = dataStore {
            guard #available(iOS 17, *) else { throw .unavailableOnThisOSVersion("identified data store") }
        }
        return try withValidatedPins()
    }

    /// Validates every host, merges pins that share a host and subdomain flag, validates every hash and
    /// requires an isolated data store.
    private func withValidatedPins() throws(HybridWebConfigurationError) -> Self {
        guard !navigation.publicKeyPins.isEmpty else { return self }
        var merged: [HybridWebPublicKeyPin] = []
        for pin in navigation.publicKeyPins {
            guard HybridWebPublicKeyPin.isValidHost(pin.host) else { throw .invalidPublicKeyPin(pin.host) }
            let host = HybridWebPublicKeyPin.normalizedHost(pin.host)
            if let index = merged.firstIndex(where: {
                HybridWebPublicKeyPin.normalizedHost($0.host) == host && $0.includesSubdomains == pin.includesSubdomains
            }) {
                merged[index].sha256Base64.formUnion(pin.sha256Base64)
            } else {
                merged.append(pin)
            }
        }
        for pin in merged {
            let valid = !pin.sha256Base64.isEmpty && pin.sha256Base64.allSatisfy {
                Data(base64Encoded: $0)?.count == 32
            }
            guard valid else { throw .invalidPublicKeyPin(pin.host) }
        }
        if case .default = dataStore { throw .publicKeyPinsRequireIsolatedDataStore }
        var result = self
        result.navigation.publicKeyPins = merged
        return result
    }

    private func validateContent() throws(HybridWebConfigurationError) {
        switch mode {
        case .browser:
            break
        case .localDocument:
            if case .request = content {
                throw .contentSourceNotAllowed(.localDocument)
            }
        case .hybrid(let bridge):
            _ = try bridge.validated()
            if let url = content.initialURL, let origin = HybridWebOrigin(url: url),
               !bridge.trusts(origin, isMainFrame: true) {
                throw .initialOriginNotTrusted(origin.description)
            }
        }
    }

    private static let webKitSchemes: Set<String> = ["http", "https", "about", "data", "blob", "file", "javascript"]
}
