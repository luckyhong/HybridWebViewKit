import Foundation
import HybridWebCore
import WebKit

/// What a session loads to recover from a terminated web content process.
package enum HybridWebRecoveryTarget: Equatable {
    /// Load the session's content source again (asking header and cookie providers).
    case contentSource
    /// Reload the page the web view still knows about.
    case reload
    /// Load the last committed page, which the web view forgot.
    case load(URL)
}

extension HybridWebSession {
    /// Chooses how to bring the page back after the content process died.
    package static func recoveryTarget(
        webViewURL: URL?,
        lastCommittedURL: URL?,
        isShowingContentSource: Bool
    ) -> HybridWebRecoveryTarget {
        if isShowingContentSource {
            return .contentSource
        }
        if webViewURL != nil {
            return .reload
        }
        if let lastCommittedURL {
            return .load(lastCommittedURL)
        }
        return .contentSource
    }

    /// Whether the error of a probe script means the web content process is gone.
    package static func probeIndicatesTermination(_ error: (any Error)?) -> Bool {
        guard let error else { return false }
        let nsError = error as NSError
        return nsError.domain == WKError.errorDomain
            && nsError.code == WKError.Code.webContentProcessTerminated.rawValue
    }

    /// Looks for a page that died while the app was in the background, and recovers it.
    ///
    /// Runs when the app becomes active, if ``HybridWebRecoveryPolicy/checksContentOnForeground`` is on.
    /// Only a shown page is checked: one that is loading, failed, terminated or unloaded is left alone.
    package func checkContentAfterForeground() async {
        guard configuration.recovery.checksContentOnForeground, !isClosed, !isContentUnloaded,
              state.phase == .finished || state.phase == .interactive else { return }
        let phaseBefore = state.phase
        var terminated = webView.url == nil && lastCommittedURL != nil
        if !terminated {
            terminated = Self.probeIndicatesTermination(await probeContentProcess())
        }
        // Something else (a navigation, WebKit's own termination callback) may have happened meanwhile.
        guard terminated, !isClosed, state.phase == phaseBefore else { return }
        contentProcessDidTerminate()
    }

    /// Recovers using ``recoveryTarget(webViewURL:lastCommittedURL:isShowingContentSource:)``.
    func reloadAfterTermination() {
        switch Self.recoveryTarget(
            webViewURL: webView.url,
            lastCommittedURL: lastCommittedURL,
            isShowingContentSource: isShowingContentSource
        ) {
        case .contentSource:
            loadContentSource()
        case .reload:
            webView.reload()
        case .load(let url):
            webView.load(URLRequest(url: url))
        }
    }

    /// Runs a trivial script in the package's content world. Returns its error, or `nil` when the page
    /// answered or did not answer within `timeout` seconds (an unanswered probe proves nothing).
    private func probeContentProcess(timeout: TimeInterval = 2) async -> (any Error)? {
        await withCheckedContinuation { (continuation: CheckedContinuation<(any Error)?, Never>) in
            let answer = HybridWebProbeAnswer(continuation)
            webView.evaluateJavaScript("1", in: nil, in: HybridWebWebViewFactory.internalContentWorld) { result in
                if case .failure(let error) = result {
                    answer.resume(error)
                } else {
                    answer.resume(nil)
                }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                answer.resume(nil)
            }
        }
    }
}

/// Resumes a probe's continuation once, whichever of the answer and the timeout comes first.
@MainActor
private final class HybridWebProbeAnswer {
    private var continuation: CheckedContinuation<(any Error)?, Never>?

    init(_ continuation: CheckedContinuation<(any Error)?, Never>) {
        self.continuation = continuation
    }

    func resume(_ error: (any Error)?) {
        continuation?.resume(returning: error)
        continuation = nil
    }
}
