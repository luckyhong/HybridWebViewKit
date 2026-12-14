import Foundation

/// A diagnostic event. Events never contain page content, request parameters, cookie values or unredacted URLs.
public enum HybridWebEvent: Sendable, Equatable {
    /// The session started loading its content source or a host-requested reload.
    case loadStarted(url: HybridWebRedactedURL)
    /// The navigation policy chain decided a main-frame or sub-frame navigation.
    case navigationDecided(
        url: HybridWebRedactedURL,
        isMainFrame: Bool,
        decision: HybridWebNavigationDecisionKind,
        rule: HybridWebNavigationRule
    )
    /// A main-frame document finished loading.
    case loadFinished(url: HybridWebRedactedURL, duration: TimeInterval)
    /// A main-frame load failed. Cancellations are not reported.
    case loadFailed(url: HybridWebRedactedURL, error: HybridWebError)
    /// The web content process terminated.
    case contentProcessTerminated(url: HybridWebRedactedURL, willReload: Bool)
    /// The bridge became usable for a page, or the page stopped being trusted.
    case bridgeAvailabilityChanged(origin: String?, isAvailable: Bool, protocolVersion: HybridWebBridgeProtocolVersion?)
    /// A bridge request completed. `errorCode` is `nil` on success.
    case bridgeRequestCompleted(method: String, duration: TimeInterval, errorCode: HybridWebBridgeErrorCode?)
    /// A bridge message was rejected before reaching a plugin (bad format, unauthorized, over a limit).
    case bridgeMessageRejected(origin: String?, method: String?, errorCode: HybridWebBridgeErrorCode)
    /// A download changed state.
    case download(url: HybridWebRedactedURL, phase: HybridWebDownloadPhase)
    /// A server trust challenge failed a public key pin check; the connection was cancelled.
    case publicKeyPinMismatch(host: String, reason: HybridWebPinFailureReason)
    /// Cookie synchronization wrote a cookie that the other side did not store, or refused to overwrite
    /// (it kept the cookie it held before). That value is not written to that side again. The cookie's
    /// value is never included.
    case cookieSyncRejected(name: String, domain: String)
    /// A popup requested by the page changed state.
    case popup(HybridWebPopupEvent)
    /// A sign-in handed to the system's authentication session changed state.
    case externalAuthentication(HybridWebExternalAuthenticationEvent)
    /// The session released its web view.
    case sessionClosed
}

/// What happened to a window the page asked to open, for diagnostics.
public enum HybridWebPopupEvent: Sendable, Equatable {
    /// A child session was created and handed to the host to present.
    case opened
    /// No child session could be shown, so the request loaded in the opener's web view instead.
    case fellBackToCurrentView
    /// The popup closed before it finished its first navigation.
    case closedBeforeFirstNavigation
}

/// What happened to a sign-in handed to the system's authentication session, for diagnostics.
///
/// Recorded by `HybridWebExternalAuthenticator` (in `HybridWebCapabilities`) on the session that owns the
/// sign-in: the session whose navigation was handed off, or its opener when that session is a popup.
/// Nothing is recorded when the sign-in ends because that session closed.
public enum HybridWebExternalAuthenticationEvent: Sendable, Equatable {
    /// The system authentication session started.
    case started
    /// Another sign-in was already running, so this one was not started.
    case busy
    /// The identity provider redirected to the callback, and the sign-in ended with its URL. Recorded
    /// before the result is handled, whether or not the host handles results itself; the URL is not part
    /// of the event.
    case callbackReceived
    /// The default handling did not load the callback URL: it matched a hand-off rule, which would start
    /// another sign-in, or it was not an `http` or `https` URL of a browser-mode session, nor a trusted
    /// origin of a hybrid-mode session (for example a custom-scheme callback). Not recorded when the host
    /// handles results itself.
    case callbackDropped
    /// The person dismissed the system authentication session.
    case cancelled
    /// The system authentication session failed or could not start, for example without a window to
    /// present it from.
    case failed
}

/// Stages of a download, for diagnostics.
public enum HybridWebDownloadPhase: String, Sendable, Hashable {
    case started
    case finished
    case failed
    case cancelled
}

/// An event with the context it happened in.
public struct HybridWebEventRecord: Sendable, Equatable {
    /// Identifies the session; stable for the session's lifetime, unrelated to the user or device.
    public let sessionID: UUID
    public let mode: HybridWebModeKind
    public let timestamp: Date
    public let event: HybridWebEvent

    public init(sessionID: UUID, mode: HybridWebModeKind, timestamp: Date = Date(), event: HybridWebEvent) {
        self.sessionID = sessionID
        self.mode = mode
        self.timestamp = timestamp
        self.event = event
    }
}

/// Receives diagnostic events. Called on the main actor; implementations should return quickly.
public protocol HybridWebObservabilitySink: Sendable {
    @MainActor
    func record(_ record: HybridWebEventRecord)
}
