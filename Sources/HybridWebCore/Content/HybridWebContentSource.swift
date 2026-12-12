import Foundation

/// What a session loads first. Exactly one source per session; there is no implicit priority
/// between alternative inputs.
public enum HybridWebContentSource: Sendable, Equatable {
    /// A remote request. Header providers may add fields before it is sent.
    case request(URLRequest)
    /// An HTML string. `baseURL` resolves relative links and determines the document origin;
    /// `nil` gives the document an opaque origin.
    case html(String, baseURL: URL?)
    /// A local file. WebKit may read files only inside `readAccessURL`, which must contain `fileURL`.
    case fileURL(URL, readAccessURL: URL)
    /// In-memory data with an explicit MIME type and text encoding.
    case data(Data, mimeType: String, characterEncodingName: String, baseURL: URL)
    /// A document served from memory by a custom-scheme host, for example test fixtures or a playground.
    case virtualHost(HybridWebVirtualHost, path: String)

    /// Convenience for `.request` from a URL.
    public static func url(_ url: URL) -> HybridWebContentSource {
        .request(URLRequest(url: url))
    }

    /// The URL the session navigates to first, when there is one.
    public var initialURL: URL? {
        switch self {
        case .request(let request): request.url
        case .html(_, let baseURL): baseURL
        case .fileURL(let url, _): url
        case .data(_, _, _, let baseURL): baseURL
        case .virtualHost(let host, let path): host.url(forPath: path)
        }
    }

    /// The virtual host this source needs registered, if any.
    public var virtualHost: HybridWebVirtualHost? {
        if case .virtualHost(let host, _) = self { return host }
        return nil
    }

    /// Whether reloading this source cannot repeat a side effect on a server.
    ///
    /// Only idempotent content is reloaded automatically after the web content process terminates.
    public var isIdempotent: Bool {
        switch self {
        case .request(let request):
            let method = (request.httpMethod ?? "GET").uppercased()
            return method == "GET" || method == "HEAD"
        case .html, .fileURL, .data, .virtualHost:
            return true
        }
    }
}

/// An origin served entirely from memory through a custom URL scheme.
///
/// WebKit cannot intercept `http` or `https`, so the scheme must be custom, for example
/// `app-playground`. Every page served by the host shares the origin `scheme://host`.
public struct HybridWebVirtualHost: Sendable, Equatable {
    /// Lower-cased custom scheme.
    public let scheme: String
    /// Lower-cased host name.
    public let host: String
    /// Resources keyed by absolute path, for example `/index.html`.
    public let resources: [String: HybridWebVirtualResource]

    /// Creates a virtual host.
    ///
    /// - Returns: `nil` when `scheme` is reserved by WebKit (`http`, `https`, `file`, `about`, `data`,
    ///   `blob`, `javascript`, `ws`, `wss`) or is not a valid scheme name, or when `host` is empty.
    public init?(scheme: String, host: String, resources: [String: HybridWebVirtualResource]) {
        let scheme = scheme.lowercased()
        let host = host.lowercased()
        guard
            !Self.reservedSchemes.contains(scheme),
            scheme.range(of: "^[a-z][a-z0-9+.-]*$", options: .regularExpression) != nil,
            !host.isEmpty
        else { return nil }
        self.scheme = scheme
        self.host = host
        self.resources = resources
    }

    /// The origin shared by every resource of this host.
    public var origin: HybridWebOrigin? {
        HybridWebOrigin(scheme: scheme, host: host)
    }

    /// The URL of a resource path.
    public func url(forPath path: String) -> URL? {
        let normalized = path.hasPrefix("/") ? path : "/" + path
        return URL(string: "\(scheme)://\(host)\(normalized)")
    }

    /// The resource for a URL served by this host, or `nil` when the URL belongs elsewhere or is unknown.
    public func resource(for url: URL) -> HybridWebVirtualResource? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == host else { return nil }
        let path = url.path.isEmpty ? "/" : url.path
        return resources[path]
    }

    private static let reservedSchemes: Set<String> = [
        "http", "https", "file", "about", "data", "blob", "javascript", "ws", "wss",
    ]
}

/// A resource served by ``HybridWebVirtualHost``.
public struct HybridWebVirtualResource: Sendable, Equatable {
    public var data: Data
    public var mimeType: String
    public var textEncodingName: String?

    public init(data: Data, mimeType: String, textEncodingName: String? = nil) {
        self.data = data
        self.mimeType = mimeType
        self.textEncodingName = textEncodingName
    }

    /// A UTF-8 HTML document.
    public static func html(_ html: String) -> HybridWebVirtualResource {
        HybridWebVirtualResource(data: Data(html.utf8), mimeType: "text/html", textEncodingName: "utf-8")
    }
}
