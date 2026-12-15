import Combine
import HybridWebViewKit
import UIKit

/// Services shared by all demos: the event store and the local HTTP server.
@MainActor
final class DemoContext {
    let events = DemoEventStore()
    let server = DemoLocalServer()

    private var companions: [UUID: Companion] = [:]

    private struct Companion {
        var objects: [AnyObject]
        var cleanups: [@MainActor () -> Void] = []
        var subscription: AnyCancellable?
    }

    /// The observability sink for a demo's sessions; its events appear in the demo's event log.
    func eventSink(for demo: Demo) -> DemoEventSink {
        DemoEventSink(demo: demo, store: events)
    }

    /// Starts the local server if needed and returns its base URL, such as `http://127.0.0.1:52011`.
    func serverURL() async throws -> URL {
        try await server.start()
        return server.baseURL
    }

    /// Keeps objects alive until `session` closes.
    ///
    /// Sessions hold their host services (route handler, download handler, plugin UI services) weakly,
    /// so that a service can never keep a session alive. An app keeps them in the screen that owns the
    /// session. The demos use the ready-made `HybridWebViewController`, which cannot hold extra objects,
    /// so they tie the objects to the session's lifetime instead. The controller closes its session when
    /// it leaves the navigation stack. `onClose` runs when the session closes.
    func keepAlive(_ objects: [AnyObject], whileOpen session: HybridWebSession, onClose: (@MainActor () -> Void)? = nil) {
        let id = session.id
        companions[id, default: Companion(objects: [])].objects += objects
        if let onClose {
            companions[id]?.cleanups.append(onClose)
        }
        guard companions[id]?.subscription == nil else { return }
        companions[id]?.subscription = session.statePublisher.sink(
            receiveCompletion: { [weak self] _ in
                MainActor.assumeIsolated {
                    let companion = self?.companions.removeValue(forKey: id)
                    companion?.cleanups.forEach { $0() }
                }
            },
            receiveValue: { _ in }
        )
    }
}
