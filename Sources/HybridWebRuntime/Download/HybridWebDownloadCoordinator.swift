import HybridWebCore
import WebKit

/// Drives `WKDownload`s for a session and hands finished files to its download handler.
@MainActor
final class HybridWebDownloadCoordinator: NSObject, WKDownloadDelegate {
    weak var session: HybridWebSession?
    private var active: [ObjectIdentifier: WKDownload] = [:]
    private var destinations: [ObjectIdentifier: URL] = [:]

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
        if let maxBytes = session.configuration.downloads.maxBytes,
           response.expectedContentLength > maxBytes {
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
            self?.destinations[key] = destination
            completionHandler(destination)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        let destination = destinations.removeValue(forKey: key)
        guard active.removeValue(forKey: key) != nil, let session else { return }
        session.record(.download(url: HybridWebRedactedURL(download.originalRequest?.url), phase: .finished))
        if let destination {
            session.downloadHandler?.downloadDidFinish(at: destination, session: session)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        let key = ObjectIdentifier(download)
        destinations.removeValue(forKey: key)
        guard active.removeValue(forKey: key) != nil, let session else { return }
        let failure = HybridWebError(error)
        let phase: HybridWebDownloadPhase = failure.category == .cancelled ? .cancelled : .failed
        session.record(.download(url: HybridWebRedactedURL(download.originalRequest?.url), phase: phase))
        session.downloadHandler?.downloadDidFail(failure, session: session)
    }
}
