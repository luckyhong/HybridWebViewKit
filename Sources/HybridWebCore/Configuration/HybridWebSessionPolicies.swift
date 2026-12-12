import Foundation

/// Where a session keeps cookies, caches and web storage.
public enum HybridWebDataStorePolicy: Sendable, Equatable {
    /// The app's shared persistent store. Sessions see each other's cookies and storage.
    case `default`
    /// A private in-memory store owned by one session and discarded with it.
    case nonPersistent
    /// A persistent store separate from the default one. Requires iOS 17.
    case identified(UUID)
}

/// Automatic recovery after the web content process terminates (for example under memory pressure).
public struct HybridWebRecoveryPolicy: Sendable, Equatable {
    /// Whether the session reloads by itself. Content that is not idempotent (a `POST` request) is never
    /// reloaded automatically; the session reports the failure instead.
    public var reloadsAutomatically: Bool
    /// Maximum automatic reloads within ``automaticReloadWindow``. Further terminations are reported as failures.
    public var maxAutomaticReloads: Int
    /// Seconds over which automatic reloads are counted.
    public var automaticReloadWindow: TimeInterval
    /// Whether the session checks its page each time the app becomes active.
    ///
    /// WebKit does not always report a web content process that the system ended while the app was in
    /// the background, which leaves a blank page. With this on, a page that lost its document, or whose
    /// content process no longer answers, is treated as terminated and recovered under the rules above.
    public var checksContentOnForeground: Bool

    public init(
        reloadsAutomatically: Bool = true,
        maxAutomaticReloads: Int = 2,
        automaticReloadWindow: TimeInterval = 60,
        checksContentOnForeground: Bool = true
    ) {
        self.reloadsAutomatically = reloadsAutomatically
        self.maxAutomaticReloads = maxAutomaticReloads
        self.automaticReloadWindow = automaticReloadWindow
        self.checksContentOnForeground = checksContentOnForeground
    }
}

/// Audio and video behavior.
public struct HybridWebMediaPolicy: Sendable, Equatable {
    /// Whether videos play inline instead of full screen.
    public var allowsInlinePlayback: Bool
    /// Whether media playback must start from a user gesture.
    public var requiresUserActionForPlayback: Bool
    public var allowsPictureInPicture: Bool
    public var allowsAirPlay: Bool
    /// Response to pages asking for the camera or microphone through `getUserMedia`.
    public var captureRequests: HybridWebMediaCaptureDecision

    public init(
        allowsInlinePlayback: Bool = true,
        requiresUserActionForPlayback: Bool = true,
        allowsPictureInPicture: Bool = true,
        allowsAirPlay: Bool = true,
        captureRequests: HybridWebMediaCaptureDecision = .deny
    ) {
        self.allowsInlinePlayback = allowsInlinePlayback
        self.requiresUserActionForPlayback = requiresUserActionForPlayback
        self.allowsPictureInPicture = allowsPictureInPicture
        self.allowsAirPlay = allowsAirPlay
        self.captureRequests = captureRequests
    }
}

/// Response to a camera or microphone request from a page.
public enum HybridWebMediaCaptureDecision: Sendable, Equatable {
    /// Refuse without asking the user.
    case deny
    /// Let WebKit ask the user (the system prompt still requires usage descriptions in the app).
    case prompt
    /// Grant pages of matching origins without WebKit's per-page prompt, and refuse all others.
    ///
    /// The origin is WebKit's security origin of the requesting frame. The system camera and microphone
    /// permission is still asked once per app, which requires `NSCameraUsageDescription` and
    /// `NSMicrophoneUsageDescription`. List only origins you control, such as your own video-call page.
    case grant(origins: [HybridWebOriginMatcher])

    /// The answer for a request from `origin`; `nil` (an opaque origin) is never granted.
    public func permission(for origin: HybridWebOrigin?) -> HybridWebMediaCapturePermission {
        switch self {
        case .deny:
            return .deny
        case .prompt:
            return .prompt
        case .grant(let matchers):
            guard let origin, matchers.contains(where: { $0.matches(origin) }) else { return .deny }
            return .grant
        }
    }
}

/// The answer given to one camera or microphone request.
public enum HybridWebMediaCapturePermission: Sendable, Equatable {
    case grant
    case deny
    case prompt
}

/// Whether and how pages may download files.
public struct HybridWebDownloadPolicy: Sendable, Equatable {
    /// Whether downloads are allowed at all. When `false`, download navigations are cancelled.
    public var isEnabled: Bool
    /// Responses that cannot be displayed (for example `application/zip`) become downloads instead of errors.
    public var downloadsUndisplayableResponses: Bool
    /// Largest accepted download in bytes, or `nil` for no limit. Larger downloads are cancelled.
    public var maxBytes: Int64?

    public init(
        isEnabled: Bool = false,
        downloadsUndisplayableResponses: Bool = true,
        maxBytes: Int64? = 100 * 1_024 * 1_024
    ) {
        self.isEnabled = isEnabled
        self.downloadsUndisplayableResponses = downloadsUndisplayableResponses
        self.maxBytes = maxBytes
    }

    /// Downloads are off.
    public static let disabled = HybridWebDownloadPolicy()
}

/// Built-in WebKit interactions a page gets. Defaults keep WebKit's own behavior off or unchanged.
public struct HybridWebInteractionPolicy: Sendable, Equatable {
    /// Whether the system find panel (Find in Page) is available. Applied on iOS 16 and later.
    public var allowsFindInteraction: Bool
    /// Whether pages may show elements full screen through the Fullscreen API. Applied on iOS 15.4 and later.
    public var allowsElementFullscreen: Bool
    /// How Apple Intelligence Writing Tools may act on text in the page. Applied on iOS 18 and later.
    public var writingTools: HybridWebWritingToolsBehavior

    public init(
        allowsFindInteraction: Bool = false,
        allowsElementFullscreen: Bool = false,
        writingTools: HybridWebWritingToolsBehavior = .systemDefault
    ) {
        self.allowsFindInteraction = allowsFindInteraction
        self.allowsElementFullscreen = allowsElementFullscreen
        self.writingTools = writingTools
    }
}

/// Writing Tools behavior for a web view, mirroring `UIWritingToolsBehavior`.
public enum HybridWebWritingToolsBehavior: Sendable, Equatable {
    /// WebKit's default.
    case systemDefault
    /// Writing Tools are unavailable, for pages whose text must not be rewritten.
    case none
    /// Writing Tools show results in a panel instead of editing the page.
    case limited
    /// Writing Tools may edit text in place.
    case complete
}

/// Developer options. Leave them off in release builds.
public struct HybridWebDebugOptions: Sendable, Equatable {
    /// Whether Safari Web Inspector can attach. Applied on iOS 16.4 and later; ignored before.
    public var isInspectable: Bool
    /// Whether every completed bridge request is reported to the observability sink as
    /// ``HybridWebEvent/bridgeRequestCompleted(method:duration:errorCode:)``, with its method name.
    /// Parameters and results are never reported. Rejected messages and bridge availability changes
    /// are security signals and are reported whatever this option says.
    public var tracesBridgeMessages: Bool

    public init(isInspectable: Bool = false, tracesBridgeMessages: Bool = false) {
        self.isInspectable = isInspectable
        self.tracesBridgeMessages = tracesBridgeMessages
    }
}
