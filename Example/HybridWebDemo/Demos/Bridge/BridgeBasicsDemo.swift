import HybridWebViewKit
import UIKit

extension Demo {
    /// Hybrid mode: a bundled page on a virtual host calling a custom plugin.
    static let bridgeBasics = Demo(
        id: "bridge-basics",
        category: .bridge,
        title: "JavaScript Bridge",
        summary: "Typed calls, replies, events and stable error codes",
        symbolName: "arrow.left.arrow.right",
        tint: .indigo,
        overview: """
        Hybrid mode lets pages from trusted origins call native code. This page is bundled with the app and \
        served from the virtual host demo-bridge://playground, which an access rule trusts. A custom plugin \
        written in a few lines of Swift answers typed calls and pushes events to the page. The plugin, in \
        GreetingPlugin.swift, is unit-tested with HybridWebBridgeTestHarness in the Example's HybridWebDemoTests.
        """,
        steps: [
            "Wait for the green status: the page completed the handshake.",
            "Say hello: the page sends a name and receives a typed reply.",
            "Start the countdown: native code pushes an event every second.",
            "Try the failures: every error has a stable code, and internal details never reach the page.",
        ],
        apis: [
            "HybridWebSessionConfiguration(mode: .hybrid(_:), content: .virtualHost(_:path:))",
            "HybridWebBridgeAccessRule",
            "HybridWebBridgePlugin",
            "HybridWebBridgeMethod.typed(_:_:)",
            "HybridWebSession.emit(_:)",
            "HybridWebBridgeError",
            "HybridWeb.ready() / call() / on()",
            "HybridWebBridgeTestHarness (in the tests)",
        ],
        sourceFile: "Demos/Bridge/BridgeBasicsDemo.swift",
        article: .writingPlugins,
        relatedArticles: [.testingPlugins],
        makeViewController: BridgeBasicsDemo.make
    )
}

enum BridgeBasicsDemo {
    @MainActor
    static func make(context: DemoContext) throws -> UIViewController {
        let virtualHost = try DemoWebContent.virtualHost(scheme: "demo-bridge", host: "playground", page: "bridge.html")
        guard let origin = virtualHost.origin else { throw DemoError.missingResource("bridge.html") }
        // Trust exactly this origin, and only for the `greeting` namespace.
        let bridge = HybridWebBridgeConfiguration(accessRules: [
            HybridWebBridgeAccessRule(origin: .exact(origin), methods: .namespaces(["greeting"])),
        ])
        var configuration = HybridWebSessionConfiguration(
            mode: .hybrid(bridge),
            content: .virtualHost(virtualHost, path: "/index.html"),
            title: .fixed("JavaScript Bridge")
        )
        configuration.applyDemoDefaults(eventSink: context.eventSink(for: .bridgeBasics))
        // Report every completed call to the event log (method names and error codes only).
        configuration.debug.tracesBridgeMessages = true

        let session = try HybridWebSession(configuration: configuration, plugins: [GreetingPlugin()])
        let controller = HybridWebViewController(session: session)
        DemoChrome.install(on: controller, demo: .bridgeBasics, context: context)
        return controller
    }
}
