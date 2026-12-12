import Foundation
import HybridWebCore
import HybridWebRuntime
import WebKit

/// A bridge plugin covering every outcome a method can have, under the `test` namespace.
@MainActor
public final class TestBridgePlugin: HybridWebBridgePlugin {
    public struct SumParams: Decodable, Sendable {
        public var a: Int
        public var b: Int
    }

    public let namespace = "test"
    public let events = ["changed"]
    /// Completes when `test.slow` starts, and when it observes its cancellation.
    public let slowStarted = TestSignal<Void>()
    public let slowCancelled = TestSignal<Void>()

    public init() {}

    public var methods: [HybridWebBridgeMethod] {
        [
            .raw("echo") { call in call.params },
            .typed("sum") { (params: SumParams, _) in params.a + params.b },
            .typed("origin") { call in call.origin.description },
            .typed("big") { _ in String(repeating: "x", count: 4096) },
            .raw("fail") { _ in throw HybridWebBridgeError("test.custom", message: "custom failure") },
            .raw("crash") { _ in throw NSError(domain: "internal-detail", code: 7) },
            .raw("slow") { [weak self] _ in
                self?.slowStarted.send()
                do {
                    try await Task.sleep(nanoseconds: 60_000_000_000)
                } catch {
                    self?.slowCancelled.send()
                    throw error
                }
                return .null
            },
        ]
    }
}

/// Approves or rejects bridge calls.
@MainActor
public final class TestBridgeAuthorizer: HybridWebBridgeAuthorizing {
    public var allows: Bool
    public private(set) var checkedMethods: [String] = []

    public init(allows: Bool) {
        self.allows = allows
    }

    public func shouldAllow(_ call: HybridWebBridgeCall) async -> Bool {
        checkedMethods.append(call.qualifiedMethod)
        return allows
    }
}

extension HybridWebSession {
    /// Runs an async function body in the page's main frame and returns its JSON result.
    public func callAsyncJavaScriptForTesting(_ body: String) async throws -> HybridWebJSONValue {
        let value = try await webView.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .page)
        guard let value else { return .null }
        return try HybridWebJSONValue(foundationObject: value, maxDepth: 32)
    }
}
