import HybridWebViewKit

/// The custom plugin of the JavaScript Bridge demo: typed methods, an event and stable error codes.
///
/// It has a file of its own because `HybridWebDemoTests` compiles it into the test bundle and tests it
/// with `HybridWebBridgeTestHarness` (see `GreetingPluginTests.swift`). `Example/BrowserPreview` declares
/// its types in `greeting.d.ts` and mirrors its replies and events in mock handlers; keep them in sync.
///
/// Page side:
/// ```js
/// const { text, count } = await HybridWeb.call('greeting.hello', { name: 'Ada' });
/// HybridWeb.on('greeting.tick', ({ remaining }) => { ... });
/// ```
@MainActor
final class GreetingPlugin: HybridWebBridgePlugin {
    private struct HelloRequest: Decodable {
        var name: String
    }

    private struct HelloReply: Encodable {
        var text: String
        var count: Int
    }

    private struct CountdownRequest: Decodable {
        var from: Int
    }

    private struct WaitRequest: Decodable {
        var seconds: Double
    }

    private struct InternalFailure: Error {}

    let namespace = "greeting"
    let events = ["tick"]

    /// Held weakly: plugins must never retain their session.
    private weak var session: HybridWebSession?
    private var count = 0

    var methods: [HybridWebBridgeMethod] {
        [
            .typed("hello") { [weak self] (request: HelloRequest, _) -> HelloReply in
                let name = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else {
                    throw HybridWebBridgeError(.invalidParams, message: "Parameter 'name' is empty")
                }
                guard let self else { throw HybridWebBridgeError(.cancelled) }
                count += 1
                return HelloReply(text: "Hello, \(name)!", count: count)
            },
            // Pushes `greeting.tick` once a second, then answers. Cancelled when the page goes away.
            .typed("countdown") { [weak self] (request: CountdownRequest, _) -> [String: Int] in
                guard (1...10).contains(request.from) else {
                    throw HybridWebBridgeError(.invalidParams, message: "Parameter 'from' must be 1–10")
                }
                for remaining in stride(from: request.from, through: 0, by: -1) {
                    self?.session?.emit(HybridWebBridgeEvent(namespace: "greeting", name: "tick", data: ["remaining": .number(Double(remaining))]))
                    if remaining > 0 {
                        try await Task.sleep(nanoseconds: 1_000_000_000)
                    }
                }
                return ["ticks": request.from + 1]
            },
            // Answers after a delay; with a shorter page-side timeout the call fails with `timeout`.
            .typed("wait") { (request: WaitRequest, _) -> [String: Double] in
                try await Task.sleep(nanoseconds: UInt64(min(max(request.seconds, 0), 10) * 1_000_000_000))
                return ["waited": request.seconds]
            },
            // Any error that is not a HybridWebBridgeError reaches the page as `internal_error` without details.
            .raw("fail") { _ in
                throw InternalFailure()
            },
        ]
    }

    func didAttach(to session: HybridWebSession) {
        self.session = session
    }

    func documentDidChange(in session: HybridWebSession) {
        count = 0
    }

    func didDetach(from session: HybridWebSession) {
        self.session = nil
    }
}
