import Foundation
import Network

/// A request received by ``DemoLocalServer``.
struct DemoHTTPRequest {
    let method: String
    let path: String
    /// Query items, in order.
    let query: [URLQueryItem]
    /// Header fields with lower-cased names.
    let headers: [String: String]

    func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }

    func queryValue(_ name: String) -> String? {
        query.first { $0.name == name }?.value
    }
}

/// A response of ``DemoLocalServer``.
struct DemoHTTPResponse {
    var status: Int
    var headers: [(String, String)]
    var body: Data
    /// Delay before the response is sent, used to show progress.
    var delay: TimeInterval = 0

    static func html(_ html: String, status: Int = 200, headers: [(String, String)] = []) -> DemoHTTPResponse {
        DemoHTTPResponse(
            status: status,
            headers: [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", "no-store")] + headers,
            body: Data(html.utf8)
        )
    }

    /// A bundled HTML page with `{{KEY}}` placeholders replaced. Values are HTML-escaped.
    static func page(_ name: String, status: Int = 200, values: [String: String] = [:]) -> DemoHTTPResponse {
        guard var html = try? DemoWebContent.text(named: name) else {
            return .html("<h1>Missing page \(name)</h1>", status: 500)
        }
        for (key, value) in values {
            html = html.replacingOccurrences(of: "{{\(key)}}", with: DemoWebContent.escapeHTML(value))
        }
        return .html(html, status: status)
    }

    static func redirect(to location: String) -> DemoHTTPResponse {
        DemoHTTPResponse(status: 303, headers: [("Location", location), ("Cache-Control", "no-store")], body: Data())
    }

    /// A file the browser saves instead of displaying.
    ///
    /// `nosniff` keeps WebKit from asking QuickLook to guess the type, which takes several seconds the
    /// first time on some simulator versions.
    static func attachment(_ data: Data, fileName: String, mimeType: String) -> DemoHTTPResponse {
        DemoHTTPResponse(
            status: 200,
            headers: [
                ("Content-Type", mimeType),
                ("Content-Disposition", "attachment; filename=\"\(fileName)\""),
                ("X-Content-Type-Options", "nosniff"),
            ],
            body: data
        )
    }

    static let notFound = DemoHTTPResponse.html(
        "<!doctype html><title>Not Found</title><h1>404 Not Found</h1>",
        status: 404
    )
}

/// A minimal HTTP/1.1 server on `127.0.0.1` that serves the network demos without internet access.
///
/// It binds to the loopback interface only, on a port chosen by the system, so nothing outside the
/// device can reach it. Each connection serves one request and is then closed. Routes match the path
/// exactly; a route registered for a path ending in `/*` matches every path below it.
///
/// The listener and its connections run on the main queue, so all state stays on the main actor.
@MainActor
final class DemoLocalServer {
    typealias Handler = @MainActor (DemoHTTPRequest) -> DemoHTTPResponse

    private var listener: NWListener?
    private var routes: [String: Handler] = [:]
    private var startTask: Task<Void, Error>?
    private(set) var port: UInt16 = 0

    init() {
        route("/assets/demo.css") { _ in Self.asset("demo.css", type: "text/css; charset=utf-8") }
        route("/assets/demo.js") { _ in Self.asset("demo.js", type: "text/javascript; charset=utf-8") }
        route("/favicon.ico") { _ in DemoHTTPResponse(status: 204, headers: [], body: Data()) }
    }

    var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    func url(_ path: String) -> URL {
        URL(string: path, relativeTo: baseURL)?.absoluteURL ?? baseURL
    }

    /// Registers or replaces the handler for a path.
    func route(_ path: String, handler: @escaping Handler) {
        routes[path] = handler
    }

    /// Starts listening once; later calls wait for the first start.
    func start() async throws {
        if let startTask {
            return try await startTask.value
        }
        let task = Task { try await listen() }
        startTask = task
        do {
            try await task.value
        } catch {
            startTask = nil
            throw error
        }
    }

