import Foundation

/// How the session's user agent is formed.
///
/// The package never rewrites `navigator.userAgent` with script; all changes go through WebKit so
/// that HTTP headers and JavaScript agree.
public enum HybridWebUserAgentPolicy: Sendable, Equatable {
    /// WebKit's default user agent.
    case system
    /// WebKit's default user agent, including its own application name (`Mobile/…` on iOS),
    /// followed by `applicationName`, for example `MyApp/2.0`.
    case appendingApplicationName(String)
    /// A complete replacement. Pages that sniff the user agent may break; prefer appending.
    case custom(String)
}

/// Color scheme of the web content.
public enum HybridWebColorScheme: String, Sendable, Hashable {
    case light
    case dark
}

/// Whether web content follows the host's light/dark appearance.
public enum HybridWebAppearancePolicy: Sendable {
    /// Content is always rendered light: `prefers-color-scheme` reports `light` and the view
    /// background stays light. Recommended for remote pages that were not designed for dark mode.
    case forcedLight
    /// Content is always rendered dark.
    case forcedDark
    /// Content follows the host's appearance. `documentAdapter`, when present, is told about every
    /// change so local documents can swap their palette.
    case followsHost(documentAdapter: (any HybridWebDocumentAppearanceAdapting)?)

    /// The forced scheme, or `nil` when following the host.
    public var forcedColorScheme: HybridWebColorScheme? {
        switch self {
        case .forcedLight: .light
        case .forcedDark: .dark
        case .followsHost: nil
        }
    }
}

/// Produces the script that applies a color scheme to a document the host controls.
///
/// The returned script runs in the package's internal content world, so it works even when page
/// scripts are disabled. Return `nil` when no script is needed.
public protocol HybridWebDocumentAppearanceAdapting: Sendable {
    func script(applying colorScheme: HybridWebColorScheme) -> String?
}
