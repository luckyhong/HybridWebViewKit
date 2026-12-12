import Foundation

/// What the back button of a web page container should do.
public enum HybridWebBackAction: Sendable, Equatable {
    /// Tell the page; it decides (for example to confirm leaving a form).
    case notifyPage
    /// Go back in the page's own history.
    case goBackInPage
    /// Pop the container from its navigation stack.
    case popViewController
    /// Dismiss the presented container.
    case dismiss
    /// Nothing to go back to.
    case none

    /// Resolves the back action. Precedence: page interception, page history, navigation stack, presentation.
    ///
    /// - Parameters:
    ///   - canGoBackInPage: Whether the web view has history to go back to.
    ///   - isInterceptedByPage: Whether the page asked to handle back itself.
    ///   - canPop: Whether the container is above another view controller in its navigation stack.
    ///   - isPresented: Whether the container (or its navigation controller) is presented modally.
    public static func resolve(
        canGoBackInPage: Bool,
        isInterceptedByPage: Bool,
        canPop: Bool,
        isPresented: Bool
    ) -> Self {
        if isInterceptedByPage { return .notifyPage }
        if canGoBackInPage { return .goBackInPage }
        if canPop { return .popViewController }
        if isPresented { return .dismiss }
        return .none
    }

    /// The action of a close button, which leaves the container regardless of page history.
    public static func resolveClose(canPop: Bool, isPresented: Bool) -> Self {
        if canPop { return .popViewController }
        if isPresented { return .dismiss }
        return .none
    }
}
