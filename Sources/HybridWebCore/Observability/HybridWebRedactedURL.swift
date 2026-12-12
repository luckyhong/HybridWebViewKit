import Foundation

/// A URL reduced to what is safe to log: scheme, host, port and path.
///
/// Queries, fragments and user info are dropped because they routinely carry tokens and personal
/// data. Local file paths keep only the file name; `data:`, `blob:` and similar URLs keep only the scheme.
public struct HybridWebRedactedURL: Sendable, Hashable, CustomStringConvertible {
    /// The redacted form, for example `https://example.com/a/b`.
    public let description: String

    /// Redacts `url`. `nil` becomes `"(none)"`.
    public init(_ url: URL?) {
        description = Self.redact(url)
    }

    private static func redact(_ url: URL?) -> String {
        guard let url else { return "(none)" }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              let scheme = components.scheme?.lowercased() else {
            return "(invalid)"
        }
        if scheme == "file" {
            let name = url.lastPathComponent
            return name.isEmpty ? "file://" : "file://…/\(name)"
        }
        // `URL.host` keeps internationalized names in punycode, unlike `URLComponents.host`.
        guard let host = url.absoluteURL.host, !host.isEmpty else {
            return "\(scheme):"
        }
        var result = "\(scheme)://\(host.lowercased())"
        if let port = components.port, port != HybridWebOrigin.defaultPort(forScheme: scheme) {
            result += ":\(port)"
        }
        result += components.percentEncodedPath
        return result
    }
}
