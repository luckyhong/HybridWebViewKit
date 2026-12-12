import Foundation
import HybridWebCore
import WebKit

/// Serves the resources of ``HybridWebVirtualHost``s registered for one custom scheme.
///
/// Resources are in memory, so every task is answered synchronously inside `start` and there is no
/// window in which WebKit could stop a task that is still being written.
@MainActor
final class HybridWebVirtualHostSchemeHandler: NSObject, WKURLSchemeHandler {
    private let hosts: [HybridWebVirtualHost]

    init(hosts: [HybridWebVirtualHost]) {
        self.hosts = hosts
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        guard let resource = hosts.lazy.compactMap({ $0.resource(for: url) }).first else {
            respond(to: urlSchemeTask, url: url, status: 404, data: Data(), mimeType: "text/plain", encoding: "utf-8")
            return
        }
        respond(
            to: urlSchemeTask,
            url: url,
            status: 200,
            data: resource.data,
            mimeType: resource.mimeType,
            encoding: resource.textEncodingName
        )
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        // Tasks complete synchronously in `start`; nothing is left to stop.
    }

    private func respond(
        to task: any WKURLSchemeTask,
        url: URL,
        status: Int,
        data: Data,
        mimeType: String,
        encoding: String?
    ) {
        let contentType = encoding.map { "\(mimeType); charset=\($0)" } ?? mimeType
        let headers = [
            "Content-Type": contentType,
            "Content-Length": String(data.count),
            "Cache-Control": "no-store",
        ]
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
        guard let response else {
            task.didFailWithError(URLError(.cannotParseResponse))
            return
        }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }
}
