import Foundation

/// Builds a complete local HTML document around a fragment, with a restrictive Content Security Policy.
///
/// Use it for agreements, rich text from a server and similar local documents. Styles and scripts
/// supplied by the host receive a per-document nonce; scripts embedded in `bodyHTML` never run, even
/// when the session allows content JavaScript, unless the policy is relaxed explicitly.
public struct HybridWebHTMLDocument: Sendable, Equatable {
    /// The document title. Escaped before insertion.
    public var title: String?
    /// The body markup, inserted as is. It is the host's content; the policy below limits what it can do.
    public var bodyHTML: String
    /// Style sheets inserted as `<style nonce>` elements, in order.
    public var styleSheets: [String]
    /// Scripts inserted as `<script nonce>` elements at the end of the body, in order.
    public var scripts: [String]
    /// The `lang` attribute of `<html>`, for example `zh-Hans`.
    public var language: String?
    public var viewport: HybridWebViewport
    public var contentSecurityPolicy: HybridWebContentSecurityPolicy

    public init(
        title: String? = nil,
        bodyHTML: String,
        styleSheets: [String] = [],
        scripts: [String] = [],
        language: String? = nil,
        viewport: HybridWebViewport = .deviceWidth(allowsZoom: false),
        contentSecurityPolicy: HybridWebContentSecurityPolicy = HybridWebContentSecurityPolicy()
    ) {
        self.title = title
        self.bodyHTML = bodyHTML
        self.styleSheets = styleSheets
        self.scripts = scripts
        self.language = language
        self.viewport = viewport
        self.contentSecurityPolicy = contentSecurityPolicy
    }

    /// Renders the document with a fresh random nonce.
    public func render() -> String {
        render(nonce: Self.makeNonce())
    }

    /// Renders the document with `nonce`. Exposed for deterministic tests; production code should use ``render()``.
    public func render(nonce: String) -> String {
        let policy = contentSecurityPolicy.header(nonce: nonce, hasScripts: !scripts.isEmpty)
        var head = [
            #"<meta charset="utf-8">"#,
            #"<meta name="viewport" content="\#(Self.escapeAttribute(viewport.content))">"#,
            #"<meta http-equiv="Content-Security-Policy" content="\#(Self.escapeAttribute(policy))">"#,
        ]
        if let title {
            head.append("<title>\(Self.escapeText(title))</title>")
        }
        head += styleSheets.map { #"<style nonce="\#(nonce)">\#($0)</style>"# }
        let scriptTags = scripts.map { #"<script nonce="\#(nonce)">\#($0)</script>"# }
        let lang = language.map { #" lang="\#(Self.escapeAttribute($0))""# } ?? ""
        return """
        <!DOCTYPE html>
        <html\(lang)>
        <head>
        \(head.joined(separator: "\n"))
        </head>
        <body>
        \(bodyHTML)
        \(scriptTags.joined(separator: "\n"))
        </body>
        </html>
        """
    }

    /// A random base64 nonce with 128 bits of entropy.
    public static func makeNonce() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Data(bytes).base64EncodedString()
    }

    static func escapeText(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    static func escapeAttribute(_ text: String) -> String {
        escapeText(text)
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}

/// The viewport meta tag.
public enum HybridWebViewport: Sendable, Equatable {
    /// `width=device-width, initial-scale=1`, optionally preventing zoom.
    case deviceWidth(allowsZoom: Bool)
    /// A custom `content` value.
    case custom(String)

    var content: String {
        switch self {
        case .deviceWidth(let allowsZoom):
            allowsZoom
                ? "width=device-width, initial-scale=1"
                : "width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no"
        case .custom(let content):
            content
        }
    }
}

/// The Content Security Policy of a ``HybridWebHTMLDocument``.
///
/// The default allows images, media and fonts from anywhere (rich text usually links to a CDN) and
/// `style` attributes, and nothing else: no network requests from scripts, no frames, no plugins,
/// no form submissions.
public struct HybridWebContentSecurityPolicy: Sendable, Equatable {
    public var allowsRemoteImages: Bool
    public var allowsRemoteMedia: Bool
    /// Whether `style="..."` attributes and `<style>` elements without the nonce apply. Rich text
    /// from editors depends on them.
    public var allowsInlineStyles: Bool
    /// Whether `https` iframes (for example embedded videos) may load.
    public var allowsSecureFrames: Bool
    /// Extra directives appended verbatim, for example `connect-src https://api.example.com`.
    public var additionalDirectives: [String]

    public init(
        allowsRemoteImages: Bool = true,
        allowsRemoteMedia: Bool = true,
        allowsInlineStyles: Bool = true,
        allowsSecureFrames: Bool = false,
        additionalDirectives: [String] = []
    ) {
        self.allowsRemoteImages = allowsRemoteImages
        self.allowsRemoteMedia = allowsRemoteMedia
        self.allowsInlineStyles = allowsInlineStyles
        self.allowsSecureFrames = allowsSecureFrames
        self.additionalDirectives = additionalDirectives
    }

    /// The policy string for a document using `nonce`.
    public func header(nonce: String, hasScripts: Bool) -> String {
        let local = "data: blob:"
        var directives = [
            "default-src 'none'",
            "img-src \(allowsRemoteImages ? "https: http: \(local)" : local)",
            "media-src \(allowsRemoteMedia ? "https: http: \(local)" : local)",
            "font-src https: data:",
            // A nonce disables 'unsafe-inline' in modern engines, so inline styles use one or the other.
            "style-src \(allowsInlineStyles ? "'unsafe-inline' https:" : "'nonce-\(nonce)'")",
            "script-src \(hasScripts ? "'nonce-\(nonce)'" : "'none'")",
            "frame-src \(allowsSecureFrames ? "https:" : "'none'")",
            "form-action 'none'",
            "base-uri 'none'",
            "object-src 'none'",
        ]
        directives += additionalDirectives
        return directives.joined(separator: "; ")
    }
}
