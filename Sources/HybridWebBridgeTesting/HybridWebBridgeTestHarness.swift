import Foundation
import HybridWebCore
import HybridWebRuntime

/// Unit-tests bridge plugins without loading a page.
///
/// The harness creates its own hybrid `HybridWebSession`, so plugins receive `didAttach(to:)` as in an
/// app, but the session never loads anything and is never put in a window. Each call travels as the
/// same JSON text the JavaScript SDK sends, into the same bridge code that handles messages from
/// WebKit: access rules, the handshake, limits, timeouts and the single reply per message all behave
/// as in production. Nothing here skips an access rule, and the harness only ever talks to the
/// session it created.
///
/// ```swift
/// @MainActor
/// final class GreetingPluginTests: XCTestCase {
///     let app = HybridWebOrigin(scheme: "https", host: "app.test")!
///
///     func testHelloIsGrantedToTheAppOnly() async throws {
///         let harness = try HybridWebBridgeTestHarness(
///             accessRules: [HybridWebBridgeAccessRule(origin: .exact(app))],
///             plugins: [GreetingPlugin()]
///         )
///         defer { harness.close() }
///         let reply = try await harness.callResult("greeting.hello", params: ["name": "Ada"],
///                                                  from: .main(app), as: GreetingPlugin.Reply.self)
///         XCTAssertEqual(reply.text, "Hello, Ada")
///         let other = HybridWebOrigin(scheme: "https", host: "other.test")!
///         let denied = await harness.call("greeting.hello", from: .main(other))
///         XCTAssertEqual(denied.errorCode, .notAuthorized)
///     }
/// }
/// ```
///
/// Call ``close()`` when a test ends, for example in `defer` or `tearDown`. A harness that is released
/// without it closes its session shortly afterwards.
///
/// The API may still change before version 1.0 of the package.
@MainActor
public final class HybridWebBridgeTestHarness {
    /// The harness's own session. Set its `bridgeAuthorizer`, `routeHandler` and similar properties as a
    /// host would; it is never loaded.
    public let session: HybridWebSession
    /// Whether the `call` methods and ``start(_:params:from:id:)`` first complete the
    /// handshake for a frame that has not completed it yet, as the JavaScript SDK does. Defaults to `true`.
    ///
    /// Set it to `false` to test how a plugin behaves before the handshake: calls are then answered with
    /// `HybridWebBridgeErrorCode.handshakeRequired` until ``handshake(from:versions:)`` succeeds.
    public var handshakesAutomatically = true

    private let kernel: HybridWebBridgeKernel
    private let recorder: HybridWebBridgeTestRecorder
    private var callCount = 0
    private var handshakeCount = 0
    /// The origin of the main frame that last sent a message, like the document WebKit shows.
    private var mainFrameOrigin: HybridWebOrigin?

    /// Creates a harness around a session with `configuration`; plugins receive `didAttach(to:)`.
    ///
    /// The configuration is validated like any session's, and its content is never loaded. The harness
    /// replaces the configuration's `observability` with its own recorder, so
    /// `session.configuration.observability` is the recorder, not your sink. If the configuration named a
    /// sink, the recorder forwards every diagnostic event to it and keeps its own copy for
    /// ``diagnostics``.
    ///
    /// - Precondition: `configuration.mode` is `HybridWebMode.hybrid(_:)`; anything else is a
    ///   programming error.
    /// - Throws: The session's configuration errors, for example
    ///   `HybridWebConfigurationError.initialOriginNotTrusted(_:)`.
    public init(
        configuration: HybridWebSessionConfiguration,
        plugins: [any HybridWebBridgePlugin]
    ) throws(HybridWebConfigurationError) {
        guard case .hybrid = configuration.mode else {
            preconditionFailure("HybridWebBridgeTestHarness needs a hybrid configuration.")
        }
        let recorder = HybridWebBridgeTestRecorder(forwardingTo: configuration.observability)
        var configuration = configuration
        configuration.observability = recorder
        let session = try HybridWebSession(configuration: configuration, plugins: plugins)
        guard let kernel = session.bridgeKernel else {
            preconditionFailure("HybridWebBridgeTestHarness needs a hybrid configuration.")
        }
        self.session = session
        self.kernel = kernel
        self.recorder = recorder
        session.bridgeEventObserver = { [recorder] event, wasDelivered in
            recorder.record(event, wasDelivered: wasDelivered)
        }
    }

