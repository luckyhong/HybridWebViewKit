import Foundation
import HybridWebCore
import HybridWebRuntime

/// A small plugin written the way a host would write one, used to exercise the harness.
@MainActor
final class GreetingPlugin: HybridWebBridgePlugin {
    struct Params: Decodable {
        var name: String
    }

    struct Reply: Codable, Equatable {
        var text: String
    }

    let namespace = "greeting"
    /// Methods whose handler ran, in order.
    private(set) var calledMethods: [String] = []
    private(set) weak var attachedSession: HybridWebSession?
    private(set) var detachCount = 0

    var methods: [HybridWebBridgeMethod] {
        [
            .typed("hello") { [weak self] (params: Params, _) -> Reply in
                self?.calledMethods.append("hello")
                return Reply(text: "Hello, \(params.name)")
            },
            .raw("echo") { [weak self] call in
                self?.calledMethods.append("echo")
                return call.params
            },
            .typed("big") { [weak self] _ -> String in
                self?.calledMethods.append("big")
                return String(repeating: "x", count: 2048)
            },
            .raw("stall") { [weak self] _ in
                self?.calledMethods.append("stall")
                try await Task.sleep(nanoseconds: 60_000_000_000)
                return .null
            },
        ]
    }

    func didAttach(to session: HybridWebSession) {
        attachedSession = session
    }

    func didDetach(from session: HybridWebSession) {
        detachCount += 1
    }
}

/// A second namespace that the access rules of some tests do not grant.
@MainActor
final class VaultPlugin: HybridWebBridgePlugin {
    let namespace = "vault"
    let events = ["opened"]
    private(set) var readCount = 0

    var methods: [HybridWebBridgeMethod] {
        [
            .typed("read") { [weak self] _ -> String in
                self?.readCount += 1
                return "secret"
            },
        ]
    }
}

/// Approves or rejects every call, like a host's business authorization.
@MainActor
final class FixedAuthorizer: HybridWebBridgeAuthorizing {
    let allows: Bool

    init(allows: Bool) {
        self.allows = allows
    }

    func shouldAllow(_ call: HybridWebBridgeCall) async -> Bool {
        allows
    }
}

/// Emits events the way plugins do: during a call, and some time after it.
@MainActor
final class DemoPlugin: HybridWebBridgePlugin {
    let namespace = "demo"
    let events = ["changed", "later"]
    private(set) weak var attachedSession: HybridWebSession?
    private(set) var documentChangeCount = 0
    private(set) var detachCount = 0

    var methods: [HybridWebBridgeMethod] {
        [
            .raw("bump") { [weak self] call in
                self?.attachedSession?.emit(HybridWebBridgeEvent(namespace: "demo", name: "changed", data: call.params))
                return .null
            },
            .raw("soon") { [weak self] _ in
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    self?.attachedSession?.emit(HybridWebBridgeEvent(namespace: "demo", name: "later", data: "ready"))
                }
                return .null
            },
            .raw("stall") { _ in
                try await Task.sleep(nanoseconds: 60_000_000_000)
                return .null
            },
        ]
    }

    func didAttach(to session: HybridWebSession) {
        attachedSession = session
    }

    func documentDidChange(in session: HybridWebSession) {
        documentChangeCount += 1
    }

    func didDetach(from session: HybridWebSession) {
        detachCount += 1
    }
}

/// Records every diagnostic record it receives.
@MainActor
final class RecordingSink: HybridWebObservabilitySink {
    private(set) var events: [HybridWebEvent] = []

    func record(_ record: HybridWebEventRecord) {
        events.append(record.event)
    }
}
