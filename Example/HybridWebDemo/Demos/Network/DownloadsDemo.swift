import HybridWebViewKit
import UIKit

extension Demo {
    /// Downloads with a size limit, previewed with Quick Look.
    static let downloads = Demo(
        id: "downloads",
        category: .networkAndStorage,
        title: "Downloads",
        summary: "Attachments, the download attribute and a size limit",
        symbolName: "arrow.down.circle",
        tint: .green,
        overview: """
        Downloads are off by default. With a download policy, attachments and links with the download \
        attribute are saved by the session and handed to its download handler. \
        HybridWebFilePreviewDownloadHandler shows them with Quick Look. A size limit cancels larger files \
        and reports downloadTooLarge.
        """,
        steps: [
            "Download the PDF: it opens in Quick Look when it finishes.",
            "Download the text file and the CSV file with the download attribute.",
            "Download the large file: it exceeds the 1 MB limit and is cancelled.",
            "Open the event log to follow each download's phases.",
        ],
        apis: [
            "HybridWebDownloadPolicy(isEnabled:maxBytes:)",
            "HybridWebDownloadHandling",
            "HybridWebFilePreviewDownloadHandler",
            "HybridWebError.downloadTooLarge(url:)",
            "HybridWebEvent.download(url:phase:)",
        ],
        sourceFile: "Demos/Network/DownloadsDemo.swift",
        makeViewController: DownloadsDemo.make
    )
}

enum DownloadsDemo {
    static let maxBytes: Int64 = 1_024 * 1_024

    @MainActor
    static func make(context: DemoContext) async throws -> UIViewController {
        registerFiles(on: context.server)
        context.server.route("/downloads/") { _ in .page("downloads.html") }
        let url = try await context.serverURL().appendingPathComponent("downloads/")

        var configuration = HybridWebSessionConfiguration.browser(url, title: .fixedThenPage("Downloads"))
        configuration.applyDemoDefaults(eventSink: context.eventSink(for: .downloads))
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        // Downloads are off by default. Larger files are cancelled and reported as `downloadTooLarge`.
        configuration.downloads = HybridWebDownloadPolicy(isEnabled: true, maxBytes: maxBytes)

        let controller = try HybridWebViewController(configuration: configuration)
        // The controller installs a Quick Look handler by itself when downloads are on. This one also
        // explains failures; set your own handler before the controller loads its view.
        let handler = HybridWebFilePreviewDownloadHandler(presentingViewController: controller)
        handler.onFailure = { [weak controller] error in
            let isTooLarge = error.domain == HybridWebError.downloadErrorDomain && error.code == HybridWebError.downloadTooLargeCode
            DemoChrome.showAlert(
                title: isTooLarge ? "File Too Large" : "Download Failed",
                message: isTooLarge
                    ? "The file is larger than the session's limit of \(ByteCountFormatter.string(fromByteCount: maxBytes, countStyle: .file))."
                    : "\(error)",
                from: controller
            )
        }
        controller.session.downloadHandler = handler
        DemoChrome.install(on: controller, demo: .downloads, context: context)
        context.keepAlive([handler], whileOpen: controller.session) {
            handler.removeDownloadedFiles()
        }
        return controller
    }

    /// Serves the demo files under `/files/`.
    @MainActor
    static func registerFiles(on server: DemoLocalServer) {
        server.route("/files/guide.pdf") { _ in
            .attachment(makeGuidePDF(), fileName: "HybridWebViewKit Guide.pdf", mimeType: "application/pdf")
        }
        server.route("/files/notes.txt") { _ in
            let text = (1...40).map { "Line \($0): Field notes exported by the demo server." }.joined(separator: "\n")
            return .attachment(Data(text.utf8), fileName: "notes.txt", mimeType: "text/plain; charset=utf-8")
        }
        server.route("/files/trips.csv") { _ in
            let csv = "date,place,distance_km\n2026-04-12,Lakeside,6.5\n2026-05-03,Ridge Trail,11.2\n2026-06-21,Old Town,3.8\n"
            return DemoHTTPResponse(
                status: 200,
                headers: [("Content-Type", "text/csv; charset=utf-8"), ("X-Content-Type-Options", "nosniff")],
                body: Data(csv.utf8)
            )
        }
        server.route("/files/large-log.txt") { _ in
            // Plain text keeps the simulator from asking QuickLook about an unknown type, which is slow.
            let line = Data("0123456789 large demo log line for the size limit .................................\n".utf8)
            var data = Data(capacity: 3 * 1_024 * 1_024)
            while data.count < 3 * 1_024 * 1_024 {
                data.append(line)
            }
            return .attachment(data, fileName: "large-log.txt", mimeType: "text/plain; charset=utf-8")
        }
    }

    /// A two-page PDF drawn at runtime, so the app bundles no binary sample files.
    @MainActor
    private static func makeGuidePDF() -> Data {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 30, weight: .bold),
            .foregroundColor: UIColor.black,
        ]
        let bodyAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 14),
            .foregroundColor: UIColor.darkGray,
        ]
        let sections = [
            ("Session modes", "Browser, local document and hybrid. A session never upgrades its mode."),
            ("The bridge", "Typed plugins, access rules per origin, frame and method, and stable error codes."),
        ]
        return renderer.pdfData { context in
            for (index, section) in sections.enumerated() {
                context.beginPage()
                UIColor.systemBlue.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).setFill()
                UIBezierPath(rect: CGRect(x: 0, y: 0, width: page.width, height: 12)).fill()
                ("HybridWebViewKit Guide" as NSString).draw(at: CGPoint(x: 56, y: 72), withAttributes: titleAttributes)
                ("Page \(index + 1) · \(section.0)" as NSString).draw(
                    at: CGPoint(x: 56, y: 124),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 18, weight: .semibold), .foregroundColor: UIColor.black]
                )
                (section.1 as NSString).draw(in: CGRect(x: 56, y: 160, width: page.width - 112, height: 200), withAttributes: bodyAttributes)
            }
        }
    }
}