    /// Creates a harness with only access rules and limits.
    ///
    /// The session keeps its data in memory and has no initial page, so the rules are used exactly as
    /// given and nothing is ever loaded.
    ///
    /// - Throws: The bridge's configuration errors, for example
    ///   `HybridWebConfigurationError.bridgeWithoutAccessRules` for an empty `accessRules`.
    public convenience init(
        accessRules: [HybridWebBridgeAccessRule],
        limits: HybridWebBridgeLimits = .default,
        plugins: [any HybridWebBridgePlugin]
    ) throws(HybridWebConfigurationError) {
        let bridge = HybridWebBridgeConfiguration(accessRules: accessRules, limits: limits)
        let configuration = HybridWebSessionConfiguration(
            mode: .hybrid(bridge),
            content: .html("", baseURL: nil),
            dataStore: .nonPersistent
        )
        try self.init(configuration: configuration, plugins: plugins)
    }

    deinit {
        Task { @MainActor [session, recorder] in
            session.close()
            recorder.finish()
        }
    }

    // MARK: - Handshake

    /// Completes the handshake for `frame`, as the JavaScript SDK does before its first call.
    ///
    /// - Returns: The negotiated version and the methods and events the frame may use.
    /// - Throws: The bridge's answer, for example `HybridWebBridgeErrorCode.notAuthorized` for a frame
    ///   the access rules do not admit, or `HybridWebBridgeErrorCode.versionMismatch`.
    public func handshake(
        from frame: HybridWebBridgeTestFrame,
        versions: [HybridWebBridgeProtocolVersion] = [.current]
    ) async throws(HybridWebBridgeError) -> HybridWebBridgeHandshakeResult {
        let response = await sendHandshake(from: frame, versions: versions).response
        switch response.outcome {
        case .success(let value):
            guard
                let version = value["version"]?.stringValue.flatMap(HybridWebBridgeProtocolVersion.init),
                let methods = value["methods"]?.arrayValue?.compactMap(\.stringValue),
                let events = value["events"]?.arrayValue?.compactMap(\.stringValue)
            else { throw HybridWebBridgeError(.internalError, message: "Unreadable handshake result") }
            return HybridWebBridgeHandshakeResult(version: version, methods: methods, events: events)
        case .failure(let error):
            throw error
        }
    }

    // MARK: - Calls

    /// Calls `method` from `frame` and waits for its single reply.
    ///
    /// When ``handshakesAutomatically`` is `true` and the frame's handshake fails, the reply is the
    /// handshake's error, and it carries this call's `id`.
    ///
    /// - Parameters:
    ///   - method: The qualified method, for example `greeting.hello`.
    ///   - params: The parameters; `null` sends none.
    ///   - frame: The calling frame as WebKit would report it.
    ///   - id: The request identifier; `t1`, `t2` and so on when `nil`. Generated identifiers are plain
    ///     counters, so an explicit `id` such as `t1` can collide with one; pick distinctive ones.
    /// - Returns: The reply; errors are part of it rather than thrown.
    public func call(
        _ method: String,
        params: HybridWebJSONValue = .null,
        from frame: HybridWebBridgeTestFrame,
        id: String? = nil
    ) async -> HybridWebBridgeTestResponse {
        await start(method, params: params, from: frame, id: id).response
    }

