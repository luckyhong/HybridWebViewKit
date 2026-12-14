import UIKit

extension Demo {
    /// The diagnostic events of every demo, as recorded by their observability sinks.
    static let eventLog = Demo(
        id: "event-log",
        category: .diagnostics,
        title: "Event Log",
        summary: "Diagnostic events of every session, with redacted URLs",
        symbolName: "waveform.path.ecg",
        tint: .gray,
        overview: """
        Every session reports what happens to an observability sink: loads, navigation decisions and the \
        rule behind each, bridge availability, rejected messages, completed calls, downloads, pin \
        mismatches, cookie sync problems, popup windows, sign-in hand-offs and closing. URLs are redacted before they leave the package. This \
        app keeps the events in memory; an app would forward them to its logging or analytics.
        """,
        steps: [
            "Use a few demos, then come back here.",
            "Switch between one demo and all demos in a demo's own event log.",
            "Share the log as text, or clear it.",
        ],
        apis: [
            "HybridWebObservabilitySink",
            "HybridWebEventRecord",
            "HybridWebEvent",
            "HybridWebPopupEvent / HybridWebExternalAuthenticationEvent",
            "HybridWebRedactedURL",
            "HybridWebDebugOptions.tracesBridgeMessages",
        ],
        sourceFile: "Demos/Diagnostics/EventLogDemo.swift",
        article: .securityModel,
        makeViewController: { context in
            let controller = EventLogViewController(store: context.events, demo: nil)
            controller.navigationItem.title = "Event Log"
            return controller
        }
    )
}
