import Foundation
import HybridWebCore
import WebKit

/// Receives bridge messages from every frame in the page content world and answers each through
/// WebKit's reply handler. Holds the kernel weakly: `WKUserContentController` retains its handlers.
@MainActor
final class HybridWebBridgeMessageProxy: NSObject, WKScriptMessageHandlerWithReply {
    weak var kernel: HybridWebBridgeKernel?

    init(kernel: HybridWebBridgeKernel) {
        self.kernel = kernel
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
    ) {
        guard let kernel else {
            replyHandler(nil, "Bridge unavailable")
            return
        }
        // Authorization relies on WebKit's view of the frame only; nothing in the body can change it.
        let frame = HybridWebBridgeFrame(
            origin: HybridWebOrigin(message.frameInfo.securityOrigin),
            isMainFrame: message.frameInfo.isMainFrame
        )
        kernel.receive(message.body, from: frame) { text in
            replyHandler(text, nil)
        }
    }
}

/// The JavaScript side of the bridge: the SDK bundled as a resource and the event delivery script.
enum HybridWebBridgeScript {
    /// `window.webkit.messageHandlers.<name>` used by the SDK.
    static let messageHandlerName = "hybridWebBridge"

    /// Placeholder in the SDK replaced with native options; harmless when the SDK is used stand-alone.
    private static let optionsMarker = "/*@HYBRIDWEB_OPTIONS@*/{}"

    /// The bundled SDK, or `nil` when the resource is missing from the build.
    private static let sdkSource: String? = Bundle.module
        .url(forResource: "hybridweb-bridge.min", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    /// The SDK with this configuration's timeouts, or `nil` when the resource is missing.
    static func sdk(for configuration: HybridWebBridgeConfiguration) -> String? {
        guard let source = sdkSource, source.contains(optionsMarker) else {
            assertionFailure("hybridweb-bridge.min.js is missing from the HybridWebRuntime resources")
            return nil
        }
        // The SDK waits a little longer than the native timeout so the native answer normally wins.
        let options: HybridWebJSONValue = [
            "handshakeTimeout": .number(configuration.handshakeTimeout * 1000),
            "callTimeout": .number((configuration.limits.requestTimeout + 5) * 1000),
        ]
        return source.replacingOccurrences(of: optionsMarker, with: options.jsonString())
    }

    /// Hands an event to the SDK. Arguments are passed as values, never spliced into the source.
    ///
    /// The origin check covers a main-frame navigation that committed in the web process but not
    /// yet in the app; `location` cannot be redefined by page scripts.
    static let eventDelivery = """
    if (location.protocol + '//' + location.host === origin
        && typeof window.__hybridWebBridgeReceive === 'function') {
      window.__hybridWebBridgeReceive(message);
    }
    """
}
