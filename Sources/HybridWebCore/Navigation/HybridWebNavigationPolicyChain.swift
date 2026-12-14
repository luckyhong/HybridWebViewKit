import Foundation

/// Evaluates navigation rules in a fixed order. The first rule with an opinion decides.
///
/// Order:
/// 1. Structure: a request without a URL is cancelled.
/// 2. Scheme safety: `javascript:`, unexpected `about:`, top-level `data:` and stray `file:` are cancelled.
/// 3. Insecure HTTP according to ``HybridWebNavigationConfiguration/insecureHTTP``.
/// 4. Mode: local document link handling, or a hybrid main frame leaving its trusted origins. A popup
///    opened from a hybrid session is held to its opener's trusted origins the same way.
/// 5. Host synchronous policies, in order.
/// 6. Host asynchronous policy, bounded by ``HybridWebNavigationConfiguration/asyncDecisionTimeout``.
/// 7. Download requests flagged by WebKit.
/// 8. Custom schemes: listed ones open externally from the main frame, others are cancelled.
/// 9. Everything else is allowed.
///
/// Host policies therefore never see requests that the safety rules already rejected, and cannot
/// re-enable them.
package struct HybridWebNavigationPolicyChain: Sendable {
    package let mode: HybridWebMode
    package let configuration: HybridWebNavigationConfiguration
    /// Custom schemes served by the session itself (virtual hosts, file tokens). They are navigable
    /// like `https` and never handed to the system.
    package let internalSchemes: Set<String>
    /// For a popup opened from a hybrid session: the opener's bridge. The popup itself browses without a
    /// bridge, but ``HybridWebNavigationConfiguration/untrustedNavigationInHybridMode`` still holds its
    /// main frame to the opener's trusted origins.
    package let openerBridge: HybridWebBridgeConfiguration?

    package init(
        mode: HybridWebMode,
        configuration: HybridWebNavigationConfiguration,
        internalSchemes: Set<String> = [],
        openerBridge: HybridWebBridgeConfiguration? = nil
    ) {
        self.mode = mode
        self.configuration = configuration
        self.internalSchemes = Set(internalSchemes.map { $0.lowercased() })
        self.openerBridge = openerBridge
    }

    /// The bridge whose trusted origins a main frame must stay within: the session's own in hybrid mode,
    /// otherwise a hybrid opener's.
    package var trustedOriginsBridge: HybridWebBridgeConfiguration? {
        if case .hybrid(let bridge) = mode {
            return bridge
        }
        return openerBridge
    }

    /// Runs the whole chain, awaiting the asynchronous host policy when one is configured and needed.
    @MainActor
    package func evaluate(_ request: HybridWebNavigationRequest) async -> HybridWebNavigationVerdict {
        if let verdict = synchronousVerdict(for: request) {
            return verdict
        }
        return await verdictAfterSynchronousRules(for: request)
    }

    /// Whether ``verdictAfterSynchronousRules(for:)`` may suspend. When `false`, callers can use
    /// ``trailingVerdict(for:)`` directly and decide without a task hop.
    package var needsAsynchronousEvaluation: Bool {
        configuration.asyncHostPolicy != nil
    }

    /// Rules 6–9, for a request that ``synchronousVerdict(for:)`` left undecided.
    @MainActor
    package func verdictAfterSynchronousRules(
        for request: HybridWebNavigationRequest
    ) async -> HybridWebNavigationVerdict {
        guard let asyncPolicy = configuration.asyncHostPolicy else {
            return trailingVerdict(for: request)
        }
        switch await Self.decision(of: asyncPolicy, for: request, timeout: configuration.asyncDecisionTimeout) {
        case .decided(let decision):
            return HybridWebNavigationVerdict(decision, rule: .asyncHostPolicy)
        case .abstained:
            return trailingVerdict(for: request)
        case .timedOut:
            return HybridWebNavigationVerdict(.cancel, rule: .asyncHostPolicyTimeout)
        }
    }

    /// Rules 1–5. Returns `nil` when none of them decided.
    @MainActor
    package func synchronousVerdict(for request: HybridWebNavigationRequest) -> HybridWebNavigationVerdict? {
        if let verdict = safetyVerdict(for: request) ?? modeVerdict(for: request) {
            return verdict
        }
        for (index, policy) in configuration.hostPolicies.enumerated() {
            if let decision = policy.decision(for: request) {
                return HybridWebNavigationVerdict(decision, rule: .hostPolicy(index: index))
            }
        }
        return nil
    }

    /// Rules 7–9, applied after every host policy abstained.
    package func trailingVerdict(for request: HybridWebNavigationRequest) -> HybridWebNavigationVerdict {
        guard let url = request.url, let scheme = request.scheme else {
            return HybridWebNavigationVerdict(.cancel, rule: .invalidURL)
        }
        if request.isDownloadRequest {
            return HybridWebNavigationVerdict(.download, rule: .download)
        }
        if Self.webSchemes.contains(scheme) || internalSchemes.contains(scheme) {
            return HybridWebNavigationVerdict(.allow, rule: .defaultAllow)
        }
        if configuration.allowedExternalSchemes.contains(scheme) {
            // Sub-frames must not be able to launch other apps behind the user's back.
            guard request.isMainFrame else {
                return HybridWebNavigationVerdict(.cancel, rule: .externalScheme)
            }
            return HybridWebNavigationVerdict(.openExternally(url), rule: .externalScheme)
        }
        return HybridWebNavigationVerdict(.cancel, rule: .unknownScheme)
    }

    // MARK: - Built-in rules

    private func safetyVerdict(for request: HybridWebNavigationRequest) -> HybridWebNavigationVerdict? {
        guard let url = request.url, let scheme = request.scheme, !scheme.isEmpty else {
            return HybridWebNavigationVerdict(.cancel, rule: .invalidURL)
        }
        switch scheme {
        case "javascript":
            return HybridWebNavigationVerdict(.cancel, rule: .blockedScheme)
        case "about":
            // `about:blank` and `about:srcdoc` back HTML strings and iframes; nothing else is meaningful.
            let target = url.absoluteString.lowercased()
            let isBlankOrSrcdoc = target.hasPrefix("about:blank") || target.hasPrefix("about:srcdoc")
            return isBlankOrSrcdoc ? nil : HybridWebNavigationVerdict(.cancel, rule: .blockedScheme)
        case "data":
            // Top-level data URLs are a phishing vector; sub-frames may still use them.
            return request.isMainFrame ? HybridWebNavigationVerdict(.cancel, rule: .blockedScheme) : nil
        case "file":
            // File URLs are reachable only from content the host loaded on purpose.
            let allowed = request.isInitialLoad || mode.kind == .localDocument
            return allowed ? nil : HybridWebNavigationVerdict(.cancel, rule: .blockedScheme)
        case "http":
            return configuration.insecureHTTP.allows(host: url.host)
                ? nil
                : HybridWebNavigationVerdict(.cancel, rule: .insecureHTTP)
        default:
            return nil
        }
    }

    private func modeVerdict(for request: HybridWebNavigationRequest) -> HybridWebNavigationVerdict? {
        guard let url = request.url, request.isMainFrame, !request.isInitialLoad else { return nil }
        switch mode {
        case .browser:
            return openerBridge.flatMap { untrustedOriginVerdict(for: url, trusting: $0) }
        case .localDocument(let options):
            guard request.kind == .linkActivated, let scheme = request.scheme, Self.webSchemes.contains(scheme) else {
                return nil
            }
            switch options.linkActivation {
            case .navigateInPlace: return nil
            case .openExternally: return HybridWebNavigationVerdict(.openExternally(url), rule: .localDocumentLink)
            case .cancel: return HybridWebNavigationVerdict(.cancel, rule: .localDocumentLink)
            }
        case .hybrid(let bridge):
            return untrustedOriginVerdict(for: url, trusting: bridge)
        }
    }

    private func untrustedOriginVerdict(
        for url: URL,
        trusting bridge: HybridWebBridgeConfiguration
    ) -> HybridWebNavigationVerdict? {
        // Opaque targets (`about:blank`) and trusted origins keep the session where it is.
        guard let origin = HybridWebOrigin(url: url), !bridge.trusts(origin, isMainFrame: true) else { return nil }
        switch configuration.untrustedNavigationInHybridMode {
        case .allowWithoutBridge: return nil
        case .cancel: return HybridWebNavigationVerdict(.cancel, rule: .untrustedOrigin)
        case .openExternally: return HybridWebNavigationVerdict(.openExternally(url), rule: .untrustedOrigin)
        }
    }

    private static let webSchemes: Set<String> = ["http", "https", "about", "data", "blob", "file"]

    // MARK: - Asynchronous host policy

    private enum AsyncOutcome: Sendable {
        case decided(HybridWebNavigationDecision)
        case abstained
        case timedOut
    }

    /// Races the policy against the timeout. A policy that ignores cancellation keeps running, but its
    /// late answer is discarded.
    @MainActor
    private static func decision(
        of policy: any HybridWebAsyncNavigationPolicy,
        for request: HybridWebNavigationRequest,
        timeout: TimeInterval
    ) async -> AsyncOutcome {
        let gate = AsyncOutcomeGate()
        return await withCheckedContinuation { continuation in
            gate.continuation = continuation
            let work = Task { @MainActor in
                let decision = await policy.decision(for: request)
                gate.resume(with: decision.map(AsyncOutcome.decided) ?? .abstained)
            }
            let timer = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(max(timeout, 0) * 1_000_000_000))
                gate.resume(with: .timedOut)
            }
            gate.onResume = {
                work.cancel()
                timer.cancel()
            }
        }
    }

    /// Resumes a continuation exactly once. Confined to the main actor.
    @MainActor
    private final class AsyncOutcomeGate {
        var continuation: CheckedContinuation<AsyncOutcome, Never>?
        var onResume: (() -> Void)?

        func resume(with outcome: AsyncOutcome) {
            guard let continuation else { return }
            self.continuation = nil
            continuation.resume(returning: outcome)
            onResume?()
            onResume = nil
        }
    }
}
