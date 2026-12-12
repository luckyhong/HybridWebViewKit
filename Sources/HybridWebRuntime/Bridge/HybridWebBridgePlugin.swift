import Foundation
import HybridWebCore

/// A group of bridge methods and events under one namespace, for example `share`.
///
/// Pages call methods as `namespace.method` through the JavaScript SDK. A plugin is handed to
/// ``HybridWebSession/init(configuration:plugins:)``, which retains it until the session closes. A
/// stateless plugin may serve several sessions; a plugin that emits events or keeps per-page state
/// should serve one session and hold it weakly. Plugins must never retain the session.
///
/// ```swift
/// struct EchoPlugin: HybridWebBridgePlugin {
///     struct Message: Codable { var text: String }
///
///     let namespace = "echo"
///     let events = ["changed"]
///     var methods: [HybridWebBridgeMethod] {
///         [.typed("say") { (message: Message, _) in message }]
///     }
/// }
/// ```
@MainActor
public protocol HybridWebBridgePlugin {
    /// The namespace: a lower-case letter followed by up to 31 ASCII letters or digits.
    var namespace: String { get }
    /// The methods the plugin handles. Names follow `HybridWebBridgeNames/isValidMember(_:)`.
    var methods: [HybridWebBridgeMethod] { get }
    /// Events the plugin may emit, without the namespace, for example `["changed"]`.
    ///
    /// ``HybridWebSession/emit(_:)`` delivers only declared events.
    var events: [String] { get }

    /// The session was created with this plugin. Called once per session, after the bridge is set up.
    func didAttach(to session: HybridWebSession)
    /// A new main-frame document replaced the old one, or the web content process terminated.
    ///
    /// Requests of the old document have been cancelled. Reset per-page state such as buttons
    /// or interceptions the old page configured.
    func documentDidChange(in session: HybridWebSession)
    /// The session closed. Release everything tied to it; no call or hook follows.
    func didDetach(from session: HybridWebSession)
}

extension HybridWebBridgePlugin {
    public var events: [String] {
        []
    }

    public func didAttach(to session: HybridWebSession) {}

    public func documentDidChange(in session: HybridWebSession) {}

    public func didDetach(from session: HybridWebSession) {}
}

/// One bridge method: its name and handler.
///
/// Handlers run on the main actor. Throw `HybridWebBridgeError` to answer with a specific code;
/// `CancellationError` becomes `HybridWebBridgeErrorCode/cancelled` and any other error
/// `HybridWebBridgeErrorCode/internalError` without its description, so no internal detail reaches
/// the page. Handlers are cancelled when the request times out, the page navigates away or the
/// session closes; long-running work should check for cancellation.
public struct HybridWebBridgeMethod {
    /// The method name without the namespace.
    public let name: String
    package let handler: @MainActor (HybridWebBridgeCall) async throws -> HybridWebJSONValue

    private init(name: String, handler: @escaping @MainActor (HybridWebBridgeCall) async throws -> HybridWebJSONValue) {
        self.name = name
        self.handler = handler
    }

    /// A method that works on raw JSON parameters and results.
    public static func raw(
        _ name: String,
        _ handler: @escaping @MainActor (HybridWebBridgeCall) async throws -> HybridWebJSONValue
    ) -> Self {
        Self(name: name, handler: handler)
    }

    /// A method whose parameters decode to `Params` and whose result encodes from `Result`.
    ///
    /// Parameters that do not decode are answered with `HybridWebBridgeErrorCode/invalidParams`.
    /// Return `HybridWebJSONValue/null` for methods without a result.
    public static func typed<Params: Decodable, Result: Encodable>(
        _ name: String,
        _ handler: @escaping @MainActor (Params, HybridWebBridgeCall) async throws -> Result
    ) -> Self {
        Self(name: name) { call in
            let params = try call.decodeParams(Params.self)
            return try encode(try await handler(params, call))
        }
    }

    /// A method without parameters whose result encodes from `Result`. Parameters sent by the page are ignored.
    public static func typed<Result: Encodable>(
        _ name: String,
        _ handler: @escaping @MainActor (HybridWebBridgeCall) async throws -> Result
    ) -> Self {
        Self(name: name) { call in
            try encode(try await handler(call))
        }
    }

    private static func encode<Result: Encodable>(_ result: Result) throws -> HybridWebJSONValue {
        if let value = result as? HybridWebJSONValue {
            return value
        }
        do {
            return try HybridWebJSONValue(encoding: result)
        } catch {
            throw HybridWebBridgeError(.internalError, message: "Result is not JSON-encodable")
        }
    }
}

/// A method call from a page, after access rules granted it.
@MainActor
public struct HybridWebBridgeCall {
    /// The page's request identifier.
    public let requestID: String
    public let namespace: String
    public let method: String
    public let params: HybridWebJSONValue
    /// The calling frame's security origin as reported by WebKit, never as reported by the page.
    public let origin: HybridWebOrigin
    /// Whether the call came from the top-level document.
    public let isMainFrame: Bool
    /// The session the call came from; `nil` once it is gone.
    public private(set) weak var session: HybridWebSession?

    package init(
        request: HybridWebBridgeRequest,
        origin: HybridWebOrigin,
        isMainFrame: Bool,
        session: HybridWebSession?
    ) {
        requestID = request.id
        namespace = request.namespace
        method = request.method
        params = request.params
        self.origin = origin
        self.isMainFrame = isMainFrame
        self.session = session
    }

    /// `namespace.method`.
    public var qualifiedMethod: String {
        "\(namespace).\(method)"
    }

    /// Decodes the parameters.
    ///
    /// Missing parameters (`null`) decode as an empty object, so types whose members are all
    /// optional accept calls without parameters.
    ///
    /// - Throws: `HybridWebBridgeErrorCode/invalidParams` naming the first offending member.
    public func decodeParams<T: Decodable>(_ type: T.Type = T.self) throws(HybridWebBridgeError) -> T {
        do {
            return try params.decode(as: T.self)
        } catch let error as DecodingError {
            if params.isNull, let value = try? HybridWebJSONValue.object([:]).decode(as: T.self) {
                return value
            }
            throw HybridWebBridgeError(.invalidParams, message: Self.describe(error))
        } catch {
            throw HybridWebBridgeError(.invalidParams)
        }
    }

    /// Developer-facing description that names the member but never echoes values.
    private static func describe(_ error: DecodingError) -> String {
        let (path, problem): ([any CodingKey], String) = switch error {
        case .keyNotFound(let key, let context): (context.codingPath + [key], "is missing")
        case .typeMismatch(_, let context): (context.codingPath, "has the wrong type")
        case .valueNotFound(_, let context): (context.codingPath, "is null")
        case .dataCorrupted(let context): (context.codingPath, "is invalid")
        @unknown default: ([], "is invalid")
        }
        let name = path.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        return name.isEmpty ? "Parameters \(problem)" : "Parameter '\(name)' \(problem)"
    }
}

/// The host's business authorization, checked after access rules granted a call and before the
/// plugin runs. Access rules decide which pages may use the bridge at all; this decides, for
/// example, whether the signed-in user may use a method right now.
@MainActor
public protocol HybridWebBridgeAuthorizing: AnyObject {
    /// Return `false` to answer `HybridWebBridgeErrorCode/rejectedByHost`.
    func shouldAllow(_ call: HybridWebBridgeCall) async -> Bool
}
