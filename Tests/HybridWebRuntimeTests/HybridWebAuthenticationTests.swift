import Foundation
import HybridWebCore
@testable import HybridWebRuntime
import HybridWebTestSupport
import Security
import WebKit
import XCTest

/// The dispatcher and the built-in handlers, driven with constructed challenges. Server trust
/// pinning is checked with an injected evaluator; the real evaluator runs against fixture certificates.
final class HybridWebAuthenticationTests: RuntimeTestCase {
    // MARK: - Dispatch order

    func testNoHandlerPerformsDefaultHandling() async throws {
        let session = try makeSession(browserConfiguration("/"))

        let response = await HybridWebAuthenticationDispatcher()
            .respond(to: Self.challenge(host: "intranet.test", method: NSURLAuthenticationMethodHTTPBasic), in: session)

        XCTAssertEqual(response.disposition, .performDefaultHandling)
        XCTAssertNil(response.credential)
    }

    func testChainUsesFirstAnswer() async throws {
        let session = try makeSession(browserConfiguration("/"))
        let silent = StubHandler(nil)
        let cancelling = StubHandler(.cancel)
        let credential = StubHandler(.useCredential(Self.credential))
        session.authenticationHandler = HybridWebAuthenticationHandlerChain([silent, cancelling, credential])

        let response = await HybridWebAuthenticationDispatcher()
            .respond(to: Self.challenge(host: "intranet.test", method: NSURLAuthenticationMethodHTTPBasic), in: session)

        XCTAssertEqual(response.disposition, .cancelAuthenticationChallenge)
        XCTAssertEqual([silent.calls, cancelling.calls, credential.calls], [1, 1, 0])
    }

    func testPinFailureCancelsWithoutAskingHandler() async throws {
        let sink = RecordingObservabilitySink()
        let session = try makeSession(pinnedConfiguration(observability: sink))
        let handler = StubHandler(.useCredential(Self.credential))
        handler.failsWhenCalled = true
        session.authenticationHandler = handler
        var dispatcher = HybridWebAuthenticationDispatcher()
        var evaluatedHashes: [Set<Data>] = []
        dispatcher.evaluatePins = { _, hashes in
            evaluatedHashes.append(hashes)
            return .failed(.noMatchingKey)
        }

        let challenge = Self.challenge(host: "API.example.com", port: 8443, method: NSURLAuthenticationMethodServerTrust)
        let response = await dispatcher.respond(to: challenge, in: session)

        XCTAssertEqual(response.disposition, .cancelAuthenticationChallenge)
        XCTAssertNil(response.credential)
        XCTAssertEqual(evaluatedHashes, [[Self.pinnedHash]])
        XCTAssertEqual(sink.events, [.publicKeyPinMismatch(host: "api.example.com", reason: .noMatchingKey)])
    }

    func testPinPassWithoutHandlerUsesTrust() async throws {
        let session = try makeSession(pinnedConfiguration())
        var dispatcher = HybridWebAuthenticationDispatcher()
        dispatcher.evaluatePins = { _, _ in .passed }

        let challenge = Self.challenge(host: "api.example.com", method: NSURLAuthenticationMethodServerTrust)
        let response = await dispatcher.respond(to: challenge, in: session)

        // A constructed protection space has no server trust, so there is no credential to check.
        XCTAssertEqual(response.disposition, .useCredential)
    }

    func testPinPassStillAsksHandler() async throws {
        let session = try makeSession(pinnedConfiguration())
        let handler = StubHandler(.rejectProtectionSpace)
        session.authenticationHandler = handler
        var dispatcher = HybridWebAuthenticationDispatcher()
        dispatcher.evaluatePins = { _, _ in .passed }

        let challenge = Self.challenge(host: "api.example.com", method: NSURLAuthenticationMethodServerTrust)
        let response = await dispatcher.respond(to: challenge, in: session)

        XCTAssertEqual(response.disposition, .rejectProtectionSpace)
        XCTAssertEqual(handler.calls, 1)
    }

