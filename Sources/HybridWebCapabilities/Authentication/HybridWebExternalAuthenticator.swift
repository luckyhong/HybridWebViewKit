import AuthenticationServices
import Combine
import Foundation
import HybridWebCore
import HybridWebRuntime
import UIKit

/// How a sign-in handed to the system's authentication session ended.
public enum HybridWebExternalAuthenticationResult: Sendable, Equatable {
    /// The identity provider redirected to the rule's callback; the URL carries its result, such as a code.
    case callback(URL)
    /// The person dismissed the system's authentication session.
    case cancelled
    /// The system's authentication session failed or could not start; the error's description.
    case failed(String)
}

/// Hands identity-provider sign-in pages to the system's authentication session
/// (`ASWebAuthenticationSession`) instead of loading them in the web view.
///
/// Identity providers such as Google refuse to sign people in inside embedded web views. With this router,
/// a page that sends its main frame, or a new window, to such a provider with a `GET` navigation gets the
/// system's sign-in sheet instead, and the provider's redirect to the rule's callback ends the sheet. The
/// hand-off carries only the URL, so `POST` navigations (for example a SAML POST binding) are not handed
/// off; they continue through the rest of the navigation rules.
///
/// ```swift
/// let authenticator = HybridWebExternalAuthenticator(
///     rules: [try .hosts(["accounts.example.com"], pathPrefix: "/oauth", callback: .customScheme("myapp"))],
///     fallbackRouteHandler: self
/// ) { result, session in
///     // Exchange the code natively, then load a trusted page or pass the result to the page.
/// }
/// configuration.navigation.hostPolicies.append(authenticator.navigationPolicy)
/// session.routeHandler = authenticator // Weak: keep the authenticator alive as long as the session.
/// ```
///
/// - Add ``navigationPolicy`` to the session's host policies and set the authenticator as the session's
///   route handler. The session holds route handlers weakly, so keep a strong reference to the
///   authenticator. One authenticator can serve several sessions; the system shows one sign-in at a time,
///   so a second hand-off while one is running is refused and recorded as
///   `HybridWebExternalAuthenticationEvent.busy`.
/// - Every URL routed to the authenticator is checked against the rules, including routes that pages
///   request through the bridge's router plugin: a matching one is handed off as well (the main-frame and
///   new-window restriction applies only to ``navigationPolicy``). Only URLs that match no rule go to
///   `fallbackRouteHandler`, which is held weakly as well.
/// - Without `completion`, a callback URL is loaded when the session may show it: in hybrid mode when its
///   origin is trusted by the bridge configuration, in browser mode when it is `http` or `https`, and in
///   either case only if it matches no rule (loading it would hand it off again). Any other callback, such
///   as a custom-scheme URL outside the trusted origins, is dropped and recorded as
///   `HybridWebExternalAuthenticationEvent.callbackDropped`. With `completion`, nothing is loaded; the
///   completion receives every result instead. A received callback, cancellation and failure are recorded
///   either way.
/// - A hand-off that a popup's navigation starts belongs to the popup's opener, as long as the opener
///   exists: the opener's window presents the sheet, the opener's closing cancels it, and the result
///   goes to the opener. The session ends a popup whose first navigation was routed; a popup that already
///   shows a page and is sent to the provider later stays open, and the callback still loads in the opener.
/// - When the session that owns the hand-off closes, the system session is cancelled and neither
///   `completion` nor the default handling runs. Each hand-off delivers its result at most once.
@MainActor
public final class HybridWebExternalAuthenticator: HybridWebRouteHandling {
    /// Starts the system's authentication session for `url`, presented over `session`, and calls the
    /// completion with its result once. Returns a closure that cancels the system session, or `nil` when it
    /// could not start; the completion is then not called.
    package typealias Launcher = @MainActor (
        URL,
        HybridWebExternalAuthenticationRule,
        HybridWebSession,
        @escaping @MainActor (HybridWebExternalAuthenticationResult) -> Void
    ) -> (@MainActor () -> Void)?

    /// The sign-in that is running: the session it belongs to and how to end it early.
    private final class Handoff {
        weak var session: HybridWebSession?
        var cancel: (@MainActor () -> Void)?
        var closeSubscription: AnyCancellable?

