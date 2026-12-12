import UIKit

/// How a ``HybridWebView`` sizes itself.
public enum HybridWebLayoutMode: Sendable, Equatable {
    /// The view takes whatever size its container gives it and the page scrolls inside.
    case fill
    /// The view's intrinsic height follows the document's height and page scrolling is off, so the
    /// view can sit inside a scroll view or a self-sizing cell.
    case selfSizing(HybridWebHeightMeasurement)
}

/// How a self-sizing view measures the document.
public enum HybridWebHeightMeasurement: Sendable, Equatable {
    /// Observes the web view's scroll view content size. Cheapest; may lag behind late layout changes.
    case contentSize
    /// Reads `document.documentElement.scrollHeight` whenever a load finishes. For static documents.
    case documentHeightAfterLoad
    /// Observes the document with `ResizeObserver`, which also catches images and fonts that load
    /// later. Recommended for rich text.
    case resizeObserver
}

/// Scrolling of the page inside a ``HybridWebLayoutMode/fill`` view.
public enum HybridWebScrollBehavior: Sendable, Equatable {
    /// Normal scrolling; `bounces` controls the rubber-band effect.
    case scrollable(bounces: Bool)
    /// No scrolling at all.
    case disabled
}
