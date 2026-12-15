import HybridWebCore
import WebKit

/// The session's `WKNavigationDelegate`. Every decision handler is called exactly once: synchronously
/// when no asynchronous host policy is configured, otherwise from a single task whose duration the
/// policy chain bounds with a timeout.
@MainActor
final class HybridWebNavigationCoordinator: NSObject, WKNavigationDelegate {
    weak var session: HybridWebSession?

    // MARK: - Policy

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        guard let session, !session.isClosed else {
            decisionHandler(.cancel, preferences)
            return
        }
        let request = session.makeNavigationRequest(for: navigationAction)
        let urlRequest = navigationAction.request
        preferences.allowsContentJavaScript = session.allowsContentJavaScript(for: request)

        let chain = session.policyChain
        // A new-window action allowed for a popup creates no document in this web view.
        let targetsOwnMainFrame = navigationAction.targetFrame?.isMainFrame == true
        // Prepares the SDK for the document an allowed main-frame navigation is about to create.
        let decide: @MainActor (WKNavigationActionPolicy) -> Void = { [weak session] policy in
            if policy == .allow, targetsOwnMainFrame {
                session?.prepareBridge(forMainFrameURL: urlRequest.url)
            }
            decisionHandler(policy, preferences)
        }
        if let verdict = chain.synchronousVerdict(for: request) {
            decide(session.apply(verdict, to: request, urlRequest: urlRequest))
        } else if !chain.needsAsynchronousEvaluation {
            let verdict = chain.trailingVerdict(for: request)
            decide(session.apply(verdict, to: request, urlRequest: urlRequest))
        } else {
            Task { @MainActor [weak session] in
                let verdict = await chain.verdictAfterSynchronousRules(for: request)
                decide(session?.apply(verdict, to: request, urlRequest: urlRequest) ?? .cancel)
            }
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
    ) {
        guard let session, !session.isClosed else {
            decisionHandler(.cancel)
            return
        }
        let httpResponse = navigationResponse.response as? HTTPURLResponse
        if navigationResponse.isForMainFrame {
            session.mainFrameDidReceive(httpStatusCode: httpResponse?.statusCode)
            let httpErrors = session.configuration.navigation.httpErrors
            if let httpResponse, httpErrors.fails(statusCode: httpResponse.statusCode) {
                // The cancelled response is then reported as an interrupted load, which keeps the failure.
                decisionHandler(.cancel)
                session.fail(with: .httpStatus(httpResponse.statusCode, url: httpResponse.url))
                return
            }
        }
        let isAttachment = httpResponse?.value(forHTTPHeaderField: "Content-Disposition")?
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
            .hasPrefix("attachment") ?? false
        guard isAttachment || !navigationResponse.canShowMIMEType else {
            if navigationResponse.isForMainFrame {
                // Redirects may have moved the document to another origin since the action was allowed.
                session.prepareBridge(forMainFrameURL: navigationResponse.response.url)
            }
            decisionHandler(.allow)
            return
        }
        let downloads = session.configuration.downloads
        let wantsDownload = isAttachment || downloads.downloadsUndisplayableResponses
        // A cancelled response reports a "frame load interrupted" error, which the session treats as a
        // cancellation; an undisplayable main document is reported as unsupported content instead.
        if wantsDownload && session.canDownload {
            decisionHandler(.download)
        } else {
            decisionHandler(.cancel)
            if navigationResponse.isForMainFrame && !isAttachment {
                session.mainFrameNavigationDidFail(NSError(domain: "WebKitErrorDomain", code: 100))
            }
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        session?.adopt(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        session?.adopt(download)
    }

    // MARK: - Authentication

    func webView(
        _ webView: WKWebView,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @MainActor @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        HybridWebAuthenticationDispatcher.answer(challenge, in: session, completionHandler: completionHandler)
    }

    // MARK: - Progress

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        session?.mainFrameNavigationDidStart()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        session?.mainFrameNavigationDidCommit(navigation)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        session?.mainFrameNavigationDidFinish()
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) {
        session?.mainFrameNavigationDidFail(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        session?.mainFrameNavigationDidFail(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        session?.contentProcessDidTerminate()
    }
}