    func testUnpinnedHostGoesToHandler() async throws {
        let session = try makeSession(pinnedConfiguration())
        session.authenticationHandler = StubHandler(.rejectProtectionSpace)
        var dispatcher = HybridWebAuthenticationDispatcher()
        dispatcher.evaluatePins = { _, _ in
            XCTFail("An unpinned host must not be evaluated against pins")
            return .failed(.noMatchingKey)
        }

        let challenge = Self.challenge(host: "other.com", method: NSURLAuthenticationMethodServerTrust)
        let response = await dispatcher.respond(to: challenge, in: session)

        XCTAssertEqual(response.disposition, .rejectProtectionSpace)
    }

    func testClosedSessionCancels() async throws {
        let session = try makeSession(browserConfiguration("/"))
        let handler = StubHandler(.useCredential(Self.credential))
        handler.onCall = { session in
            await Task.yield()
            session.close()
        }
        session.authenticationHandler = handler

        let challenge = Self.challenge(host: "intranet.test", method: NSURLAuthenticationMethodHTTPBasic)
        let response = await HybridWebAuthenticationDispatcher().respond(to: challenge, in: session)

        XCTAssertEqual(response.disposition, .cancelAuthenticationChallenge)
        XCTAssertNil(response.credential)
        XCTAssertEqual(handler.calls, 1)

        let afterClose = await HybridWebAuthenticationDispatcher().respond(to: challenge, in: session)
        XCTAssertEqual(afterClose.disposition, .cancelAuthenticationChallenge)
        XCTAssertEqual(handler.calls, 1)
    }

    // MARK: - Closed sessions

    func testClosedSessionWebViewCancelsChallengesAndNavigations() throws {
        let session = try makeSession(pinnedConfiguration())
        session.authenticationHandler = StubHandler(.useCredential(Self.credential))
        session.close()

        XCTAssertNil(session.authenticationHandler)
        let delegate = try XCTUnwrap(session.webView.navigationDelegate, "A closed session's web view keeps a delegate")
        let answers = Recorder<URLSession.AuthChallengeDisposition>()
        let challenge = Self.challenge(host: "api.example.com", method: NSURLAuthenticationMethodServerTrust)
        delegate.webView?(session.webView, didReceive: challenge) { disposition, _ in answers.values.append(disposition) }
        XCTAssertEqual(answers.values, [.cancelAuthenticationChallenge])

        // WebKit's navigation objects cannot be constructed safely in a test (a bare WKNavigationResponse
        // crashes when released on iOS 26), so the policy methods are checked for presence here; the
        // lifecycle tests load a page on a closed session's web view.
        for selector in [
            "webView:decidePolicyForNavigationAction:preferences:decisionHandler:",
            "webView:decidePolicyForNavigationResponse:decisionHandler:",
        ] {
            XCTAssertTrue(delegate.responds(to: NSSelectorFromString(selector)), selector)
        }
    }

    func testSessionClosedDuringPinEvaluationCancels() async throws {
        let session = try makeSession(pinnedConfiguration())
        let handler = StubHandler(.useCredential(Self.credential))
        handler.failsWhenCalled = true
        session.authenticationHandler = handler
        var dispatcher = HybridWebAuthenticationDispatcher()
        dispatcher.evaluatePins = { _, _ in
            session.close()
            return .passed
        }

        let challenge = Self.challenge(host: "api.example.com", method: NSURLAuthenticationMethodServerTrust)
        let response = await dispatcher.respond(to: challenge, in: session)

        XCTAssertEqual(response.disposition, .cancelAuthenticationChallenge)
        XCTAssertNil(response.credential)
        XCTAssertEqual(handler.calls, 0)
    }

