import Foundation
import HybridWebCore
import Security

/// The outcome of checking a server trust against public key pins.
package enum HybridWebPinEvaluation: Equatable, Sendable {
    case passed
    case failed(HybridWebPinFailureReason)
}

/// Answers the authentication challenges of a session's web view and downloads.
///
/// 1. A closed session cancels.
/// 2. A server trust challenge for a pinned host is evaluated first. A failure cancels the challenge
///    and records ``HybridWebEvent/publicKeyPinMismatch(host:reason:)``; the session's handler is not asked.
/// 3. Everything else goes to the session's ``HybridWebSession/authenticationHandler``. Without an
///    answer, a pinned host that passed is trusted and any other challenge gets default handling.
///
/// The session is checked again after every suspension, so a session closed meanwhile always cancels.
@MainActor
package struct HybridWebAuthenticationDispatcher {
    /// Checks the challenge's server trust against the pinned hashes. Replaced in tests.
    package var evaluatePins: @MainActor (URLAuthenticationChallenge, Set<Data>) async -> HybridWebPinEvaluation

    /// A dispatcher that evaluates pins with the system's trust evaluation.
    package init() {
        evaluatePins = { challenge, pinnedHashes in
            // `URLProtectionSpace` is `Sendable`; its trust is read on the evaluation queue.
            let space = challenge.protectionSpace
            return await Self.evaluateServerTrust(of: { space.serverTrust }, against: pinnedHashes)
        }
    }

    package func respond(
        to challenge: URLAuthenticationChallenge,
        in session: HybridWebSession
    ) async -> HybridWebAuthenticationResponse {
        guard !session.isClosed else { return .cancel }
        let space = challenge.protectionSpace

        var passedPins = false
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let pinnedHashes = session.configuration.navigation.pinnedKeyHashes(forHost: space.host) {
            let evaluation = await evaluatePins(challenge, pinnedHashes)
            guard !session.isClosed else { return .cancel }
            if case .failed(let reason) = evaluation {
                session.record(.publicKeyPinMismatch(host: space.host.lowercased(), reason: reason))
                return .cancel
            }
            passedPins = true
        }

        let answer = await session.authenticationHandler?.session(session, respondTo: challenge)
        guard !session.isClosed else { return .cancel }
        if let answer {
            return answer
        }
        if passedPins {
            return HybridWebAuthenticationResponse(
                disposition: .useCredential,
                credential: space.serverTrust.map { URLCredential(trust: $0) }
            )
        }
        return .performDefaultHandling
    }
}

extension HybridWebAuthenticationDispatcher {
    /// Answers a WebKit challenge for `session` by calling `completionHandler` exactly once.
    ///
    /// Without a session (it was released) the challenge is cancelled: pins may apply to it, and nothing
    /// is left to show the result. While the answer is computed, the session keeps `completionHandler`
    /// with its pending challenges, so closing the session cancels the challenge at once; the late answer
    /// is then dropped.
    ///
    /// - Returns: The task that computes the answer, or `nil` when the challenge was answered at once.
    @discardableResult
    static func answer(
        _ challenge: URLAuthenticationChallenge,
        in session: HybridWebSession?,
        completionHandler: @escaping @MainActor @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) -> Task<Void, Never>? {
        guard let session, !session.isClosed else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return nil
        }
        let token = session.pendingChallenges.add(completionHandler)
        return Task { @MainActor in
            let response = await HybridWebAuthenticationDispatcher().respond(to: challenge, in: session)
            session.pendingChallenges.answer(token, with: response)
        }
    }

    /// Evaluates a server trust with the system and then looks for a pinned key in its certificate chain.
    ///
    /// Everything happens on a private background queue, because evaluation may block on revocation
    /// checks: `makeTrust` is called there, so the non-`Sendable` `SecTrust` is evaluated only on that
    /// queue and only the result comes back. Any certificate in the evaluated chain may match (leaf,
    /// intermediate or anchor); certificates that cannot be read are skipped (see
    /// ``match(certificateHashes:against:)``). A missing trust fails closed.
    nonisolated package static func evaluateServerTrust(
        of makeTrust: @escaping @Sendable () -> SecTrust?,
        against pinnedHashes: Set<Data>
    ) async -> HybridWebPinEvaluation {
        await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "HybridWebViewKit.serverTrustEvaluation", qos: .userInitiated)
            queue.async {
                guard let trust = makeTrust() else {
                    continuation.resume(returning: .failed(.unreadableCertificate))
                    return
                }
                // Must be called on `queue`. SecTrust.h guarantees that the callback runs exactly once when the
                // call returns errSecSuccess and never otherwise; it may run inline, before the call returns.
                // Both paths run on `queue`, and `resumed` keeps the continuation from being resumed twice
                // should that contract ever be broken.
                var resumed = false
                let status = SecTrustEvaluateAsyncWithError(trust, queue) { trust, isTrusted, _ in
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(
                        returning: isTrusted ? matchChain(of: trust, against: pinnedHashes) : .failed(.untrusted)
                    )
                }
                if status != errSecSuccess, !resumed {
                    resumed = true
                    continuation.resume(returning: .failed(.untrusted))
                }
            }
        }
    }

    nonisolated private static func matchChain(
        of trust: SecTrust,
        against pinnedHashes: Set<Data>
    ) -> HybridWebPinEvaluation {
        let chain = (SecTrustCopyCertificateChain(trust) as? [SecCertificate]) ?? []
        return match(certificateHashes: chain.map(HybridWebPublicKeyHasher.spkiSHA256(of:)), against: pinnedHashes)
    }

    /// Matches the SPKI hashes of a chain's certificates, `nil` for a certificate that could not be read.
    ///
    /// Unreadable certificates are skipped: the chain passes when any other certificate matches. Without
    /// a match, the failure is ``HybridWebPinFailureReason/unreadableCertificate`` when a certificate was
    /// unreadable or the chain is empty, and ``HybridWebPinFailureReason/noMatchingKey`` otherwise.
    nonisolated static func match(
        certificateHashes: [Data?],
        against pinnedHashes: Set<Data>
    ) -> HybridWebPinEvaluation {
        var sawUnreadable = certificateHashes.isEmpty
        for hash in certificateHashes {
            guard let hash else {
                sawUnreadable = true
                continue
            }
            if pinnedHashes.contains(hash) { return .passed }
        }
        return .failed(sawUnreadable ? .unreadableCertificate : .noMatchingKey)
    }
}
