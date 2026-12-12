import Foundation
import HybridWebCore
import HybridWebRuntime

/// `router`: leaving the page through the app.
///
/// | Method | Parameters | Result |
/// |---|---|---|
/// | `router.open` | `{"url"}` | `{"handled": Bool}`: the session's `HybridWebRouteHandling` decides |
/// | `router.openExternal` | `{"url"}` | `{"opened": Bool}`: http(s) or a scheme in `allowedExternalSchemes` |
///
/// `open` is unsupported without a route handler. Host business rules (for example payment pages)
/// belong in the session's `HybridWebSession/bridgeAuthorizer`.
@MainActor
public final class HybridWebRouterPlugin: HybridWebBridgePlugin {
    public let namespace = "router"

    public init() {}

    private struct Params: Decodable {
        var url: String
    }

    private struct HandledResult: Encodable {
        var handled: Bool
    }

    private struct OpenedResult: Encodable {
        var opened: Bool
    }

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("open") { (params: Params, call) in
                guard let session = call.session else { throw HybridWebBridgeError(.cancelled) }
                guard let handler = session.routeHandler else {
                    throw HybridWebBridgeError(.unsupported, message: "No route handler")
                }
                let url = try Self.url(params.url)
                return HandledResult(handled: handler.route(url, from: session))
            },
            .typed("openExternal") { (params: Params, call) in
                guard let session = call.session else { throw HybridWebBridgeError(.cancelled) }
                let url = try Self.url(params.url)
                let scheme = url.scheme?.lowercased() ?? ""
                let allowed = ["http", "https"].contains(scheme)
                    || session.configuration.navigation.allowedExternalSchemes.contains(scheme)
                guard allowed else {
                    throw HybridWebBridgeError(.rejectedByHost, message: "Scheme not allowed")
                }
                return OpenedResult(opened: await session.externalURLOpener.open(url))
            },
        ]
    }

    private static func url(_ string: String) throws(HybridWebBridgeError) -> URL {
        guard string.count <= 4096, let url = URL(string: string), url.scheme != nil else {
            throw HybridWebBridgeError(.invalidParams, message: "Parameter 'url' must be an absolute URL")
        }
        return url
    }
}