    private func listen() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        self.listener = listener
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let pending = PendingStart(continuation)
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    switch state {
                    case .ready:
                        self?.port = listener.port?.rawValue ?? 0
                        pending.resume(with: .success(()))
                    case .failed(let error):
                        pending.resume(with: .failure(DemoError.serverUnavailable("\(error)")))
                        self?.listenerDidStop(listener)
                    case .cancelled:
                        pending.resume(with: .failure(DemoError.serverUnavailable("cancelled")))
                        self?.listenerDidStop(listener)
                    default:
                        break
                    }
                }
            }
            listener.start(queue: .main)
        }
    }

    /// Forgets a listener that failed or was cancelled, also long after it was ready (for example when the
    /// system reclaims the socket of a suspended app), so that the next `start()` listens again.
    private func listenerDidStop(_ stopped: NWListener) {
        guard listener === stopped else { return }
        stopped.cancel()
        listener = nil
        startTask = nil
        port = 0
    }

    /// Resumes the start continuation exactly once.
    @MainActor
    private final class PendingStart {
        private var continuation: CheckedContinuation<Void, Error>?

        init(_ continuation: CheckedContinuation<Void, Error>) {
            self.continuation = continuation
        }

        func resume(with result: Result<Void, Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }
    }

    // MARK: - Connections

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return connection.cancel() }
                var buffer = buffer
                if let data { buffer.append(data) }
                if let request = Self.parse(buffer) {
                    self.respond(to: request, on: connection)
                } else if isComplete || error != nil || buffer.count > 256 * 1024 {
                    connection.cancel()
                } else {
                    self.receive(on: connection, buffer: buffer)
                }
            }
        }
    }

    private func respond(to request: DemoHTTPRequest, on connection: NWConnection) {
        let response = handler(for: request.path)?(request) ?? .notFound
        let payload = Self.serialize(response, includesBody: request.method != "HEAD")
        guard response.delay > 0 else {
            return Self.send(payload, on: connection)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + response.delay) {
            Self.send(payload, on: connection)
        }
    }

    private nonisolated static func send(_ payload: Data, on connection: NWConnection) {
        connection.send(
            content: payload,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { _ in connection.cancel() }
        )
    }

    private func handler(for path: String) -> Handler? {
        if let handler = routes[path] { return handler }
        var prefix = path
        while let slash = prefix.lastIndex(of: "/") {
            prefix = String(prefix[..<slash])
            if let handler = routes[prefix + "/*"] { return handler }
        }
        return nil
    }

    private static func asset(_ name: String, type: String) -> DemoHTTPResponse {
        guard let data = try? DemoWebContent.data(named: name) else { return .notFound }
        return DemoHTTPResponse(status: 200, headers: [("Content-Type", type)], body: data)
    }

    // MARK: - HTTP

    private static func parse(_ data: Data) -> DemoHTTPRequest? {
        guard
            let headerEnd = data.range(of: Data("\r\n\r\n".utf8)),
            let head = String(data: data[data.startIndex..<headerEnd.lowerBound], encoding: .utf8)
        else { return nil }
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let components = URLComponents(string: String(requestLine[1]))
        return DemoHTTPRequest(
            method: String(requestLine[0]),
            path: components?.path ?? "/",
            query: components?.queryItems ?? [],
            headers: headers
        )
    }

    private static func serialize(_ response: DemoHTTPResponse, includesBody: Bool) -> Data {
        var head = "HTTP/1.1 \(response.status) \(HTTPURLResponse.localizedString(forStatusCode: response.status).capitalized)\r\n"
        for (name, value) in response.headers {
            head += "\(name): \(value)\r\n"
        }
        head += "Content-Length: \(response.body.count)\r\nConnection: close\r\n\r\n"
        var data = Data(head.utf8)
        if includesBody {
            data.append(response.body)
        }
        return data
    }
}
