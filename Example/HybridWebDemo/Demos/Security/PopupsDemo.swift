import HybridWebViewKit
import UIKit

extension Demo {
    /// `window.open` and `target="_blank"` as child sessions, presented as sheets.
    static let popups = Demo(
        id: "popups",
        category: .security,
        title: "Popup Windows",
        summary: "window.open as a sheet that reports back and closes itself",
        symbolName: "macwindow.on.rectangle",
        tint: .teal,
        overview: """
        With newWindowBehavior set to .popup, every window a page opens becomes a child session. \
        HybridWebViewController is the default popup presenter and shows each window as a page sheet. A \
        window has no bridge, follows its opener's navigation rules and shares its cookies. The window page \
        stands in for a sign-in window: it reports a result with postMessage and closes itself with \
        window.close(). Both pages are bundled; no account and no third-party page is involved.
        """,
        steps: [
            "Tap window.open(): the window opens as a sheet.",
            "Send a message, then send “approved”: the opener shows each result and the window closes.",
            "Open a blank window: the page sets its address afterwards.",
            "Open the target=\"_blank\" link: the window has no window.opener and cannot report back.",
            "Close a window with the close button or by swiping down. The Event Log shows each popup.",
        ],
        apis: [
            "navigation.newWindowBehavior = .popup",
            "HybridWebPopupPresenting",
            "HybridWebSession.popupPresenter",
            "HybridWebEvent.popup(_:)",
        ],
        sourceFile: "Demos/Security/PopupsDemo.swift",
        article: .securityModel,
        makeViewController: PopupsDemo.make
    )
}

enum PopupsDemo {
    @MainActor
    static func make(context: DemoContext) throws -> UIViewController {
        let virtualHost = try DemoWebContent.virtualHost(
            scheme: "demo-popup",
            host: "pages",
            page: "popups.html",
            extraPages: ["/window.html": "popup-window.html"]
        )
        var configuration = HybridWebSessionConfiguration(
            mode: .browser,
            content: .virtualHost(virtualHost, path: "/index.html"),
            title: .fixed("Popup Windows")
        )
        configuration.applyDemoDefaults(eventSink: context.eventSink(for: .popups))
        // Open each window as a child session instead of loading it in the current view.
        configuration.navigation.newWindowBehavior = .popup

        // The controller becomes the session's popup presenter when its view loads. It shows each window in
        // its own controller as a page sheet, titled with the window's page title or host.
        let controller = try HybridWebViewController(configuration: configuration)
        DemoChrome.install(on: controller, demo: .popups, context: context)
        return controller
    }
}
