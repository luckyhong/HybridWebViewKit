import Foundation
import Network

/// A request received by ``LocalHTTPServer``.
public struct LocalHTTPRequest: Sendable {
    public let method: String
    public let path: String
    public let query: String?
    /// Header fields with lower-cased names.
    public let headers: [String: String]
    public let body: Data

    /// Returns the value of a header, matching the name case-insensitively.
    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

/// A canned response returned by a ``LocalHTTPServer`` route.
public struct LocalHTTPResponse: Sendable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data
    /// Delay before the response is written, used to simulate slow pages.
    public var delay: TimeInterval
    /// Whether the `Content-Length` header is left out, so the body ends when the connection closes.
    public var omitsContentLength: Bool
    /// Delay between writing the body and closing the connection. With ``omitsContentLength`` the
    /// client cannot tell that the body is complete, so the transfer stays in progress until then.
    public var closeDelay: TimeInterval

    public init(
        status: Int = 200,
        headers: [String: String] = [:],
        body: Data = Data(),
        delay: TimeInterval = 0,
        omitsContentLength: Bool = false,
        closeDelay: TimeInterval = 0
    ) {
        self.status = status
        self.headers = headers
        self.body = body
        self.delay = delay
        self.omitsContentLength = omitsContentLength
        self.closeDelay = closeDelay
    }

    /// An HTML page encoded as UTF-8.
    public static func html(_ html: String, status: Int = 200) -> LocalHTTPResponse {
        LocalHTTPResponse(
            status: status,
            headers: ["Content-Type": "text/html; charset=utf-8"],
            body: Data(html.utf8)
        )
    }

    /// A redirect to `location`, which may be absolute or relative to the server.
    public static func redirect(to location: String, status: Int = 302) -> LocalHTTPResponse {
        LocalHTTPResponse(status: status, headers: ["Location": location])
    }

    /// A downloadable attachment.
    ///
    /// The response carries `X-Content-Type-Options: nosniff`. Without it, WebKit's network process
    /// asks QuickLook for a better MIME type of a main-frame response
    /// (`WebCore::adjustMIMETypeIfNecessary`), and the first such call in a process soft-links
    /// QuickLook. On the iOS 27.0 simulator that `dlopen` keeps the network process's main thread
    /// busy in dyld for 2–10 seconds when measured alone and for more than 40 seconds in some
    /// full-suite runs, and the response reaches `decidePolicyFor navigationResponse` only
    /// afterwards; iOS 18 and 26 simulators take milliseconds. The step is WebKit's own and runs
    /// before any delegate, so the tests skip it instead of waiting for it.
    ///
    /// `nosniff` only skips that MIME adjustment. For a type WebKit cannot display itself, such as
    /// `application/octet-stream`, WebKit also asks QuickLook whether it can preview the response
    /// (`WebCore::PreviewConverter::supportsMIMEType`) in the network process and, after the
    /// `.download` decision, in the app process. That check ignores `nosniff`, so on the iOS 27.0
    /// simulator such an attachment still takes 8–11 seconds to finish. Tests that must not wait for
    /// it should use a displayable type such as `text/plain`.
    public static func attachment(_ data: Data, fileName: String, mimeType: String) -> LocalHTTPResponse {
        LocalHTTPResponse(
            headers: [
                "Content-Type": mimeType,
                "Content-Disposition": "attachment; filename=\"\(fileName)\"",
                "X-Content-Type-Options": "nosniff",
            ],
            body: data
        )
    }
}

/// Minimal HTTP/1.1 server bound to `127.0.0.1` on a random port, used by integration tests.
///
/// Every connection serves exactly one request and is then closed (`Connection: close`), which keeps
/// the parser trivial and is enough for WebKit. Unknown paths return 404.
///
/// All mutable state is confined to the private serial `queue`; the type is therefore
/// `@unchecked Sendable`. This file lives in test support only and is not shipped.
public final class LocalHTTPServer: @unchecked Sendable {
    public typealias Handler = @Sendable (LocalHTTPRequest) -> LocalHTTPResponse

    private let queue = DispatchQueue(label: "HybridWebTestSupport.LocalHTTPServer")
    private var listener: NWListener?
    private var routes: [String: Handler] = [:]
    private var received: [LocalHTTPRequest] = []
    private var boundPort: UInt16 = 0

    public init() {}

    deinit {
        listener?.cancel()
    }

