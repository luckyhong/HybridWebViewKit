import HybridWebViewKit
import os

/// Prints diagnostic events to the console and forwards them to an optional observer.
///
/// URLs in events are already redacted by the package, so the log never contains query strings.
@MainActor
final class DemoEventLog: HybridWebObservabilitySink {
    var onRecord: ((HybridWebEventRecord) -> Void)?

    private let logger = Logger(subsystem: "HybridWebDemo", category: "web")

    func record(_ record: HybridWebEventRecord) {
        logger.debug("\(record.mode.rawValue, privacy: .public) \(Self.describe(record.event), privacy: .public)")
        onRecord?(record)
    }

    static func describe(_ event: HybridWebEvent) -> String {
        switch event {
        case .loadStarted(let url):
            "load started \(url)"
        case .navigationDecided(let url, let isMainFrame, let decision, let rule):
            "\(isMainFrame ? "main" : "sub") frame \(url): \(decision) by \(rule)"
        case .loadFinished(let url, let duration):
            "load finished \(url) in \(String(format: "%.2f", duration))s"
        case .loadFailed(let url, let error):
            "load failed \(url): \(error)"
        case .contentProcessTerminated(let url, let willReload):
            "content process terminated \(url), reload: \(willReload)"
        case .bridgeAvailabilityChanged(let origin, let isAvailable, _):
            "bridge \(isAvailable ? "available" : "unavailable") for \(origin ?? "-")"
        case .bridgeRequestCompleted(let method, _, let errorCode):
            "bridge \(method) -> \(errorCode.map(\.rawValue) ?? "ok")"
        case .bridgeMessageRejected(_, let method, let errorCode):
            "bridge rejected \(method ?? "-"): \(errorCode.rawValue)"
        case .download(let url, let phase):
            "download \(phase.rawValue) \(url)"
        case .publicKeyPinMismatch(let host, let reason):
            "public key pin mismatch for \(host): \(reason)"
        case .cookieSyncRejected(let name, let domain):
            "cookie \(name) for \(domain) not stored by the other side"
        case .popup(let event):
            "popup \(event)"
        case .externalAuthentication(let event):
            "external authentication \(event)"
        case .sessionClosed:
            "session closed"
        }
    }
}
