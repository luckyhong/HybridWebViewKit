import Foundation
import HybridWebCore
import HybridWebRuntime

/// `file.download {"url"}`: downloads a file through the session, which hands it to the session's
/// `HybridWebDownloadHandling` (for example to preview it). Result: `{"started": Bool}`.
///
/// Unsupported when the session's download policy is off or no download handler is set. Plain
/// `http` follows the session's insecure-HTTP policy.
@MainActor
public final class HybridWebFilePlugin: HybridWebBridgePlugin {
    public let namespace = "file"

    public init() {}

    private struct Params: Decodable {
        var url: String
    }

    private struct Result: Encodable {
        var started: Bool
    }

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("download") { (params: Params, call) in
                guard let session = call.session else { throw HybridWebBridgeError(.cancelled) }
                let url = try HybridWebParameterRules.webURL(params.url, "url")
                if url.scheme?.lowercased() == "http",
                   !session.configuration.navigation.insecureHTTP.allows(host: url.host) {
                    throw HybridWebBridgeError(.rejectedByHost, message: "Insecure HTTP is not allowed")
                }
                guard session.acceptsDownloads else {
                    throw HybridWebBridgeError(.unsupported, message: "Downloads are not available")
                }
                return Result(started: await session.startDownload(from: url))
            },
        ]
    }
}
