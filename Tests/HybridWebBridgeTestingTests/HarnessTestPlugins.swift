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
