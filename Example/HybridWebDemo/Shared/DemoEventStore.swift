import Combine
import HybridWebViewKit
import os
import UIKit

/// Keeps the diagnostic events of all demos in memory for the event log screens.
@MainActor
final class DemoEventStore {
    struct Entry: Identifiable {
        let id: Int
        let demoID: String
        let demoTitle: String
        let record: HybridWebEventRecord
    }

    /// Newest last. Older entries are dropped beyond ``capacity``.
    private(set) var entries: [Entry] = []
    let capacity = 500
    /// Sends after every change.
    let changes = PassthroughSubject<Void, Never>()

    private var nextID = 0

    func append(_ record: HybridWebEventRecord, demo: Demo) {
        nextID += 1
        entries.append(Entry(id: nextID, demoID: demo.id, demoTitle: demo.title, record: record))
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
        changes.send()
    }

    func entries(forDemoID demoID: String?) -> [Entry] {
        guard let demoID else { return entries }
        return entries.filter { $0.demoID == demoID }
    }

    func removeAll(forDemoID demoID: String?) {
        if let demoID {
            entries.removeAll { $0.demoID == demoID }
        } else {
            entries.removeAll()
        }
        changes.send()
    }
}

/// The observability sink of one demo's sessions.
///
/// Every session reports to the sink in its configuration. URLs in events are already redacted by the
/// package, so the log never contains query strings or fragments.
@MainActor
final class DemoEventSink: HybridWebObservabilitySink {
    /// Called for each record after it is stored, for demos that show events on screen.
    var onRecord: ((HybridWebEventRecord) -> Void)?

    private let demo: Demo
    private weak var store: DemoEventStore?
    private let logger = Logger(subsystem: "HybridWebDemo", category: "web")

    init(demo: Demo, store: DemoEventStore) {
        self.demo = demo
        self.store = store
    }

    func record(_ record: HybridWebEventRecord) {
        let text = DemoEventFormatter(event: record.event)
        logger.debug("\(record.mode.rawValue, privacy: .public) \(text.title, privacy: .public): \(text.detail, privacy: .public)")
        store?.append(record, demo: demo)
        onRecord?(record)
    }
}

/// Human-readable text and styling for an event.
struct DemoEventFormatter {
    enum Tone {
        case neutral, success, warning, failure
    }

    let title: String
    let detail: String
    let symbolName: String
    let tone: Tone

    // One case per event keeps the formatter exhaustive: a new event in the package fails to compile here.
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    init(event: HybridWebEvent) {
        switch event {
        case .loadStarted(let url):
            (title, detail, symbolName, tone) = ("Load started", "\(url)", "arrow.down.doc", .neutral)
        case .navigationDecided(let url, let isMainFrame, let decision, let rule):
            let frame = isMainFrame ? "Main frame" : "Subframe"
            let tone: Tone = decision == .allow ? .neutral : (decision == .cancel ? .warning : .success)
            (title, detail, symbolName, self.tone) = (
                "\(frame): \(decision.rawValue)",
                "\(url)\nRule: \(Self.describe(rule))",
                "signpost.right",
                tone
            )
        case .loadFinished(let url, let duration):
            (title, detail, symbolName, tone) = (
                "Load finished",
                "\(url) in \(String(format: "%.2f", duration)) s",
                "checkmark.circle",
                .success
            )
        case .loadFailed(let url, let error):
            (title, detail, symbolName, tone) = ("Load failed", "\(url)\n\(error)", "xmark.octagon", .failure)
        case .contentProcessTerminated(let url, let willReload):
            (title, detail, symbolName, tone) = (
                "Content process terminated",
                "\(url)\nReloads automatically: \(willReload ? "yes" : "no")",
                "bolt.horizontal.circle",
                .failure
            )
        case .bridgeAvailabilityChanged(let origin, let isAvailable, let version):
            (title, detail, symbolName, tone) = (
                isAvailable ? "Bridge available" : "Bridge unavailable",
                "\(origin ?? "No origin")\(version.map { "\nProtocol \($0)" } ?? "")",
                "link",
                isAvailable ? .success : .neutral
            )
        case .bridgeRequestCompleted(let method, let duration, let errorCode):
            (title, detail, symbolName, tone) = (
                "Bridge call \(method)",
                "\(errorCode.map { "Failed: \($0.rawValue)" } ?? "Succeeded") in \(Int(duration * 1000)) ms",
                "arrow.left.arrow.right",
                errorCode == nil ? .success : .warning
            )
        case .bridgeMessageRejected(let origin, let method, let errorCode):
            (title, detail, symbolName, tone) = (
                "Bridge message rejected",
                "\(method ?? "Unknown method") from \(origin ?? "unknown origin")\nCode: \(errorCode.rawValue)",
                "hand.raised",
                .failure
            )
        case .download(let url, let phase):
            let tone: Tone = switch phase {
            case .started: .neutral
            case .finished: .success
            case .failed: .failure
            case .cancelled: .warning
            }
            (title, detail, symbolName, self.tone) = ("Download \(phase.rawValue)", "\(url)", "arrow.down.circle", tone)
        case .publicKeyPinMismatch(let host, let reason):
            (title, detail, symbolName, tone) = ("Public key pin mismatch", "\(host)\nReason: \(reason)", "pin.slash", .failure)
        case .cookieSyncRejected(let name, let domain):
            (title, detail, symbolName, tone) = (
                "Cookie not synchronized",
                "\(name) for \(domain) was not stored by the other side",
                "exclamationmark.arrow.triangle.2.circlepath",
                .warning
            )
        case .popup(let event):
            (title, detail, tone) = Self.describe(event)
            symbolName = "macwindow.on.rectangle"
        case .externalAuthentication(let event):
            (title, detail, tone) = Self.describe(event)
            symbolName = "person.badge.key"
        case .sessionClosed:
            (title, detail, symbolName, tone) = ("Session closed", "", "xmark.circle", .neutral)
        }
    }

    private static func describe(_ event: HybridWebPopupEvent) -> (String, String, Tone) {
        switch event {
        case .opened:
            ("Popup opened", "A child session was handed to the popup presenter", .success)
        case .fellBackToCurrentView:
            ("Popup loaded in place", "No child session could be shown, so the request loaded in this view", .warning)
        case .closedBeforeFirstNavigation:
            ("Popup closed early", "The window closed before its first navigation finished", .neutral)
        }
    }

    private static func describe(_ event: HybridWebExternalAuthenticationEvent) -> (String, String, Tone) {
        switch event {
        case .started:
            ("Sign-in handed off", "The system authentication session started", .neutral)
        case .busy:
            ("Sign-in not started", "Another sign-in was already running", .warning)
        case .callbackReceived:
            ("Sign-in callback received", "The provider redirected to the callback (URL not recorded)", .success)
        case .callbackDropped:
            ("Sign-in callback not loaded", "The default handling does not load this callback", .warning)
        case .cancelled:
            ("Sign-in cancelled", "The person closed the system sheet", .warning)
        case .failed:
            ("Sign-in failed", "The system authentication session failed or could not start", .failure)
        }
    }

    static func describe(_ rule: HybridWebNavigationRule) -> String {
        switch rule {
        case .hostPolicy(let index): "host policy #\(index)"
        default: "\(rule)"
        }
    }

    var color: UIColor {
        switch tone {
        case .neutral: .systemGray
        case .success: .systemGreen
        case .warning: .systemOrange
        case .failure: .systemRed
        }
    }
}