    func testAnswerWithoutOpenSessionCancelsAtOnce() throws {
        let challenge = Self.challenge(host: "api.example.com", method: NSURLAuthenticationMethodServerTrust)
        let released = Recorder<URLSession.AuthChallengeDisposition>()
        let releasedTask = HybridWebAuthenticationDispatcher.answer(challenge, in: nil) { disposition, _ in
            released.values.append(disposition)
        }
        XCTAssertNil(releasedTask)
        XCTAssertEqual(released.values, [.cancelAuthenticationChallenge])

        let session = try makeSession(browserConfiguration("/"))
        session.close()
        let closed = Recorder<URLSession.AuthChallengeDisposition>()
        let closedTask = HybridWebAuthenticationDispatcher.answer(challenge, in: session) { disposition, _ in
            closed.values.append(disposition)
        }
        XCTAssertNil(closedTask)
        XCTAssertEqual(closed.values, [.cancelAuthenticationChallenge])
    }

    func testClosingAnswersPendingChallengesOnce() async throws {
        let session = try makeSession(browserConfiguration("/"))
        let handler = SuspendingHandler()
        session.authenticationHandler = handler
        let answers = Recorder<URLSession.AuthChallengeDisposition>()

        let challenge = Self.challenge(host: "intranet.test", method: NSURLAuthenticationMethodHTTPBasic)
        let task = HybridWebAuthenticationDispatcher.answer(challenge, in: session) { disposition, _ in
            answers.values.append(disposition)
        }
        try await handler.started.value()
        XCTAssertEqual(answers.values, [])

        session.close()
        XCTAssertEqual(answers.values, [.cancelAuthenticationChallenge])

        // The handler returns late; its answer is dropped.
        handler.resume(with: .useCredential(Self.credential))
        await task?.value
        XCTAssertEqual(answers.values, [.cancelAuthenticationChallenge])
    }

    func testCoordinatorsImplementChallengeMethods() throws {
        let session = try makeSession(browserConfiguration("/"))
        XCTAssertTrue(session.navigationCoordinator.responds(
            to: #selector(WKNavigationDelegate.webView(_:didReceive:completionHandler:))
        ))
        XCTAssertTrue(session.downloadCoordinator.responds(
            to: #selector(WKDownloadDelegate.download(_:didReceive:completionHandler:))
        ))
    }

    // MARK: - HTTP credential handler

    func testCredentialHandlerAnswersOnlyFirstAttempt() async throws {
        let session = try makeSession(browserConfiguration("/"))
        let handler = HybridWebHTTPCredentialHandler(credentials: ["intranet.test": Self.credential])

        let first = await handler.session(
            session,
            respondTo: Self.challenge(host: "Intranet.test", method: NSURLAuthenticationMethodHTTPBasic)
        )
        XCTAssertEqual(first?.disposition, .useCredential)
        XCTAssertIdentical(first?.credential, Self.credential)

        let retry = await handler.session(
            session,
            respondTo: Self.challenge(host: "Intranet.test", method: NSURLAuthenticationMethodHTTPBasic, previousFailureCount: 1)
        )
        XCTAssertNil(retry)
    }

    func testCredentialHandlerMatchesKeysCaseInsensitively() async throws {
        let session = try makeSession(browserConfiguration("/"))
        let handler = HybridWebHTTPCredentialHandler(credentials: ["Intranet.TEST": Self.credential])

        let response = await handler.session(
            session,
            respondTo: Self.challenge(host: "intranet.test", port: 8443, method: NSURLAuthenticationMethodHTTPDigest)
        )

        XCTAssertEqual(response?.disposition, .useCredential)
        let unknown = await handler.session(
            session,
            respondTo: Self.challenge(host: "other.test", method: NSURLAuthenticationMethodHTTPBasic)
        )
        XCTAssertNil(unknown)
    }