    /// Base URL of the running server, e.g. `http://127.0.0.1:53111`.
    public var baseURL: URL {
        let port = queue.sync { boundPort }
        // The literal is always a valid URL once a port is bound.
        return URL(string: "http://127.0.0.1:\(port)") ?? URL(fileURLWithPath: "/")
    }

    /// Returns the absolute URL for a path on this server.
    public func url(_ path: String) -> URL {
        URL(string: path, relativeTo: baseURL)?.absoluteURL ?? baseURL
    }

    /// Registers or replaces the handler for an exact path (query excluded).
    public func route(_ path: String, handler: @escaping Handler) {
        queue.sync { routes[path] = handler }
    }

    /// Registers a static response for an exact path.
    public func route(_ path: String, response: LocalHTTPResponse) {
        route(path) { _ in response }
    }

    /// Requests received so far, in arrival order.
    public var receivedRequests: [LocalHTTPRequest] {
        queue.sync { received }
    }

    /// Starts listening and returns once the port is bound.
    public func start() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let gate = ResumeOnce(continuation)
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.boundPort = listener.port?.rawValue ?? 0
                    gate.resume(with: .success(()))
                case .failed(let error):
                    gate.resume(with: .failure(error))
                case .cancelled:
                    gate.resume(with: .failure(CancellationError()))
                default:
                    break
                }
            }
            queue.async { self.listener = listener }
            listener.start(queue: queue)
        }
    }

    /// Stops listening. Pending connections are cancelled.
    public func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
        }
    }

    // MARK: - Connection handling (queue-confined)

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = Self.parse(buffer) {
                self.respond(to: request, on: connection)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)
            }
        }
    }

    private func respond(to request: LocalHTTPRequest, on connection: NWConnection) {
        received.append(request)
        let response = routes[request.path]?(request) ?? .html("<h1>Not Found</h1>", status: 404)
        let payload = Self.serialize(response)
        let closeDelay = response.closeDelay
        let queue = queue
        let send: @Sendable () -> Void = {
            guard closeDelay > 0 else {
                // Mark the write as final so the client sees a clean end of stream (FIN) before the
                // connection goes away; WebKit waits for it when sniffing short `text/plain` bodies.
                connection.send(
                    content: payload,
                    contentContext: .finalMessage,
                    isComplete: true,
                    completion: .contentProcessed { _ in connection.cancel() }
                )
                return
            }
            connection.send(content: payload, isComplete: false, completion: .contentProcessed { _ in
                queue.asyncAfter(deadline: .now() + closeDelay) {
                    connection.send(
                        content: nil,
                        contentContext: .finalMessage,
                        isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() }
                    )
                }
            })
        }
        if response.delay > 0 {
            queue.asyncAfter(deadline: .now() + response.delay, execute: send)
        } else {
            send()
        }
    }

    // MARK: - HTTP parsing

    /// Parses a complete request, or returns nil if more bytes are needed.
    private static func parse(_ data: Data) -> LocalHTTPRequest? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = data.range(of: separator) else { return nil }
        guard let head = String(data: data[data.startIndex..<headerEnd.lowerBound], encoding: .utf8) else { return nil }
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count >= 2 else { return nil }

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        let bodyStart = headerEnd.upperBound
        let contentLength = Int(headers["content-length"] ?? "") ?? 0
        guard data.count - bodyStart >= contentLength else { return nil }
        let body = data[bodyStart..<(bodyStart + contentLength)]

        let target = String(requestLine[1])
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        return LocalHTTPRequest(
            method: String(requestLine[0]),
            path: String(parts[0]),
            query: parts.count > 1 ? String(parts[1]) : nil,
            headers: headers,
            body: Data(body)
        )
    }

    private static func serialize(_ response: LocalHTTPResponse) -> Data {
        var head = "HTTP/1.1 \(response.status) \(reason(for: response.status))\r\n"
        var headers = response.headers
        if !response.omitsContentLength {
            headers["Content-Length"] = String(response.body.count)
        }
        headers["Connection"] = "close"
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
            head += "\(name): \(value)\r\n"
        }
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(response.body)
        return data
    }

    private static func reason(for status: Int) -> String {
        switch status {
        case 200: "OK"
        case 301: "Moved Permanently"
        case 302: "Found"
        case 303: "See Other"
        case 307: "Temporary Redirect"
        case 401: "Unauthorized"
        case 404: "Not Found"
        case 500: "Internal Server Error"
        default: "Status"
        }
    }
}

/// Resumes a continuation at most once; later calls are ignored.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(_ continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func resume(with result: Result<Void, Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}
