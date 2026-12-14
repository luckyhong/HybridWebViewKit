import HybridWebCore
import HybridWebRuntime

/// The frame that posts a message, as WebKit would report it.
///
/// A page cannot choose how WebKit reports its frame, so a test states it here. Access rules judge the
/// frame exactly as in an app: a sub-frame needs a rule whose frames are
/// `HybridWebBridgeFrameScope.allFrames`, and an opaque origin is never authorized.
public struct HybridWebBridgeTestFrame: Sendable, Hashable {
    /// The frame's security origin; `nil` for an opaque origin, for example a sandboxed iframe.
    public var origin: HybridWebOrigin?
    /// Whether the frame is the top-level document.
    public var isMainFrame: Bool

    init(origin: HybridWebOrigin?, isMainFrame: Bool) {
        self.origin = origin
        self.isMainFrame = isMainFrame
    }

    /// The top-level document of `origin`.
    public static func main(_ origin: HybridWebOrigin) -> Self {
        Self(origin: origin, isMainFrame: true)
    }

    /// A sub-frame, such as an iframe, of `origin`.
    public static func subframe(_ origin: HybridWebOrigin) -> Self {
        Self(origin: origin, isMainFrame: false)
    }

    /// A frame with an opaque origin, for example a sandboxed iframe. Access rules never authorize it.
    public static func opaque(isMainFrame: Bool = false) -> Self {
        Self(origin: nil, isMainFrame: isMainFrame)
    }

    /// The frame as the bridge kernel receives it from WebKit.
    var kernelFrame: HybridWebBridgeFrame {
        HybridWebBridgeFrame(origin: origin, isMainFrame: isMainFrame)
    }
}