    func testCredentialHandlerRefusesInsecureTransport() async throws {
        let session = try makeSession(browserConfiguration("/"))
        let challenge = Self.challenge(
            host: "intranet.test",
            port: 80,
            protocol: "http",
            method: NSURLAuthenticationMethodHTTPBasic
        )

        let strict = HybridWebHTTPCredentialHandler(credentials: ["intranet.test": Self.credential])
        let refused = await strict.session(session, respondTo: challenge)
        XCTAssertNil(refused)

        let lenient = HybridWebHTTPCredentialHandler(
            credentials: ["intranet.test": Self.credential],
            allowsInsecureTransport: true
        )
        let allowed = await lenient.session(session, respondTo: challenge)
        XCTAssertEqual(allowed?.disposition, .useCredential)
        XCTAssertIdentical(allowed?.credential, Self.credential)
    }

    func testCredentialHandlerIgnoresServerTrust() async throws {
        let session = try makeSession(browserConfiguration("/"))
        let handler = HybridWebHTTPCredentialHandler(credentials: ["intranet.test": Self.credential])

        let response = await handler.session(
            session,
            respondTo: Self.challenge(host: "intranet.test", method: NSURLAuthenticationMethodServerTrust)
        )

        XCTAssertNil(response)
    }

    // MARK: - Real server trust evaluation

    func testTrustEvaluationPassesWhenTrustedChainHasPinnedKey() async throws {
        let fixture = HybridWebPublicKeyHasherTests.fixtures[0]
        let der = try XCTUnwrap(HybridWebPublicKeyHasherTests.decode(fixture.der))
        let pin = try XCTUnwrap(Data(base64Encoded: fixture.spkiSHA256))

        let evaluation = await HybridWebAuthenticationDispatcher.evaluateServerTrust(
            of: { Self.makeTrust(certificateDER: der, anchored: true) },
            against: [pin]
        )

        XCTAssertEqual(evaluation, .passed)
    }

    func testTrustEvaluationRejectsTrustedChainWithoutPinnedKey() async throws {
        let der = try XCTUnwrap(HybridWebPublicKeyHasherTests.decode(HybridWebPublicKeyHasherTests.fixtures[0].der))

        let evaluation = await HybridWebAuthenticationDispatcher.evaluateServerTrust(
            of: { Self.makeTrust(certificateDER: der, anchored: true) },
            against: [Self.pinnedHash]
        )

        XCTAssertEqual(evaluation, .failed(.noMatchingKey))
    }

    func testTrustEvaluationRejectsUntrustedChainEvenWithPinnedKey() async throws {
        let fixture = HybridWebPublicKeyHasherTests.fixtures[0]
        let der = try XCTUnwrap(HybridWebPublicKeyHasherTests.decode(fixture.der))
        let pin = try XCTUnwrap(Data(base64Encoded: fixture.spkiSHA256))

        let evaluation = await HybridWebAuthenticationDispatcher.evaluateServerTrust(
            of: { Self.makeTrust(certificateDER: der, anchored: false) },
            against: [pin]
        )

        XCTAssertEqual(evaluation, .failed(.untrusted))
    }

    func testChainMatchSkipsUnreadableCertificates() {
        let other = Data(repeating: 0xCD, count: 32)
        let pinned: Set<Data> = [Self.pinnedHash]
        typealias Dispatcher = HybridWebAuthenticationDispatcher
        XCTAssertEqual(Dispatcher.match(certificateHashes: [nil, Self.pinnedHash], against: pinned), .passed)
        XCTAssertEqual(Dispatcher.match(certificateHashes: [Self.pinnedHash, nil], against: pinned), .passed)
        XCTAssertEqual(Dispatcher.match(certificateHashes: [other, nil, other], against: pinned), .failed(.unreadableCertificate))
        XCTAssertEqual(Dispatcher.match(certificateHashes: [other, other], against: pinned), .failed(.noMatchingKey))
        XCTAssertEqual(Dispatcher.match(certificateHashes: [], against: pinned), .failed(.unreadableCertificate))
    }

