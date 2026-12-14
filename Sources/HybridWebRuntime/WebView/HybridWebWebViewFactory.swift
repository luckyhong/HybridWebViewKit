import HybridWebCore
import UIKit
import WebKit

/// Builds the `WKWebView` of a session from its configuration.
@MainActor
enum HybridWebWebViewFactory {
    /// The content world for scripts installed by the package, isolated from page scripts.
    static let internalContentWorld = WKContentWorld.world(name: "HybridWebKit")

    static func makeWebView(
        for configuration: HybridWebSessionConfiguration,
        schemeHandlers: [String: any WKURLSchemeHandler]
    ) -> WKWebView {
        makeWebView(
            configuration: makeConfiguration(for: configuration, schemeHandlers: schemeHandlers),
            for: configuration
        )
    }

    /// The WebKit configuration of a new session's web view: data store, user agent application name,
    /// media, interaction and scheme handlers.
    static func makeConfiguration(
        for configuration: HybridWebSessionConfiguration,
        schemeHandlers: [String: any WKURLSchemeHandler]
    ) -> WKWebViewConfiguration {
        let webConfiguration = WKWebViewConfiguration()
        webConfiguration.websiteDataStore = dataStore(for: configuration.dataStore)
        if case .appendingApplicationName(let name) = configuration.userAgent {
            // Keep WebKit's own application name (`Mobile/…` on iOS): pages detect phones by that token.
            let base = webConfiguration.applicationNameForUserAgent?.trimmingCharacters(in: .whitespaces) ?? ""
            webConfiguration.applicationNameForUserAgent = base.isEmpty ? name : "\(base) \(name)"
        }
        applyMedia(configuration.media, to: webConfiguration)
        applyInteraction(configuration.interaction, to: webConfiguration)
        // Content JavaScript is decided per navigation (local documents may disable it).
        webConfiguration.defaultWebpagePreferences.allowsContentJavaScript = true
        webConfiguration.preferences.javaScriptCanOpenWindowsAutomatically = false
        for (scheme, handler) in schemeHandlers {
            webConfiguration.setURLSchemeHandler(handler, forURLScheme: scheme)
        }
        return webConfiguration
    }

    /// Creates the web view from `webConfiguration` and applies the settings that belong to the web view
    /// itself: custom user agent, appearance, inspectability and find interaction.
    ///
    /// Popups pass the configuration WebKit hands to `createWebViewWith`, which already carries the
    /// opener's configuration settings.
    static func makeWebView(
        configuration webConfiguration: WKWebViewConfiguration,
        for configuration: HybridWebSessionConfiguration
    ) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: webConfiguration)
        if case .custom(let userAgent) = configuration.userAgent {
            webView.customUserAgent = userAgent
        }
        switch configuration.appearance.forcedColorScheme {
        case .light: webView.overrideUserInterfaceStyle = .light
        case .dark: webView.overrideUserInterfaceStyle = .dark
        case nil: webView.overrideUserInterfaceStyle = .unspecified
        }
        if #available(iOS 16.4, *) {
            webView.isInspectable = configuration.debug.isInspectable
        }
        if #available(iOS 16, *) {
            webView.isFindInteractionEnabled = configuration.interaction.allowsFindInteraction
        }
        return webView
    }

    private static func applyInteraction(
        _ interaction: HybridWebInteractionPolicy,
        to configuration: WKWebViewConfiguration
    ) {
        if #available(iOS 15.4, *) {
            configuration.preferences.isElementFullscreenEnabled = interaction.allowsElementFullscreen
        }
        if #available(iOS 18, *) {
            switch interaction.writingTools {
            case .systemDefault: break
            case .none: configuration.writingToolsBehavior = .none
            case .limited: configuration.writingToolsBehavior = .limited
            case .complete: configuration.writingToolsBehavior = .complete
            }
        }
    }

    private static func dataStore(for policy: HybridWebDataStorePolicy) -> WKWebsiteDataStore {
        switch policy {
        case .default:
            return .default()
        case .nonPersistent:
            return .nonPersistent()
        case .identified(let identifier):
            if #available(iOS 17, *) {
                return WKWebsiteDataStore(forIdentifier: identifier)
            }
            // Unreachable: configuration validation rejects identified stores before iOS 17.
            return .nonPersistent()
        }
    }

    private static func applyMedia(_ media: HybridWebMediaPolicy, to configuration: WKWebViewConfiguration) {
        configuration.allowsInlineMediaPlayback = media.allowsInlinePlayback
        configuration.mediaTypesRequiringUserActionForPlayback = media.requiresUserActionForPlayback ? .all : []
        configuration.allowsPictureInPictureMediaPlayback = media.allowsPictureInPicture
        configuration.allowsAirPlayForMediaPlayback = media.allowsAirPlay
    }
}
