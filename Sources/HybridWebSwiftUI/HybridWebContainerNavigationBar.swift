import Foundation

/// Whether a web container manages the navigation bar of its hosting controller.
public enum HybridWebContainerNavigationBar: Sendable, Equatable {
    /// The container shows the page title, and the back and close buttons when the page needs them.
    case automatic
    /// The container leaves the navigation bar to the host.
    case none
}
