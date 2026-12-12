import Foundation

/// How the container title is chosen from the host's fixed title, the page title and the bridge.
public enum HybridWebTitlePolicy: Sendable, Equatable {
    /// Always show `title`; page titles are ignored.
    case fixed(String)
    /// Show the page title; until the page has one, show `placeholder`.
    case page(placeholder: String?)
    /// Show `title` until the page has a title, then the page title.
    case fixedThenPage(String)
    /// Show no title at all.
    case hidden

    /// Whether a page may replace the title through the bridge (`navigation.setTitle`).
    ///
    /// Fixed and hidden titles are host decisions that pages cannot override.
    public var acceptsBridgeOverride: Bool {
        switch self {
        case .page, .fixedThenPage: true
        case .fixed, .hidden: false
        }
    }
}

/// Combines the title sources according to a ``HybridWebTitlePolicy``.
///
/// Priority: a bridge override (when the policy accepts one) beats the page title, which beats
/// the fixed or placeholder title. Whitespace-only titles count as missing.
public struct HybridWebTitleResolver: Sendable, Equatable {
    public var policy: HybridWebTitlePolicy

    public init(policy: HybridWebTitlePolicy) {
        self.policy = policy
    }

    /// The title to display, or `nil` for none.
    public func resolve(pageTitle: String?, bridgeOverride: String? = nil) -> String? {
        let page = Self.normalized(pageTitle)
        let override = Self.normalized(bridgeOverride)
        switch policy {
        case .fixed(let title):
            return Self.normalized(title)
        case .hidden:
            return nil
        case .page(let placeholder):
            return override ?? page ?? Self.normalized(placeholder)
        case .fixedThenPage(let title):
            return override ?? page ?? Self.normalized(title)
        }
    }

    private static func normalized(_ title: String?) -> String? {
        guard let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