    /// Calls `method` with encodable parameters and waits for its single reply.
    ///
    /// Parameters that `JSONEncoder` cannot encode, such as `Double.nan`, are never sent: the reply is
    /// `HybridWebBridgeErrorCode.invalidParams`, and its message does not repeat the value.
    public func call<Params: Encodable>(
        _ method: String,
        params: Params,
        from frame: HybridWebBridgeTestFrame,
        id: String? = nil
    ) async -> HybridWebBridgeTestResponse {
        let value: HybridWebJSONValue
        do {
            value = try HybridWebJSONValue(encoding: params)
        } catch {
            let error = HybridWebBridgeError(.invalidParams, message: "params could not be encoded as JSON")
            return HybridWebBridgeTestResponse(id: id ?? nextCallID(), error: error)
        }
        return await call(method, params: value, from: frame, id: id)
    }

    /// Calls `method` and decodes the result of a successful call.
    ///
    /// - Throws: The call's `HybridWebBridgeError` when it failed, or a `DecodingError` when the
    ///   result does not decode as `Result`.
    public func callResult<Result: Decodable>(
        _ method: String,
        params: HybridWebJSONValue = .null,
        from frame: HybridWebBridgeTestFrame,
        as type: Result.Type = Result.self
    ) async throws -> Result {
        try await call(method, params: params, from: frame).decodeResult(type)
    }

    /// Starts a call without waiting for it, for example to close the harness or to check
    /// ``pendingRequestCount`` while the plugin is still working.
    ///
    /// The request reaches the bridge before this method returns. When ``handshakesAutomatically`` is
    /// `true` and the frame's handshake fails, the call is not sent and is answered with the
    /// handshake's error.
    public func start(
        _ method: String,
        params: HybridWebJSONValue = .null,
        from frame: HybridWebBridgeTestFrame,
        id: String? = nil
    ) -> HybridWebBridgeTestPendingCall {
        let id = id ?? nextCallID()
        adoptMainFrame(frame)
        if handshakesAutomatically, !kernel.hasCompletedHandshake(frame.kernelFrame) {
            // The bridge answers handshakes before `receive` returns, so the outcome is known here.
            let handshake = sendHandshake(from: frame, versions: [.current])
            if let error = handshake.currentResponse?.error {
                let refused = HybridWebBridgeTestPendingCall()
                refused.complete(with: HybridWebBridgeTestResponse(id: id, error: error))
                return refused
            }
        }
        var message: [String: HybridWebJSONValue] = ["type": "request", "id": .string(id), "method": .string(method)]
        if !params.isNull {
            message["params"] = params
        }
        return post(HybridWebJSONValue.object(message).jsonString(), from: frame)
    }

    /// Sends `text` exactly as given, without a handshake, and returns the reply text unchanged.
    ///
    /// Use it to test malformed or unusual messages.
    public func sendRaw(_ text: String, from frame: HybridWebBridgeTestFrame) async -> String {
        await post(text, from: frame).response.wireText
    }

    // MARK: - State

    /// Requests the bridge has not answered yet.
    public var pendingRequestCount: Int {
        kernel.pendingRequestCount
    }

    /// Simulates the main frame showing a new document.
    ///
    /// Pending requests are answered with `HybridWebBridgeErrorCode.cancelled`, every frame's handshake
    /// is forgotten, and plugins receive `documentDidChange(in:)`. Frames handshake again with their
    /// next call when ``handshakesAutomatically`` is `true`.
    ///
    /// The harness also does this by itself when a message arrives from the main frame of an origin other
    /// than the previous main frame's, because a real page cannot show two main-frame documents at once.
    public func simulateDocumentChange() {
        mainFrameOrigin = nil
        session.bridgeDocumentDidChange()
    }

    /// Closes the session: pending requests are answered with `HybridWebBridgeErrorCode.cancelled`,
    /// plugins receive `didDetach(from:)`, later calls are answered with `cancelled` too, and tasks
    /// waiting in ``waitForEvent(_:timeout:)`` end by throwing `CancellationError`.
    public func close() {
        session.close()
        recorder.finish()
    }

