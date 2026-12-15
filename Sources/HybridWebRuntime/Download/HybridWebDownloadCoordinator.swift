import Foundation
import HybridWebCore
import WebKit

/// Drives `WKDownload`s for a session and hands finished files to its download handler.
///
/// ``HybridWebDownloadPolicy/maxBytes`` is enforced three times: against the announced
/// `Content-Length`, while bytes arrive, and on the finished file. A download over the limit is
/// reported once as ``HybridWebError/downloadTooLarge(url:)``, after its partial file is removed.
/// Closing the session cancels the downloads in progress the same way: each is reported once, as
/// cancelled, after its partial file is removed.
@MainActor
final class HybridWebDownloadCoordinator: NSObject, WKDownloadDelegate {
    weak var session: HybridWebSession?
    private var active: [ObjectIdentifier: WKDownload] = [:]
    private var destinations: [ObjectIdentifier: URL] = [:]
    private var progressObservations: [ObjectIdentifier: NSKeyValueObservation] = [:]
    /// Downloads already reported as too large; their late WebKit callbacks only clean up.
    private var oversized: Set<ObjectIdentifier> = []
    /// Downloads cancelled for exceeding the limit while bytes arrived and not yet reported. Each is
    /// reported once its cancellation completes, or earlier if WebKit finishes or fails it first.
    private var cancelledForSize: Set<ObjectIdentifier> = []

    func adopt(_ download: WKDownload) {
        guard let session, session.canDownload else {
            download.cancel(nil)
            return
        }
        download.delegate = self
        active[ObjectIdentifier(download)] = download
        session.record(.download(url: HybridWebRedactedURL(download.originalRequest?.url), phase: .started))
    }

    /// Cancels every download in progress, removes its partial file and reports it to the handler.
    ///
    /// WebKit does not call the delegate for a download the app cancels, so this is the only report:
    /// ``HybridWebError/downloadTooLarge(url:)`` for a download already being cancelled for size,
    /// otherwise a ``HybridWebErrorCategory/cancelled`` error.
    func cancelAll() {
        let downloads = active
        let files = destinations
        let tooLarge = cancelledForSize
        active.removeAll()
        destinations.removeAll()
        progressObservations.removeAll()
        oversized.removeAll()
        cancelledForSize.removeAll()
        for (key, download) in downloads {
            let destination = files[key]
            if let destination {
                Self.removeFile(destination)
            }
            // A download that finishes before the cancellation reaches WebKit writes its file again.
            download.cancel { _ in
                if let destination {
                    Self.removeFile(destination)
                }
            }
            reportCancelled(download, tooLarge: tooLarge.contains(key))
        }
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
            // Closing the session while the handler chose a destination already cancelled and
            // reported the download; WebKit would still create the file.
            guard let self, self.active[key] != nil else {
                completionHandler(nil)
                return
            }
            if let destination {
                self.destinations[key] = destination
                if let maxBytes {
                    self.observeProgress(of: download, maxBytes: maxBytes)
                }
            }
            completionHandler(destination)
        }
    }

    func download(
        _ download: WKDownload,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @MainActor @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        HybridWebAuthenticationDispatcher.answer(challenge, in: session, completionHandler: completionHandler)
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
        let isOverLimit = session.configuration.downloads.maxBytes.map { maxBytes in
            destination.flatMap(Self.fileSize(at:)).map { $0 > maxBytes } ?? false
        } ?? false
        // Bytes may arrive faster than progress is reported, so the finished file is checked as well.
        if cancelledForSize.remove(key) != nil || isOverLimit {
            if let destination {
                Self.removeFile(destination)
            }
            reportTooLarge(download)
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
        if cancelledForSize.remove(key) != nil {
            if let destination {
                Self.removeFile(destination)
            }
            reportTooLarge(download)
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

    /// Cancels a download that grew past the limit, then removes its file and reports it.
    ///
    /// WebKit does not call the delegate for a download the app cancels: only the cancellation's
    /// completion handler runs. A download that finishes or fails before the cancellation reaches
    /// WebKit still gets that callback first, which reports it instead.
    private func downloadExceededLimit(_ key: ObjectIdentifier) {
        guard let download = active[key], !cancelledForSize.contains(key) else { return }
        progressObservations[key] = nil
        cancelledForSize.insert(key)
        download.cancel { [weak self] _ in
            self?.downloadCancelledForSize(key)
        }
    }

    private func downloadCancelledForSize(_ key: ObjectIdentifier) {
        guard cancelledForSize.remove(key) != nil, let download = active[key] else { return }
        if let destination = destinations.removeValue(forKey: key) {
            Self.removeFile(destination)
        }
        reportTooLarge(download)
    }

    /// Refuses a download whose announced length is over the limit, before any file exists.
    private func stopAsTooLarge(_ download: WKDownload) {
        oversized.insert(ObjectIdentifier(download))
        reportTooLarge(download)
    }

    /// Reports `download` as too large. Called once per download, after its file is gone.
    private func reportTooLarge(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        progressObservations[key] = nil
        guard active.removeValue(forKey: key) != nil, let session else { return }
        let url = download.originalRequest?.url
        session.record(.download(url: HybridWebRedactedURL(url), phase: .failed))
        session.downloadHandler?.downloadDidFail(.downloadTooLarge(url: url), session: session)
    }

    private func reportCancelled(_ download: WKDownload, tooLarge: Bool) {
        guard let session else { return }
        let url = download.originalRequest?.url
        let error = tooLarge
            ? HybridWebError.downloadTooLarge(url: url)
            : HybridWebError(
                category: .cancelled,
                domain: NSURLErrorDomain,
                code: NSURLErrorCancelled,
                failingURL: HybridWebRedactedURL(url)
            )
        session.record(.download(url: HybridWebRedactedURL(url), phase: tooLarge ? .failed : .cancelled))
        session.downloadHandler?.downloadDidFail(error, session: session)
    }

    private static func fileSize(at url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    private static func removeFile(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