    func testTrustEvaluationWithoutTrustIsUnreadable() async {
        let evaluation = await HybridWebAuthenticationDispatcher.evaluateServerTrust(of: { nil }, against: [Self.pinnedHash])

        XCTAssertEqual(evaluation, .failed(.unreadableCertificate))
    }

    // MARK: - Helpers

    private static let pinnedHash = Data(repeating: 0xAB, count: 32)
    private static let credential = URLCredential(user: "user", password: "secret", persistence: .forSession)

    private func pinnedConfiguration(
        observability: (any HybridWebObservabilitySink)? = nil
    ) -> HybridWebSessionConfiguration {
        var configuration = browserConfiguration("/")
        configuration.dataStore = .nonPersistent
        configuration.observability = observability
        configuration.navigation.publicKeyPins = [
            HybridWebPublicKeyPin(host: "api.example.com", sha256Base64: [Self.pinnedHash.base64EncodedString()]),
        ]
        return configuration
    }

    private static func challenge(
        host: String,
        port: Int = 443,
        protocol scheme: String = "https",
        method: String,
        previousFailureCount: Int = 0
    ) -> URLAuthenticationChallenge {
        URLAuthenticationChallenge(
            protectionSpace: URLProtectionSpace(
                host: host,
                port: port,
                protocol: scheme,
                realm: nil,
                authenticationMethod: method
            ),
            proposedCredential: nil,
            previousFailureCount: previousFailureCount,
            failureResponse: nil,
            error: nil,
            sender: TestChallengeSender()
        )
    }

    /// A trust for a self-signed fixture certificate under the basic X.509 policy, optionally
    /// anchored to itself. Built on the evaluator's queue, which must not be the main queue.
    private nonisolated static func makeTrust(certificateDER der: Data, anchored: Bool) -> SecTrust? {
        dispatchPrecondition(condition: .notOnQueue(.main))
        guard let certificate = SecCertificateCreateWithData(nil, der as CFData) else { return nil }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(certificate, SecPolicyCreateBasicX509(), &trust) == errSecSuccess,
              let trust
        else { return nil }
        SecTrustSetNetworkFetchAllowed(trust, false)
        if anchored {
            SecTrustSetAnchorCertificates(trust, [certificate] as CFArray)
        }
        return trust
    }
}

/// Collects the answers of completion handlers.
@MainActor
final class Recorder<Value> {
    var values: [Value] = []
}

final class TestChallengeSender: NSObject, URLAuthenticationChallengeSender {
    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
    func cancel(_ challenge: URLAuthenticationChallenge) {}
}

/// Answers with a fixed response and counts calls.
@MainActor
private final class StubHandler: HybridWebAuthenticationChallengeHandling {
    let response: HybridWebAuthenticationResponse?
    private(set) var calls = 0
    var failsWhenCalled = false
    var onCall: ((HybridWebSession) async -> Void)?

    init(_ response: HybridWebAuthenticationResponse?) {
        self.response = response
    }

    func session(
        _ session: HybridWebSession,
        respondTo challenge: URLAuthenticationChallenge
    ) async -> HybridWebAuthenticationResponse? {
        calls += 1
        if failsWhenCalled {
            XCTFail("The handler must not be asked")
        }
        await onCall?(session)
        return response
    }
}

/// Suspends until the test resumes it, like a handler waiting for a dialog that never answers.
@MainActor
private final class SuspendingHandler: HybridWebAuthenticationChallengeHandling {
    let started = TestSignal<Void>()
    private var continuation: CheckedContinuation<HybridWebAuthenticationResponse?, Never>?

    func session(
        _ session: HybridWebSession,
        respondTo challenge: URLAuthenticationChallenge
    ) async -> HybridWebAuthenticationResponse? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            started.send(())
        }
    }

    func resume(with response: HybridWebAuthenticationResponse?) {
        continuation?.resume(returning: response)
        continuation = nil
    }
}
