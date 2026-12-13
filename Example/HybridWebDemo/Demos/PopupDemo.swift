import HybridWebViewKit
import UIKit

/// Popup windows: `window.open` and `target="_blank"` open child sessions, which the ready-made
/// controller presents as sheets.
///
/// Both pages are bundled and served from a virtual host. The window page stands in for a sign-in
/// window: it reports a result to its opener with `postMessage` and closes itself with `window.close()`.
/// No account and no third-party page is involved.
enum PopupDemo {
    @MainActor
    static func makeViewController(eventLog: DemoEventLog) throws -> UIViewController {
        var resources: [String: HybridWebVirtualResource] = [:]
        for (path, name) in [("/index.html", "popup-opener"), ("/window.html", "popup-window")] {
            guard
                let url = Bundle.main.url(forResource: name, withExtension: "html"),
                let page = try? Data(contentsOf: url)
            else {
                throw DemoError.missingResource("\(name).html")
            }
            resources[path] = HybridWebVirtualResource(data: page, mimeType: "text/html", textEncodingName: "utf-8")
        }
        guard let virtualHost = HybridWebVirtualHost(scheme: "demo-popup", host: "pages", resources: resources) else {
            throw DemoError.missingResource("popup-opener.html")
        }

        var configuration = HybridWebSessionConfiguration(
            mode: .browser,
            content: .virtualHost(virtualHost, path: "/index.html"),
            title: .fixed("Popup windows")
        )
        // Open each window as a child session instead of loading it in the current view.
        configuration.navigation.newWindowBehavior = .popup
        configuration.observability = eventLog
        #if DEBUG
        configuration.debug.isInspectable = true
        #endif

        // The controller becomes the session's popup presenter when its view loads. It shows each window
        // in its own controller as a page sheet, titled with the window's page title or host.
        return try HybridWebViewController(configuration: configuration)
    }
}
