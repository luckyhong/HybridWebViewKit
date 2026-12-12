import Foundation
import HybridWebCore
import WebKit

/// Forwards script messages without retaining the receiver.
///
/// `WKUserContentController` retains its message handlers strongly; registering a session or view
/// directly would keep it alive for as long as the web view exists.
@MainActor
final class HybridWebScriptMessageProxy: NSObject, WKScriptMessageHandler {
    private let onMessage: @MainActor (WKScriptMessage) -> Void

    init(onMessage: @escaping @MainActor (WKScriptMessage) -> Void) {
        self.onMessage = onMessage
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        onMessage(message)
    }
}

extension HybridWebSession {
    /// Installs a script in the package's internal content world, isolated from page scripts.
    ///
    /// Internal scripts run even in local documents whose page scripts are disabled.
    package func addInternalUserScript(
        _ source: String,
        injectionTime: WKUserScriptInjectionTime = .atDocumentEnd,
        forMainFrameOnly: Bool = true
    ) {
        guard !isClosed else { return }
        let script = WKUserScript(
            source: source,
            injectionTime: injectionTime,
            forMainFrameOnly: forMainFrameOnly,
            in: HybridWebWebViewFactory.internalContentWorld
        )
        internalUserScripts.append(script)
        webView.configuration.userContentController.addUserScript(script)
    }

    /// Receives `webkit.messageHandlers.<name>.postMessage(...)` calls made by internal scripts.
    ///
    /// The handler is called on the main actor with the message body as JSON; non-JSON bodies are
    /// dropped. Handlers are removed when the session closes.
    package func addInternalMessageHandler(
        name: String,
        _ handler: @escaping @MainActor (HybridWebJSONValue) -> Void
    ) {
        guard !isClosed else { return }
        let proxy = HybridWebScriptMessageProxy { message in
            guard let body = try? HybridWebJSONValue(foundationObject: message.body, maxDepth: 8) else { return }
            handler(body)
        }
        let controller = webView.configuration.userContentController
        controller.removeScriptMessageHandler(forName: name, contentWorld: HybridWebWebViewFactory.internalContentWorld)
        controller.add(proxy, contentWorld: HybridWebWebViewFactory.internalContentWorld, name: name)
    }

    /// Evaluates script in the internal content world and returns its JSON result.
    package func evaluateInternalScript(_ source: String) async throws -> HybridWebJSONValue {
        try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(source, in: nil, in: HybridWebWebViewFactory.internalContentWorld) { result in
                switch result {
                case .success(let value):
                    let json = try? HybridWebJSONValue(foundationObject: value, maxDepth: 8)
                    continuation.resume(returning: json ?? .null)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
