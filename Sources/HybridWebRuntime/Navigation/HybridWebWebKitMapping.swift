import HybridWebCore
import WebKit

extension HybridWebNavigationKind {
    init(_ type: WKNavigationType) {
        switch type {
        case .linkActivated: self = .linkActivated
        case .formSubmitted: self = .formSubmitted
        case .backForward: self = .backForward
        case .reload: self = .reload
        case .formResubmitted: self = .formResubmitted
        case .other: self = .other
        @unknown default: self = .other
        }
    }
}

extension HybridWebOrigin {
    /// The origin WebKit attributes to a frame. `nil` for opaque origins (empty host).
    @MainActor
    init?(_ securityOrigin: WKSecurityOrigin) {
        self.init(scheme: securityOrigin.protocol, host: securityOrigin.host, port: securityOrigin.port)
    }
}

extension WKNavigationAction {
    /// Whether the action targets the top-level document. Actions without a target frame open a new window.
    var targetsMainFrame: Bool {
        targetFrame?.isMainFrame ?? true
    }
}
