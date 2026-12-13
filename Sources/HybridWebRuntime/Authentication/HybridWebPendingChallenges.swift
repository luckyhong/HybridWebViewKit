import Foundation

/// The completion handlers of a session's authentication challenges that are not answered yet.
///
/// Each handler is called exactly once: either with the dispatcher's answer, or with
/// `.cancelAuthenticationChallenge` when the session closes first. An answer that arrives after that
/// is dropped, so a host handler that never returns cannot keep a challenge pending past ``HybridWebSession/close()``.
@MainActor
final class HybridWebPendingChallenges {
    typealias Completion = @MainActor @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void

    private var completions: [UInt64: Completion] = [:]
    private var nextToken: UInt64 = 0

    /// Stores `completion` until ``answer(_:with:)`` or ``cancelAll()``; returns the token for the former.
    func add(_ completion: @escaping Completion) -> UInt64 {
        let token = nextToken
        nextToken += 1
        completions[token] = completion
        return token
    }

    /// Answers the challenge of `token`, unless it was answered already.
    func answer(_ token: UInt64, with response: HybridWebAuthenticationResponse) {
        guard let completion = completions.removeValue(forKey: token) else { return }
        completion(response.disposition, response.credential)
    }

    /// Cancels every pending challenge.
    func cancelAll() {
        let pending = completions.values
        completions.removeAll()
        for completion in pending {
            completion(.cancelAuthenticationChallenge, nil)
        }
    }
}
