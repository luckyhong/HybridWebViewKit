import HybridWebViewKit
import UIKit

/// Browser mode: an ordinary remote page with no bridge, shown in the ready-made controller.
enum BrowserDemo {
    @MainActor
    static func makeViewController(eventLog: DemoEventLog) throws -> UIViewController {
        var configuration = HybridWebSessionConfiguration.browser(
            URL(string: "https://www.swift.org")!,
            title: .fixedThenPage("Browser")
        )
        // Append to WebKit's user agent instead of replacing it, so pages still see a normal Safari.
        configuration.userAgent = .appendingApplicationName("HybridWebDemo/1.0")
        // Hand `mailto:` and `tel:` links to the system; other custom schemes stay blocked.
        configuration.navigation.allowedExternalSchemes = ["mailto", "tel"]
        configuration.observability = eventLog
        #if DEBUG
        configuration.debug.isInspectable = true
        #endif

        let controller = try HybridWebViewController(configuration: configuration)
        controller.showsToolbar = true
        return controller
    }
}
