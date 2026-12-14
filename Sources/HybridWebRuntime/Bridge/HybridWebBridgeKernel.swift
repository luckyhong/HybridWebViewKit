import Foundation
import HybridWebCore

/// A frame as WebKit reports it when it posts a bridge message.
package struct HybridWebBridgeFrame: Hashable {
    /// `nil` for opaque origins such as sandboxed frames.
    var origin: HybridWebOrigin?
    var isMainFrame: Bool

    package init(origin: HybridWebOrigin?, isMainFrame: Bool) {
        self.origin = origin
        self.isMainFrame = isMainFrame
    }
}

/// The transport-independent core of the bridge: validation, authorization, handshake, limits,
/// dispatch to plugins and cancellation.
///
/// Every inbound message is answered exactly once through the `reply` closure it came with.
/// The kernel knows nothing about WebKit, so it can be tested without a web view.
@MainActor
package final class HybridWebBridgeKernel {
    package typealias Reply = @MainActor (String) -> Void

    let configuration: HybridWebBridgeConfiguration
    weak var session: HybridWebSession?
    var hostAuthorizer: (any HybridWebBridgeAuthorizing)?
    /// Receives diagnostic events.
    var record: @MainActor (HybridWebEvent) -> Void = { _ in }
    /// Whether completed requests are reported (``HybridWebDebugOptions/tracesBridgeMessages``).
    /// Rejected messages and availability changes are always reported.
    var tracesRequests = false
    /// Monotonic seconds, replaceable in tests.
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    private let registry: HybridWebBridgeRegistry
    private let authorizer: HybridWebBridgeAuthorizer
    private var rateLimiter: HybridWebBridgeRateLimiter
    /// Frames of the current main-frame document that completed the handshake.
    private var handshakes: [HybridWebBridgeFrame: HybridWebBridgeProtocolVersion] = [:]
    private var pending: [PendingKey: PendingRequest] = [:]
    private var isClosed = false

    init(configuration: HybridWebBridgeConfiguration, registry: HybridWebBridgeRegistry) {
        self.configuration = configuration
        self.registry = registry
        authorizer = HybridWebBridgeAuthorizer(rules: configuration.accessRules)
        rateLimiter = HybridWebBridgeRateLimiter(maxPerSecond: configuration.limits.maxRequestsPerSecond)
    }

    /// Requests that have not been answered yet.
    package var pendingRequestCount: Int {
        pending.count
    }

    /// Whether `frame` completed the handshake for the current main-frame document.
    package func hasCompletedHandshake(_ frame: HybridWebBridgeFrame) -> Bool {
        handshakes[frame] != nil
    }

    /// The protocol version the main frame negotiated, when it completed the handshake.
    var mainFrameProtocolVersion: HybridWebBridgeProtocolVersion? {
        handshakes.first { $0.key.isMainFrame }?.value
    }

    // MARK: - Inbound

    /// Handles a message posted by a frame. `body` must be the JSON text produced by the SDK.
    package func receive(_ body: Any, from frame: HybridWebBridgeFrame, reply: @escaping Reply) {
        let guardedReply = ReplyGuard(reply, maxBytes: configuration.limits.maxMessageBytes)
        guard !isClosed else {
            guardedReply.send(.failure(id: "", HybridWebBridgeError(.cancelled, message: "Session closed")))
            return
        }
        guard let text = body as? String else {
            let error = HybridWebBridgeError(.invalidMessage, message: "Body must be JSON text")
            reject(frame: frame, method: nil, id: "", error, guardedReply)
            return
        }
        let message: HybridWebBridgeInboundMessage
        do throws(HybridWebBridgeInboundFailure) {
            message = try HybridWebBridgeInboundMessage.parse(text, limits: configuration.limits)
        } catch {
            reject(frame: frame, method: nil, id: error.requestID ?? "", error.error, guardedReply)
            return
        }
        switch message {
        case .handshake(let handshake):
            receiveHandshake(handshake, from: frame, reply: guardedReply)
        case .request(let request):
            receiveRequest(request, from: frame, reply: guardedReply)
        }
    }

    private func receiveHandshake(
        _ handshake: HybridWebBridgeHandshake,
        from frame: HybridWebBridgeFrame,
        reply: ReplyGuard
    ) {
        guard authorizer.admits(frameOrigin: frame.origin, isMainFrame: frame.isMainFrame) else {
            reject(frame: frame, method: nil, id: handshake.id, HybridWebBridgeError(.notAuthorized), reply)
            return
        }
        guard let version = HybridWebBridgeProtocolVersion.negotiate(
            native: configuration.supportedProtocolVersions,
            page: handshake.versions
        ) else {
            reject(frame: frame, method: nil, id: handshake.id, HybridWebBridgeError(.versionMismatch), reply)
            return
        }
        handshakes[frame] = version
        let methods = registry.allMethods
            .filter {
                authorizer.denial(
                    namespace: $0.namespace,
                    method: $0.method,
                    frameOrigin: frame.origin,
                    isMainFrame: frame.isMainFrame
                ) == nil
            }
            .map { "\($0.namespace).\($0.method)" }
        let events = registry.allEvents
            .filter {
                authorizer.admitsEvents(
                    inNamespace: $0.namespace,
                    frameOrigin: frame.origin,
                    isMainFrame: frame.isMainFrame
                )
            }
            .map { "\($0.namespace).\($0.event)" }
        let result = HybridWebBridgeHandshakeResult(version: version, methods: methods, events: events)
        reply.send(.success(id: handshake.id, result.jsonValue))
        if frame.isMainFrame {
            record(.bridgeAvailabilityChanged(
                origin: frame.origin?.description,
                isAvailable: true,
                protocolVersion: version
            ))
        }
    }

    private func receiveRequest(
        _ request: HybridWebBridgeRequest,
        from frame: HybridWebBridgeFrame,
        reply: ReplyGuard
    ) {
        let method = request.qualifiedMethod
        let denial = authorizer.denial(
            namespace: request.namespace,
            method: request.method,
            frameOrigin: frame.origin,
            isMainFrame: frame.isMainFrame
        )
        guard denial == nil, let origin = frame.origin else {
            reject(frame: frame, method: method, id: request.id, HybridWebBridgeError(.notAuthorized), reply)
            return
        }
        guard handshakes[frame] != nil else {
            reject(frame: frame, method: method, id: request.id, HybridWebBridgeError(.handshakeRequired), reply)
            return
        }
        let key = PendingKey(frame: frame, id: request.id)
        guard pending[key] == nil else {
            let error = HybridWebBridgeError(.invalidMessage, message: "Duplicate id")
            reject(frame: frame, method: method, id: request.id, error, reply)
            return
        }
        guard pending.count < configuration.limits.maxPendingRequests, rateLimiter.admit(at: now()) else {
            reject(frame: frame, method: method, id: request.id, HybridWebBridgeError(.rateLimited), reply)
            return
        }
        guard let handler = registry.method(namespace: request.namespace, name: request.method) else {
            reject(frame: frame, method: method, id: request.id, HybridWebBridgeError(.methodNotFound), reply)
            return
        }
        let call = HybridWebBridgeCall(
            request: request,
            origin: origin,
            isMainFrame: frame.isMainFrame,
            session: session
        )
        start(call, handler: handler, key: key, reply: reply)
    }

    // MARK: - Running requests

    private func start(
        _ call: HybridWebBridgeCall,
        handler: HybridWebBridgeMethod,
        key: PendingKey,
        reply: ReplyGuard
    ) {
        let request = PendingRequest(method: call.qualifiedMethod, startedAt: now(), reply: reply)
        pending[key] = request
        let hostAuthorizer = hostAuthorizer
        request.work = Task { [weak self] in
            let outcome: Result<HybridWebJSONValue, HybridWebBridgeError>
            if let hostAuthorizer, await !hostAuthorizer.shouldAllow(call) {
                outcome = .failure(HybridWebBridgeError(.rejectedByHost))
            } else {
                do {
                    outcome = .success(try await handler.handler(call))
                } catch {
                    outcome = .failure(Self.bridgeError(from: error))
                }
            }
            self?.finish(key, request, outcome)
        }
        let timeout = configuration.limits.requestTimeout
        request.timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.finish(key, request, .failure(HybridWebBridgeError(.timeout)))
        }
    }

    /// Answers a request once; later outcomes of the same request are dropped.
    private func finish(
        _ key: PendingKey,
        _ request: PendingRequest,
        _ outcome: Result<HybridWebJSONValue, HybridWebBridgeError>
    ) {
        guard pending[key] === request else { return }
        pending[key] = nil
        request.work?.cancel()
        request.timeout?.cancel()
        let errorCode = request.reply.send(HybridWebBridgeResponse(id: key.id, outcome: outcome))
        guard tracesRequests else { return }
        let duration = now() - request.startedAt
        record(.bridgeRequestCompleted(method: request.method, duration: duration, errorCode: errorCode))
    }

    private func cancelAll(message: String) {
        for (key, request) in pending {
            finish(key, request, .failure(HybridWebBridgeError(.cancelled, message: message)))
        }
    }

    // MARK: - Lifecycle

    /// A new main-frame document replaced the old one: its frames must handshake again, and requests
    /// of the old document are cancelled so late results never reach the new page.
    func mainFrameDidChangeDocument() {
        let wasAvailable = mainFrameProtocolVersion != nil
        cancelAll(message: "Page navigated away")
        handshakes.removeAll()
        if wasAvailable {
            record(.bridgeAvailabilityChanged(origin: nil, isAvailable: false, protocolVersion: nil))
        }
    }

    /// Cancels everything; later messages are answered with ``HybridWebBridgeErrorCode/cancelled``.
    func close() {
        guard !isClosed else { return }
        mainFrameDidChangeDocument()
        isClosed = true
    }

    // MARK: - Events

    /// The wire text of `event` for the main frame, or `nil` when it must not be delivered: the event
    /// is not declared, the main frame has not completed the handshake, or its origin is not granted
    /// the event's namespace.
    func eventMessage(for event: HybridWebBridgeEvent) -> (text: String, origin: HybridWebOrigin)? {
        guard
            !isClosed,
            registry.declaresEvent(namespace: event.namespace, name: event.name),
            let frame = handshakes.keys.first(where: \.isMainFrame),
            let origin = frame.origin,
            authorizer.admitsEvents(inNamespace: event.namespace, frameOrigin: origin, isMainFrame: true)
        else { return nil }
        let text = event.jsonValue.jsonString()
        guard text.utf8.count <= configuration.limits.maxMessageBytes else { return nil }
        return (text, origin)
    }

    // MARK: - Helpers

    private func reject(
        frame: HybridWebBridgeFrame,
        method: String?,
        id: String,
        _ error: HybridWebBridgeError,
        _ reply: ReplyGuard
    ) {
        reply.send(.failure(id: id, error))
        record(.bridgeMessageRejected(origin: frame.origin?.description, method: method, errorCode: error.code))
    }

    private static func bridgeError(from error: any Error) -> HybridWebBridgeError {
        if let error = error as? HybridWebBridgeError {
            return error
        }
        if error is CancellationError {
            return HybridWebBridgeError(.cancelled)
        }
        return HybridWebBridgeError(.internalError)
    }
}

