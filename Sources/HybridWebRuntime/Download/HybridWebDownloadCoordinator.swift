import Foundation
import HybridWebCore
import WebKit

/// Drives `WKDownload`s for a session and hands finished files to its download handler.
///
/// ``HybridWebDownloadPolicy/maxBytes`` is enforced three times: against the announced
/// `Content-Length`, while bytes arrive, and on the finished file. A download over the limit is
/// reported once as ``HybridWebError/downloadTooLarge(url:)`` and its file is removed.
@MainActor
final class HybridWebDownloadCoordinator: NSObject, WKDownloadDelegate {
    weak var session: HybridWebSession?
    private var active: [ObjectIdentifier: WKDownload] = [:]
    private var destinations: [ObjectIdentifier: URL] = [:]
    private var progressObservations: [ObjectIdentifier: NSKeyValueObservation] = [:]
    /// Downloads stopped for exceeding the limit; their late WebKit callbacks only clean up.
    private var oversized: Set<ObjectIdentifier> = []

    func adopt(_ download: WKDownload) {
        guard let session, session.canDownload else {
            download.cancel(nil)
            return
        }
        download.delegate = self
        active[ObjectIdentifier(download)] = download
        session.record(.download(url: HybridWebRedactedURL(download.originalRequest?.url), phase: .started))
    }

    func cancelAll() {
        let downloads = active.values
        active.removeAll()
        destinations.removeAll()
        progressObservations.removeAll()
        oversized.removeAll()
        downloads.forEach { $0.cancel(nil) }
    }

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping @MainActor @Sendable (URL?) -> Void
    ) {
        guard let session, let handler = session.downloadHandler else {
            completionHandler(nil)
            return
        }
        let maxBytes = session.configuration.downloads.maxBytes
        if let maxBytes, response.expectedContentLength > maxBytes {
            stopAsTooLarge(download)
            completionHandler(nil)
            return
        }
        let key = ObjectIdentifier(download)
        Task { @MainActor [weak self, weak session, weak handler] in
            guard let session, let handler else {
                completionHandler(nil)
                return
            }
            let destination = await handler.destination(
                forSuggestedFilename: suggestedFilename,
                response: response,
                session: session
            )
            if let self, let destination {
                self.destinations[key] = destination
                if let maxBytes {
                    self.observeProgress(of: download, maxBytes: maxBytes)
                }
            }
            completionHandler(destination)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        progressObservations[key] = nil
        let destination = destinations.removeValue(forKey: key)
        if oversized.remove(key) != nil {
            if let destination {
                Self.removeFile(destination)
            }
            return
        }
        guard active[key] != nil, let session else { return }
        if let maxBytes = session.configuration.downloads.maxBytes, let destination,
           let size = Self.fileSize(at: destination), size > maxBytes {
            // The bytes arrived faster than progress was reported.
            stopAsTooLarge(download)
            oversized.remove(key)
            Self.removeFile(destination)
            return
        }
        active[key] = nil
        session.record(.download(url: HybridWebRedactedURL(download.originalRequest?.url), phase: .finished))
        if let destination {
            session.downloadHandler?.downloadDidFinish(at: destination, session: session)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        let key = ObjectIdentifier(download)
        progressObservations[key] = nil
        let destination = destinations.removeValue(forKey: key)
        if oversized.remove(key) != nil {
            if let destination {
                Self.removeFile(destination)
            }
            return
        }
        guard active.removeValue(forKey: key) != nil, let session else { return }
        let failure = HybridWebError(error)
        let phase: HybridWebDownloadPhase = failure.category == .cancelled ? .cancelled : .failed
        session.record(.download(url: HybridWebRedactedURL(download.originalRequest?.url), phase: phase))
        session.downloadHandler?.downloadDidFail(failure, session: session)
    }

    // MARK: - Size limit

    private func observeProgress(of download: WKDownload, maxBytes: Int64) {
        let key = ObjectIdentifier(download)
        progressObservations[key] = download.progress.observe(\.completedUnitCount) { [weak self] progress, _ in
            let received = progress.completedUnitCount
            guard received > maxBytes else { return }
            let coordinator = self
            Task { @MainActor in
                coordinator?.downloadExceededLimit(key)
            }
        }
    }

    private func downloadExceededLimit(_ key: ObjectIdentifier) {
        guard let download = active[key], !oversized.contains(key) else { return }
        stopAsTooLarge(download)
        download.cancel(nil)
    }

    /// Reports `download` as too large exactly once and marks it so later callbacks only clean up.
    private func stopAsTooLarge(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        progressObservations[key] = nil
        oversized.insert(key)
        guard active.removeValue(forKey: key) != nil, let session else { return }
        let url = download.originalRequest?.url
        session.record(.download(url: HybridWebRedactedURL(url), phase: .failed))
        session.downloadHandler?.downloadDidFail(.downloadTooLarge(url: url), session: session)
    }

    private static func fileSize(at url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    private static func removeFile(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
