import Foundation
import HybridWebCore
import WebKit

extension HybridWebSession {
    /// Business authorization for bridge calls, checked after access rules and before plugins run.
    /// Retained by the session; it must not retain the session. Ignored outside hybrid sessions.
    public var bridgeAuthorizer: (any HybridWebBridgeAuthorizing)? {
        get { bridgeKernel?.hostAuthorizer }
        set { bridgeKernel?.hostAuthorizer = newValue }
    }

    /// Sends an event to the main frame's SDK.
    ///
    /// Only events declared by a plugin reach the page, and only after the main frame completed the
    /// handshake with an origin whose access rules grant the event's namespace. The data travels as
    /// an argument value and is never spliced into script source.
    ///
    /// - Returns: Whether the event was handed to the page.
    @discardableResult
    public func emit(_ event: HybridWebBridgeEvent) -> Bool {
        guard !isClosed else { return false }
        let message = bridgeKernel?.eventMessage(for: event)
        if let bridgeEventObserver {
            bridgeEventObserver(event, message != nil)
            return message != nil
        }
        guard let message else { return false }
        webView.callAsyncJavaScript(
            HybridWebBridgeScript.eventDelivery,
            arguments: ["message": message.text, "origin": message.origin.description],
            in: nil,
            in: .page,
            completionHandler: nil
        )
        return true
    }

    func installBridge() {
        guard let bridgeKernel else { return }
        bridgeKernel.session = self
        bridgeKernel.tracesRequests = configuration.debug.tracesBridgeMessages
        bridgeKernel.record = { [weak self] event in
            self?.record(event)
        }
        webView.configuration.userContentController.addScriptMessageHandler(
            HybridWebBridgeMessageProxy(kernel: bridgeKernel),
            contentWorld: .page,
            name: HybridWebBridgeScript.messageHandlerName
        )
    }

    /// The main frame shows a new document, or its process died: requests of the old document are
    /// cancelled and plugins reset their per-page state.
    package func bridgeDocumentDidChange() {
        bridgeKernel?.mainFrameDidChangeDocument()
        for plugin in bridgePlugins {
            plugin.documentDidChange(in: self)
        }
    }

    /// Injects the SDK into documents of trusted origins only and removes it otherwise.
    ///
    /// Called when a main-frame navigation is allowed and again when its response arrives, so a
    /// redirect to an untrusted origin never receives the SDK. Injection is hygiene; authorization
    /// happens per message against the frame's security origin.
    func prepareBridge(forMainFrameURL url: URL?) {
        guard !isClosed, let bridgeUserScript, case .hybrid(let bridge) = configuration.mode else { return }
        let isTrusted = url.flatMap(HybridWebOrigin.init(url:)).map { bridge.trusts($0, isMainFrame: true) } ?? false
        guard isTrusted != isBridgeUserScriptInstalled else { return }
        let controller = webView.configuration.userContentController
        if isTrusted {
            controller.addUserScript(bridgeUserScript)
        } else {
            // User scripts cannot be removed one by one; keep the internal ones.
            controller.removeAllUserScripts()
            internalUserScripts.forEach(controller.addUserScript)
        }
        isBridgeUserScriptInstalled = isTrusted
    }
}
