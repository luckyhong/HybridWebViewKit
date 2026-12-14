import HybridWebCapabilities
import HybridWebViewKit
import UIKit

extension Demo {
    /// The built-in plugins of `HybridWebCapabilities`.
    static let standardPlugins = Demo(
        id: "standard-plugins",
        category: .bridge,
        title: "Standard Plugins",
        summary: "App info, dialogs, navigation bar, share, storage and more",
        symbolName: "puzzlepiece.extension",
        tint: .purple,
        overview: """
        HybridWebCapabilities ships plugins for what most hybrid pages need: app information, toasts and \
        dialogs, navigation bar buttons, haptics, sharing, the clipboard, network status, storage, routing, \
        image picking, code scanning and downloads. Each UI service is a protocol with a UIKit default, so \
        an app can swap in its own components.
        """,
        steps: [
            "Show a toast, an alert and an action sheet.",
            "Add navigation bar buttons from the page and tap them.",
            "Turn on back interception, then tap the back button.",
            "Store a value, read it back, and list the keys.",
            "Pick photos, scan a code with the demo scanner, and download a PDF.",
        ],
        apis: [
            "HybridWebStandardPlugins(store:)",
            "HybridWebStandardPlugins.useSystemUI(in:)",
            "HybridWebUserDefaultsStore",
            "HybridWebNavigationBarHosting",
            "HybridWebScannerPlugin + HybridWebCodeScanning",
            "HybridWebRouteHandling",
            "HybridWebDownloadPolicy",
        ],
        sourceFile: "Demos/Bridge/StandardPluginsDemo.swift",
        article: .writingPlugins,
        makeViewController: StandardPluginsDemo.make
    )
}

enum StandardPluginsDemo {
    @MainActor
    static func make(context: DemoContext) async throws -> UIViewController {
        // The page downloads a PDF from the local server through `file.download`.
        DownloadsDemo.registerFiles(on: context.server)
        let pdfURL = try await context.serverURL().appendingPathComponent("files/guide.pdf")

        let virtualHost = try DemoWebContent.virtualHost(
            scheme: "demo-plugins",
            host: "capabilities",
            page: "plugins.html",
            values: ["PDF_URL": pdfURL.absoluteString]
        )
        guard let origin = virtualHost.origin else { throw DemoError.missingResource("plugins.html") }
        let plugins = HybridWebStandardPlugins(store: HybridWebUserDefaultsStore(keyPrefix: "HybridWebDemo."))
        let scanner = DemoCodeScanner()
        let scannerPlugin = HybridWebScannerPlugin(scanner: scanner)

        let bridge = HybridWebBridgeConfiguration(accessRules: [
            HybridWebBridgeAccessRule(
                origin: .exact(origin),
                methods: .namespaces([
                    "app", "ui", "navigation", "haptics", "share", "clipboard", "network",
                    "storage", "router", "media", "file", "scanner",
                ])
            ),
        ])
        var configuration = HybridWebSessionConfiguration(
            mode: .hybrid(bridge),
            content: .virtualHost(virtualHost, path: "/index.html"),
            title: .fixedThenPage("Standard Plugins")
        )
        configuration.applyDemoDefaults(eventSink: context.eventSink(for: .standardPlugins))
        configuration.debug.tracesBridgeMessages = true
        configuration.navigation.allowedExternalSchemes = ["mailto"]
        // `file.download` follows the session's download and plain-HTTP rules.
        configuration.downloads = HybridWebDownloadPolicy(isEnabled: true, maxBytes: 5 * 1_024 * 1_024)
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])

        let session = try HybridWebSession(configuration: configuration, plugins: plugins.all + [scannerPlugin])
        let controller = HybridWebViewController(session: session)
        // Toasts, dialogs, the share sheet and the photo picker present from the controller.
        plugins.useSystemUI(in: controller)
        DemoChrome.install(on: controller, demo: .standardPlugins, context: context)
        // Keep the About and Event Log buttons next to the page's own buttons.
        let barHost = DemoNavigationBarHost(controller: controller, fixedItems: controller.navigationItem.rightBarButtonItems ?? [])
        plugins.navigation.host = barHost
        scanner.presenter = controller
        let routeHandler = DemoRouteHandler(presenter: controller)
        session.routeHandler = routeHandler
        context.keepAlive([plugins, scanner, barHost, routeHandler], whileOpen: session)
        return controller
    }
}

/// A stand-in for a camera-based scanner: asks for the code's text in an alert.
///
/// Apps provide their own `HybridWebCodeScanning`, for example with VisionKit's `DataScannerViewController`.
@MainActor
final class DemoCodeScanner: HybridWebCodeScanning {
    weak var presenter: UIViewController?

    func scanCode() async throws -> String? {
        // `nil` means "cancelled": answer that when the prompt cannot be shown, instead of never answering.
        guard let presenter = DemoChrome.promptPresenter(from: presenter) else { return nil }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(
                title: "Simulated Scanner",
                message: "An app would show its camera scanner here. Enter the text of a code.",
                preferredStyle: .alert
            )
            alert.addTextField { field in
                field.text = "https://example.com/ticket/42"
                field.clearButtonMode = .whileEditing
            }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in continuation.resume(returning: nil) })
            alert.addAction(UIAlertAction(title: "Scan", style: .default) { [weak alert] _ in
                continuation.resume(returning: alert?.textFields?.first?.text)
            })
            presenter.present(alert, animated: true)
        }
    }
}