    // MARK: - Events and diagnostics

    /// Every event a plugin emitted with `HybridWebSession.emit(_:)`, in order.
    ///
    /// Each carries whether the page would have received it under the production rules: the main frame
    /// completed the handshake, a plugin declares the event, and the main frame's origin is granted the
    /// event's namespace. Nothing is run in a page. Events a plugin emits from `didAttach(to:)` are not
    /// recorded, because they precede any handshake and could never be delivered. Events emitted from
    /// `didDetach(from:)` during ``close()`` are recorded with `wasDelivered == false`; events emitted
    /// after ``close()`` returns are not recorded.
    public var emittedEvents: [HybridWebBridgeTestEvent] {
        recorder.events
    }

    /// Returns the next emitted event named `qualifiedName`, waiting for it when necessary.
    ///
    /// The harness keeps a cursor into ``emittedEvents``. This method returns the first event after the
    /// cursor whose qualified name (`namespace.name`) matches, even one emitted before the call, and
    /// moves the cursor past it. The cursor moves past every event recorded up to that one, including
    /// unconsumed events with other names. Only when there is none does it wait for new events. So an event a
    /// plugin emitted while `call(_:params:from:id:)` was running is returned at once.
    ///
    /// - Returns: The event with whether the page would have received it, as in ``emittedEvents``.
    /// - Parameters:
    ///   - qualifiedName: For example `greeting.changed`.
    ///   - timeout: How long to wait for a new event, in seconds.
    /// - Throws: ``HybridWebBridgeTestTimeout`` when none arrived in time, or `CancellationError` when
    ///   the harness is closed or the calling task is cancelled while waiting.
    public func waitForEvent(
        _ qualifiedName: String,
        timeout: TimeInterval = 5
    ) async throws -> HybridWebBridgeTestEvent {
        try await recorder.waitForEvent(qualifiedName, timeout: timeout)
    }

    /// The diagnostic events the session recorded, such as rejected messages and bridge availability
    /// changes, in order.
    ///
    /// The harness records them itself; a sink named in the configuration receives each of them too.
    /// `bridgeRequestCompleted` events are recorded only when the configuration's
    /// `debug.tracesBridgeMessages` is `true`.
    public var diagnostics: [HybridWebEvent] {
        recorder.diagnostics
    }

    // MARK: - Sending

    private func sendHandshake(
        from frame: HybridWebBridgeTestFrame,
        versions: [HybridWebBridgeProtocolVersion]
    ) -> HybridWebBridgeTestPendingCall {
        adoptMainFrame(frame)
        handshakeCount += 1
        let message: HybridWebJSONValue = [
            "type": "handshake",
            "id": .string("h\(handshakeCount)"),
            "versions": .array(versions.map { .string($0.description) }),
        ]
        return post(message.jsonString(), from: frame)
    }

    /// Hands `text` to the bridge the way WebKit's message handler does.
    private func post(_ text: String, from frame: HybridWebBridgeTestFrame) -> HybridWebBridgeTestPendingCall {
        adoptMainFrame(frame)
        let pending = HybridWebBridgeTestPendingCall()
        kernel.receive(text, from: frame.kernelFrame) { reply in
            pending.complete(with: HybridWebBridgeTestResponse(wireText: reply))
        }
        return pending
    }

    /// A message from the main frame of a new origin means a new document: simulate the change first.
    /// Sub-frames and opaque frames never change the remembered origin.
    private func adoptMainFrame(_ frame: HybridWebBridgeTestFrame) {
        guard frame.isMainFrame, let origin = frame.origin else { return }
        if let current = mainFrameOrigin, current != origin {
            simulateDocumentChange()
        }
        mainFrameOrigin = origin
    }

    private func nextCallID() -> String {
        callCount += 1
        return "t\(callCount)"
    }
}
