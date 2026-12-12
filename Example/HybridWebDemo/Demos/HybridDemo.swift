import HybridWebCapabilities
import HybridWebViewKit
import UIKit

/// Hybrid mode: a bundled page served from a virtual host, calling built-in and custom plugins.
///
/// The virtual host gives the page a stable origin (`demo-app://playground`) that an access rule can
/// trust. The rule grants a few namespaces only, so the page's `clipboard.readText` call is refused with
/// `not_authorized` even though the plugin exists.
@MainActor
final class HybridDemo {
    static let scheme = "demo-app"
    static let host = "playground"

    private let plugins = HybridWebStandardPlugins(store: HybridWebUserDefaultsStore(keyPrefix: "HybridWebDemo."))
    private let greeting = GreetingPlugin()

    func makeViewController(eventLog: DemoEventLog) throws -> UIViewController {
        guard
            let pageURL = Bundle.main.url(forResource: "hybrid", withExtension: "html"),
            let page = try? Data(contentsOf: pageURL),
            let virtualHost = HybridWebVirtualHost(
                scheme: Self.scheme,
                host: Self.host,
                resources: ["/index.html": HybridWebVirtualResource(data: page, mimeType: "text/html", textEncodingName: "utf-8")]
            ),
            let origin = virtualHost.origin
        else {
            throw DemoError.missingResource("hybrid.html")
        }

        let bridge = HybridWebBridgeConfiguration(accessRules: [
            HybridWebBridgeAccessRule(
                origin: .exact(origin),
                methods: .namespaces(["app", "navigation", "ui", "share", "haptics", "storage", "greeting"])
            ),
        ])
        var configuration = HybridWebSessionConfiguration(
            mode: .hybrid(bridge),
            content: .virtualHost(virtualHost, path: "/index.html"),
            title: .fixedThenPage("Hybrid page")
        )
        configuration.observability = eventLog
        #if DEBUG
        configuration.debug.isInspectable = true
        configuration.debug.tracesBridgeMessages = true
        #endif

        let session = try HybridWebSession(configuration: configuration, plugins: plugins.all + [greeting])
        let controller = HybridWebViewController(session: session)
        // Toasts, alerts, the share sheet and page-defined navigation bar buttons use UIKit.
        plugins.useSystemUI(in: controller)
        return controller
    }
}

/// A custom plugin: one typed method and one event.
///
/// Page side:
/// ```js
/// const { text, count } = await HybridWeb.call('greeting.hello', { name: 'Ada' });
/// HybridWeb.on('greeting.changed', ({ count }) => { ... });
/// ```
@MainActor
final class GreetingPlugin: HybridWebBridgePlugin {
    private struct Request: Decodable {
        var name: String
    }

    private struct Reply: Encodable {
        var text: String
        var count: Int
    }

    let namespace = "greeting"
    let events = ["changed"]

    /// Held weakly: plugins must never retain their session.
    private weak var session: HybridWebSession?
    private var count = 0

    var methods: [HybridWebBridgeMethod] {
        [
            .typed("hello") { [weak self] (request: Request, _) -> Reply in
                let name = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else {
                    throw HybridWebBridgeError(.invalidParams, message: "Parameter 'name' is empty")
                }
                guard let self else { throw CancellationError() }
                count += 1
                session?.emit(HybridWebBridgeEvent(namespace: namespace, name: "changed", data: ["count": .number(Double(count))]))
                return Reply(text: "Hello, \(name)!", count: count)
            },
        ]
    }

    func didAttach(to session: HybridWebSession) {
        self.session = session
    }

    func documentDidChange(in session: HybridWebSession) {
        count = 0
    }

    func didDetach(from session: HybridWebSession) {
        self.session = nil
    }
}

enum DemoError: Error, CustomStringConvertible {
    case missingResource(String)

    var description: String {
        switch self {
        case .missingResource(let name): "The app bundle has no \(name)."
        }
    }
}