        init(session: HybridWebSession) {
            self.session = session
        }
    }

    private let rules: [HybridWebExternalAuthenticationRule]
    private weak var fallbackRouteHandler: (any HybridWebRouteHandling)?
    private let completion: (@MainActor (HybridWebExternalAuthenticationResult, HybridWebSession) -> Void)?
    private let launcher: Launcher
    private var handoff: Handoff?

    /// A synchronous host rule that routes main-frame navigations and new-window requests matching one of
    /// the rules. Add it to `HybridWebNavigationConfiguration.hostPolicies`.
    public nonisolated var navigationPolicy: any HybridWebNavigationPolicy {
        HybridWebExternalAuthenticationPolicy(rules: rules)
    }

    /// Creates an authenticator that uses `ASWebAuthenticationSession`.
    ///
    /// - Parameters:
    ///   - rules: The identity providers to hand off; the first matching rule applies.
    ///   - fallbackRouteHandler: Receives the URLs that match no rule. Not retained.
    ///   - completion: Receives every result with the session that owns the hand-off, replacing the
    ///     default handling. Not called once that session closed.
    public convenience init(
        rules: [HybridWebExternalAuthenticationRule],
        fallbackRouteHandler: (any HybridWebRouteHandling)? = nil,
        completion: (@MainActor (HybridWebExternalAuthenticationResult, HybridWebSession) -> Void)? = nil
    ) {
        self.init(
            rules: rules,
            fallbackRouteHandler: fallbackRouteHandler,
            completion: completion,
            launcher: HybridWebSystemAuthenticationLauncher.launch
        )
    }

    /// Creates an authenticator that starts sign-ins with `launcher`, for tests.
    package init(
        rules: [HybridWebExternalAuthenticationRule],
        fallbackRouteHandler: (any HybridWebRouteHandling)? = nil,
        completion: (@MainActor (HybridWebExternalAuthenticationResult, HybridWebSession) -> Void)? = nil,
        launcher: @escaping Launcher
    ) {
        self.rules = rules
        self.fallbackRouteHandler = fallbackRouteHandler
        self.completion = completion
        self.launcher = launcher
    }

    // MARK: - HybridWebRouteHandling

    /// Hands `url` to the system's authentication session when it matches a rule, and otherwise passes it
    /// to the fallback route handler. Returns whether the sign-in started, or the fallback's answer.
    public func route(_ url: URL, from session: HybridWebSession) -> Bool {
        guard let rule = rules.first(where: { $0.matches(url) }) else {
            return fallbackRouteHandler?.route(url, from: session) ?? false
        }
        // The opener owns every hand-off a popup starts: the session ends a popup whose first navigation was
        // routed, and a popup routed later stays open while the result still goes to the opener.
        let owner = session.isPopup ? (session.opener ?? session) : session
        guard owner.state.phase != .closed else { return false }
        guard handoff == nil else {
            owner.record(.externalAuthentication(.busy))
            return false
        }

        let current = Handoff(session: owner)
        handoff = current
        current.closeSubscription = owner.statePublisher.sink(
            receiveCompletion: { [weak self, weak current] _ in
                MainActor.assumeIsolated {
                    self?.cancel(current)
                }
            },
            receiveValue: { [weak self, weak current] state in
                MainActor.assumeIsolated {
                    if state.phase == .closed {
                        self?.cancel(current)
                    }
                }
            }
        )
        let cancel = launcher(url, rule, owner) { [weak self, weak current] result in
            self?.finish(current, with: result)
        }
        guard handoff === current else {
            // The launcher already finished, or the session closed while it started.
            cancel?()
            return cancel != nil
        }
        guard let cancel else {
            finish(current, with: .failed("The system authentication session could not start."))
            return false
        }
        current.cancel = cancel
        owner.record(.externalAuthentication(.started))
        return true
    }

    // MARK: - Ending a hand-off

    /// The session that owns the hand-off closed: ends the system session without delivering a result.
    private func cancel(_ ending: Handoff?) {
        guard let ending, handoff === ending else { return }
        handoff = nil
        ending.closeSubscription?.cancel()
        ending.closeSubscription = nil
        let cancel = ending.cancel
        ending.cancel = nil
        cancel?()
    }

