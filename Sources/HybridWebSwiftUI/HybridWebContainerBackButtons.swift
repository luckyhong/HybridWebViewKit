import HybridWebUI

/// Which back-related buttons a web container shows, derived from the page and presentation state.
struct HybridWebContainerBackButtons: Equatable {
    /// Whether the container shows its own back button.
    var showsBack: Bool
    /// Whether the container shows a close button next to it.
    var showsClose: Bool
    /// Whether the system back button must be hidden, because the container's own takes over.
    var hidesSystemBackButton: Bool

    /// Resolves the buttons through `HybridWebBackAction`, treating the container as poppable exactly
    /// when it is presented, so that the system back button stays in charge of plain navigation stacks.
    static func resolve(canGoBackInPage: Bool, isInterceptedByPage: Bool, isPresented: Bool) -> Self {
        let action = HybridWebBackAction.resolve(
            canGoBackInPage: canGoBackInPage,
            isInterceptedByPage: isInterceptedByPage,
            canPop: isPresented,
            isPresented: isPresented
        )
        switch action {
        case .goBackInPage, .notifyPage:
            return Self(showsBack: true, showsClose: isPresented, hidesSystemBackButton: true)
        case .popViewController, .dismiss, .none:
            return Self(showsBack: false, showsClose: false, hidesSystemBackButton: false)
        }
    }
}
