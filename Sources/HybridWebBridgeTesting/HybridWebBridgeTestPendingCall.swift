import HybridWebCore

/// A call started with ``HybridWebBridgeTestHarness/start(_:params:from:id:)`` that may still be running.
///
/// Use it to act while a request is pending, for example to close the harness or to send a second
/// request with the same identifier. The bridge answers every call exactly once; its request timeout
/// guarantees an answer even when a plugin never returns.
@MainActor
public final class HybridWebBridgeTestPendingCall {
    private var answer: HybridWebBridgeTestResponse?
    private var waiters: [CheckedContinuation<HybridWebBridgeTestResponse, Never>] = []

    init() {}

    /// Whether the bridge has answered the call.
    public var isAnswered: Bool {
        answer != nil
    }

    /// The reply; waits for it when the call is still running.
    public var response: HybridWebBridgeTestResponse {
        get async {
            if let answer {
                return answer
            }
            return await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }
    }

    /// The reply, when the bridge has answered already.
    var currentResponse: HybridWebBridgeTestResponse? {
        answer
    }

    /// Stores the reply and resumes everyone waiting for it. Only the first reply counts.
    func complete(with response: HybridWebBridgeTestResponse) {
        guard answer == nil else { return }
        answer = response
        let waiting = waiters
        waiters.removeAll()
        waiting.forEach { $0.resume(returning: response) }
    }
}
