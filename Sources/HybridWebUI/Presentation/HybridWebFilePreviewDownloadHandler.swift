import HybridWebCore
import HybridWebRuntime
import QuickLook
import UIKit

/// Saves downloads into a private temporary directory and previews them with Quick Look.
///
/// Call ``removeDownloadedFiles()`` when the files are no longer needed; the system may also purge
/// the directory at any time.
@MainActor
public final class HybridWebFilePreviewDownloadHandler: NSObject, HybridWebDownloadHandling {
    public weak var presentingViewController: UIViewController?
    /// Called after a download finished, before the preview is shown.
    public var onFinish: ((URL) -> Void)?
    /// Called when a download failed.
    public var onFailure: ((HybridWebError) -> Void)?
    /// Whether finished downloads are shown with Quick Look.
    public var previewsFinishedDownloads = true

    /// Directory receiving the files of this handler.
    public let directory: URL
    /// The controller that created this handler as its built-in one; `nil` once it is gone.
    package weak var owningController: HybridWebViewController? {
        didSet { isCreatedByController = true }
    }
    /// Whether a ``HybridWebViewController`` created this handler, as opposed to a host.
    package private(set) var isCreatedByController = false
    private var previewItems: [URL] = []

    public init(presentingViewController: UIViewController?) {
        self.presentingViewController = presentingViewController
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HybridWebDownloads", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        super.init()
    }

    public func destination(
        forSuggestedFilename filename: String,
        response: URLResponse,
        session: HybridWebSession
    ) async -> URL? {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        return Self.uniqueURL(for: Self.sanitized(filename), in: directory)
    }

    public func downloadDidFinish(at fileURL: URL, session: HybridWebSession) {
        onFinish?(fileURL)
        guard previewsFinishedDownloads else { return }
        preview(fileURL)
    }

    public func downloadDidFail(_ error: HybridWebError, session: HybridWebSession) {
        onFailure?(error)
    }

    /// Shows `fileURL` with Quick Look from the presenting view controller.
    public func preview(_ fileURL: URL) {
        guard let presenter = presentingViewController, presenter.viewIfLoaded?.window != nil else { return }
        previewItems = [fileURL]
        let controller = QLPreviewController()
        controller.dataSource = self
        presenter.present(controller, animated: true)
    }

    /// Deletes every file this handler saved.
    public func removeDownloadedFiles() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The last path component without directory separators or a leading dot.
    static func sanitized(_ filename: String) -> String {
        var name = (filename as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        while name.hasPrefix(".") {
            name.removeFirst()
        }
        return name.isEmpty ? "download" : name
    }

    /// `name`, or `name-2.ext`, `name-3.ext`, ... when the file exists.
    static func uniqueURL(for filename: String, in directory: URL) -> URL {
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var candidate = directory.appendingPathComponent(filename)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            candidate = directory.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }
}

extension HybridWebFilePreviewDownloadHandler: QLPreviewControllerDataSource {
    public nonisolated func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
        MainActor.assumeIsolated { previewItems.count }
    }

    public nonisolated func previewController(
        _ controller: QLPreviewController,
        previewItemAt index: Int
    ) -> any QLPreviewItem {
        MainActor.assumeIsolated { previewItems[index] as NSURL }
    }
}
