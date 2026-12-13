import Foundation

/// How to answer an authentication challenge.
public struct HybridWebAuthenticationResponse: Sendable {
    public var disposition: URLSession.AuthChallengeDisposition
    public var credential: URLCredential?

    public init(disposition: URLSession.AuthChallengeDisposition, credential: URLCredential? = nil) {
        self.disposition = disposition
        self.credential = credential
    }

    /// Let the system handle the challenge as if there were no delegate.
    public static let performDefaultHandling = Self(disposition: .performDefaultHandling)
    /// Cancel the request.
    public static let cancel = Self(disposition: .cancelAuthenticationChallenge)
    /// Reject this protection space and let the system try the next one.
    public static let rejectProtectionSpace = Self(disposition: .rejectProtectionSpace)

    /// Answer with `credential`.
    public static func useCredential(_ credential: URLCredential) -> Self {
        Self(disposition: .useCredential, credential: credential)
    }
}

/// Answers authentication challenges (HTTP authentication, client certificates, server trust) for a session.
///
/// The session asks its handler for every challenge of its web view and its downloads, except that a
/// server trust challenge for a pinned host that fails the pin check is cancelled without asking. See
/// `HybridWebNavigationConfiguration/publicKeyPins`.
@MainActor
public protocol HybridWebAuthenticationChallengeHandling: AnyObject {
    /// Returns `nil` to have no opinion: the next handler in a chain, or the system, decides instead.
    ///
    /// If the session closes while this method is suspended, the challenge is cancelled at once and
    /// whatever this method returns later is ignored. Return promptly when the session closes, for
    /// example by dismissing a password prompt: until this method returns, the suspended call keeps the
    /// session, its web view and the handler alive.
    func session(
        _ session: HybridWebSession,
        respondTo challenge: URLAuthenticationChallenge
    ) async -> HybridWebAuthenticationResponse?
}

/// Asks several handlers in order; the first answer that is not `nil` wins.
@MainActor
public final class HybridWebAuthenticationHandlerChain: HybridWebAuthenticationChallengeHandling {
    private let handlers: [any HybridWebAuthenticationChallengeHandling]

    public init(_ handlers: [any HybridWebAuthenticationChallengeHandling]) {
        self.handlers = handlers
    }

    public func session(
        _ session: HybridWebSession,
        respondTo challenge: URLAuthenticationChallenge
    ) async -> HybridWebAuthenticationResponse? {
        for handler in handlers {
            guard !session.isClosed else { return nil }
            if let response = await handler.session(session, respondTo: challenge) {
                return response
            }
        }
        return nil
    }
}

/// Answers HTTP Basic, Digest and NTLM challenges with fixed credentials per host.
///
/// - Hosts are matched exactly and case-insensitively; the port is ignored.
/// - Only the first attempt is answered (`previousFailureCount == 0`). After a rejected credential the
///   handler returns `nil`, so the system shows the server's failure instead of retrying forever.
/// - A protection space that does not receive credentials securely (`receivesCredentialSecurely` is
///   `false`, such as Basic over plain HTTP) is not answered unless `allowsInsecureTransport` is `true`,
///   so passwords are not sent in clear text by accident. Digest and NTLM do not transmit the password
///   itself and may be answered over plain HTTP.
/// - Every other challenge, including server trust, gets `nil`.
@MainActor
public final class HybridWebHTTPCredentialHandler: HybridWebAuthenticationChallengeHandling {
    private static let methods: Set<String> = [
        NSURLAuthenticationMethodHTTPBasic,
        NSURLAuthenticationMethodHTTPDigest,
        NSURLAuthenticationMethodNTLM,
    ]

    private let credentials: [String: URLCredential]
    private let allowsInsecureTransport: Bool

    /// - Parameters:
    ///   - credentials: Credentials keyed by host name. Keys are lower-cased; when two keys differ only
    ///     in case, the one that sorts first is used.
    ///   - allowsInsecureTransport: Whether to answer protection spaces that would send the password in clear text
    ///     (`receivesCredentialSecurely == false`).
    public init(credentials: [String: URLCredential], allowsInsecureTransport: Bool = false) {
        var lowercased: [String: URLCredential] = [:]
        for key in credentials.keys.sorted() {
            let host = key.lowercased()
            if lowercased[host] == nil {
                lowercased[host] = credentials[key]
            }
        }
        self.credentials = lowercased
        self.allowsInsecureTransport = allowsInsecureTransport
    }

    public func session(
        _ session: HybridWebSession,
        respondTo challenge: URLAuthenticationChallenge
    ) async -> HybridWebAuthenticationResponse? {
        let space = challenge.protectionSpace
        guard Self.methods.contains(space.authenticationMethod),
              challenge.previousFailureCount == 0,
              space.receivesCredentialSecurely || allowsInsecureTransport,
              let credential = credentials[space.host.lowercased()]
        else { return nil }
        return .useCredential(credential)
    }
}
