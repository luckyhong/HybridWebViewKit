import HybridWebRuntime
import HybridWebUI
import SwiftUI

/// Shows a host-owned session in a `HybridWebViewController` that never closes it.
///
/// SwiftUI creates one controller per view identity. Later updates only refresh the close handler and
/// the color scheme; they never touch the session's lifecycle.
struct HybridWebControllerRepresentable: UIViewControllerRepresentable {
    let session: HybridWebSession
    let navigationBar: HybridWebContainerNavigationBar
    let prepare: (@MainActor (HybridWebViewController) -> Void)?
    /// Called when the page asks to close.
    let closeRequestHandler: @MainActor () -> Void

    func makeUIViewController(context: Context) -> HybridWebViewController {
        let controller = HybridWebViewController(session: session)
        controller.closesSessionOnRemoval = false
        controller.managesNavigationItem = false
        controller.isHostedBySwiftUI = true
        if navigationBar == .automatic {
            // As the UIKit controller does, so that an edge swipe goes back in the page while it has
            // history. Set before `prepare` so that a host can turn it off there.
            session.webView.allowsBackForwardNavigationGestures = true
        }
        apply(to: controller, in: context)
        prepare?(controller)
        return controller
    }

    func updateUIViewController(_ controller: HybridWebViewController, context: Context) {
        apply(to: controller, in: context)
    }

    /// The settings that may change while the controller is shown.
    private func apply(to controller: HybridWebViewController, in context: Context) {
        controller.closeRequestHandler = closeRequestHandler
        // The only source of the controller's appearance (`overrideUserInterfaceStyle` set in `prepare` is
        // overwritten), so that a color scheme set on the SwiftUI subtree reaches the web view's
        // trait-based appearance.
        controller.overrideUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
    }
}
