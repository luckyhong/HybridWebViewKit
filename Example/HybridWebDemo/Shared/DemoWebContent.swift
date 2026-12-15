import Foundation
import HybridWebViewKit

/// Loads the bundled web pages and their shared style sheet and script.
///
/// Every page links `/assets/demo.css` and `/assets/demo.js`. Virtual hosts and the local server both
/// serve them under that path, so the pages look and behave the same whichever way they are loaded.
enum DemoWebContent {
    static func data(named name: String) throws -> Data {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        guard let url = Bundle.main.url(forResource: base, withExtension: ext) else {
            throw DemoError.missingResource(name)
        }
        return try Data(contentsOf: url)
    }

    static func text(named name: String) throws -> String {
        guard let text = String(bytes: try data(named: name), encoding: .utf8) else {
            throw DemoError.missingResource(name)
        }
        return text
    }

    /// A virtual host that serves `page` as `/index.html`, plus the shared assets and `extraPages`.
    /// `{{KEY}}` placeholders in the pages are replaced with the HTML-escaped `values`.
    ///
    /// A virtual host gives bundled pages a real, stable origin such as `demo-bridge://playground`,
    /// which access rules can trust.
    static func virtualHost(
        scheme: String,
        host: String,
        page: String,
        extraPages: [String: String] = [:],
        values: [String: String] = [:]
    ) throws -> HybridWebVirtualHost {
        var resources: [String: HybridWebVirtualResource] = [
            "/index.html": try html(named: page, values: values),
            "/assets/demo.css": HybridWebVirtualResource(data: try data(named: "demo.css"), mimeType: "text/css", textEncodingName: "utf-8"),
            "/assets/demo.js": HybridWebVirtualResource(data: try data(named: "demo.js"), mimeType: "text/javascript", textEncodingName: "utf-8"),
        ]
        for (path, name) in extraPages {
            resources[path] = try html(named: name, values: values)
        }
        guard let virtualHost = HybridWebVirtualHost(scheme: scheme, host: host, resources: resources) else {
            throw DemoError.missingResource("\(scheme)://\(host)")
        }
        return virtualHost
    }

    private static func html(named name: String, values: [String: String]) throws -> HybridWebVirtualResource {
        var text = try text(named: name)
        for (key, value) in values {
            text = text.replacingOccurrences(of: "{{\(key)}}", with: escapeHTML(value))
        }
        return .html(text)
    }

    static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}

extension HybridWebSessionConfiguration {
    /// Settings every demo shares: its event sink, the app's appearance and, in debug builds, Safari
    /// Web Inspector.
    ///
    /// Browser and hybrid sessions render pages light by default, because most remote pages were not
    /// designed for dark mode. The demo pages were, so they follow the app.
    mutating func applyDemoDefaults(eventSink: DemoEventSink) {
        observability = eventSink
        appearance = .followsHost(documentAdapter: nil)
        #if DEBUG
        debug.isInspectable = true
        #endif
    }
}