private struct PendingKey: Hashable {
    var frame: HybridWebBridgeFrame
    var id: String
}

@MainActor
private final class PendingRequest {
    let method: String
    let startedAt: TimeInterval
    let reply: ReplyGuard
    var work: Task<Void, Never>?
    var timeout: Task<Void, Never>?

    init(method: String, startedAt: TimeInterval, reply: ReplyGuard) {
        self.method = method
        self.startedAt = startedAt
        self.reply = reply
    }
}

/// Calls the transport's reply closure at most once, enforcing the outbound size limit.
@MainActor
private final class ReplyGuard {
    private var reply: HybridWebBridgeKernel.Reply?
    private let maxBytes: Int

    init(_ reply: @escaping HybridWebBridgeKernel.Reply, maxBytes: Int) {
        self.reply = reply
        self.maxBytes = maxBytes
    }

    /// Sends the response and returns its error code, or `nil` for a success.
    @discardableResult
    func send(_ response: HybridWebBridgeResponse) -> HybridWebBridgeErrorCode? {
        guard let reply else { return nil }
        self.reply = nil
        var response = response
        var text = response.jsonValue.jsonString()
        if text.utf8.count > maxBytes {
            response = .failure(id: response.id, HybridWebBridgeError(.payloadTooLarge, message: "Result too large"))
            text = response.jsonValue.jsonString()
        }
        reply(text)
        if case .failure(let error) = response.outcome {
            return error.code
        }
        return nil
    }
}
