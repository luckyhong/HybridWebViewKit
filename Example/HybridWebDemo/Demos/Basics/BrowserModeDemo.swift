import HybridWebViewKit
import UIKit

extension Demo {
    /// Browser mode: ordinary web pages without a bridge, in the ready-made controller.
    static let browserMode = Demo(
        id: "browser",
        category: .basics,
        title: "Browser Mode",
        summary: "Pages you don't control, with toolbar, progress and title",
        symbolName: "safari",
        tint: .blue,
        overview: """
        Browser mode shows web pages you do not control. There is no bridge, page scripts run, and every \
        navigation passes the built-in safety rules. HybridWebViewController adds a progress bar, a toolbar, \
        the page title, a retry view and back navigation through the page's history.
        """,
        steps: [
            "Open the article and go back with the toolbar or the back button.",
            "Open the slow page and watch the progress bar.",
            "Tap the email and phone links: allowed external schemes go to the system.",
            "Tap the unknown scheme: it is blocked by a built-in rule.",
            "Check the user agent: the app name is appended, not replacing Safari's.",
        ],
        apis: [
            "HybridWebSessionConfiguration.browser(_:title:)",
            "HybridWebViewController.showsToolbar",
            "HybridWebTitlePolicy.fixedThenPage(_:)",
            "HybridWebUserAgentPolicy.appendingApplicationName(_:)",
            "navigation.allowedExternalSchemes",
            "navigation.insecureHTTP = .allowedHosts(_:)",
            "interaction.allowsFindInteraction",
        ],
        sourceFile: "Demos/Basics/BrowserModeDemo.swift",
        article: .sessionModes,
        usesNetwork: true,
        makeViewController: BrowserModeDemo.make
    )
}

enum BrowserModeDemo {
    @MainActor
    static func make(context: DemoContext) async throws -> UIViewController {
        let server = context.server
        server.route("/browser/") { request in
            .page("browser.html", values: ["USER_AGENT": request.header("User-Agent") ?? "-"])
        }
        server.route("/browser/article") { _ in .page("browser-article.html") }
        server.route("/browser/slow") { _ in
            var response = DemoHTTPResponse.page("browser-article.html")
            response.delay = 2
            return response
        }

        let url = try await context.serverURL().appendingPathComponent("browser/")
        var configuration = HybridWebSessionConfiguration.browser(url, title: .fixedThenPage("Browser"))
        configuration.applyDemoDefaults(eventSink: context.eventSink(for: .browserMode))
        // Append to WebKit's user agent instead of replacing it, so pages still see Safari.
        configuration.userAgent = .appendingApplicationName("HybridWebDemo/1.0")
        // Hand `mailto:` and `tel:` links to the system; other custom schemes stay blocked.
        configuration.navigation.allowedExternalSchemes = ["mailto", "tel"]
        // Plain HTTP is blocked by default. Allow it only for the demo server on this device.
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        // Long-press text and choose Find, or use a hardware keyboard's Command-F (iOS 16 and later).
        configuration.interaction.allowsFindInteraction = true

        let controller = try HybridWebViewController(configuration: configuration)
        controller.showsToolbar = true
        DemoChrome.install(on: controller, demo: .browserMode, context: context)
        return controller
    }
}