    /// Delivers the result of the running hand-off, once.
    private func finish(_ ending: Handoff?, with result: HybridWebExternalAuthenticationResult) {
        guard let ending, handoff === ending else { return }
        handoff = nil
        ending.closeSubscription?.cancel()
        ending.closeSubscription = nil
        ending.cancel = nil
        guard let session = ending.session, session.state.phase != .closed else { return }
        switch result {
        case .callback:
            session.record(.externalAuthentication(.callbackReceived))
        case .cancelled:
            session.record(.externalAuthentication(.cancelled))
        case .failed:
            session.record(.externalAuthentication(.failed))
        }
        if let completion {
            completion(result, session)
        } else if case .callback(let url) = result {
            loadCallback(url, in: session)
        }
    }

    /// Default handling: loads a callback the session may show, or drops it.
    private func loadCallback(_ url: URL, in session: HybridWebSession) {
        let mayLoad: Bool
        if rules.contains(where: { $0.matches(url) }) {
            // Loading it would hand it off again, and again after that.
            mayLoad = false
        } else {
            mayLoad = Self.sessionMayShow(url, mode: session.configuration.mode)
        }
        guard mayLoad else {
            session.record(.externalAuthentication(.callbackDropped))
            return
        }
        session.webView.load(URLRequest(url: url))
    }

    private static func sessionMayShow(_ url: URL, mode: HybridWebMode) -> Bool {
        switch mode {
        case .hybrid(let bridge):
            HybridWebOrigin(url: url).map { bridge.trusts($0, isMainFrame: true) } ?? false
        case .browser:
            ["http", "https"].contains(url.scheme?.lowercased())
        case .localDocument:
            false
        }
    }
}

/// Starts `ASWebAuthenticationSession` for ``HybridWebExternalAuthenticator``.
@MainActor
enum HybridWebSystemAuthenticationLauncher {
    static func launch(
        url: URL,
        rule: HybridWebExternalAuthenticationRule,
        session: HybridWebSession,
        completion: @escaping @MainActor (HybridWebExternalAuthenticationResult) -> Void
    ) -> (@MainActor () -> Void)? {
        guard let anchor = session.webView.window ?? foregroundKeyWindow() else { return nil }
        let handler = completionHandler(delivering: completion)
        let authenticationSession: ASWebAuthenticationSession
        switch rule.callback {
        case .customScheme(let scheme):
            authenticationSession = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: scheme,
                completionHandler: handler
            )
        case .https(let host, let path):
            guard #available(iOS 17.4, *) else { return nil }
            authenticationSession = ASWebAuthenticationSession(
                url: url,
                callback: .https(host: host, path: path),
                completionHandler: handler
            )
        }
        // The session holds its presentation context provider weakly; the cancel closure keeps it alive
        // for as long as the hand-off runs.
        let anchorProvider = HybridWebAuthenticationAnchorProvider(anchor: anchor)
        authenticationSession.presentationContextProvider = anchorProvider
        authenticationSession.prefersEphemeralWebBrowserSession = rule.prefersEphemeralSession
        guard authenticationSession.start() else { return nil }
        return {
            withExtendedLifetime(anchorProvider) {
                authenticationSession.cancel()
            }
        }
    }

    /// The key window of the first scene in the foreground.
    private static func foregroundKeyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .keyWindow
    }

    /// The system calls the completion handler on any thread; the result is delivered on the main actor.
    private nonisolated static func completionHandler(
        delivering completion: @escaping @MainActor (HybridWebExternalAuthenticationResult) -> Void
    ) -> @Sendable (URL?, (any Error)?) -> Void {
        { @Sendable callbackURL, error in
            let result: HybridWebExternalAuthenticationResult
            if let callbackURL {
                result = .callback(callbackURL)
            } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                result = .cancelled
            } else {
                result = .failed(error?.localizedDescription ?? "The sign-in ended without a callback URL.")
            }
            Task { @MainActor in
                completion(result)
            }
        }
    }
}

/// Presents the system's authentication session over a window that is kept for the session's duration.
private final class HybridWebAuthenticationAnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let anchor: ASPresentationAnchor

    init(anchor: ASPresentationAnchor) {
        self.anchor = anchor
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor
    }
}
