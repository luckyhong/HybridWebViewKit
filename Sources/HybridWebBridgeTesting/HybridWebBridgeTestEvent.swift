import HybridWebCore

/// An event a plugin emitted with `HybridWebSession.emit(_:)`, as the harness recorded it.
///
/// The harness never runs JavaScript. It records each event and states whether the bridge would have
/// handed it to the page.
public struct HybridWebBridgeTestEvent: Sendable, Equatable {
    /// The event as the plugin emitted it.
    public let event: HybridWebBridgeEvent
    /// Whether the page would have received it. `false` when no plugin declares the event, the main
    /// frame has not completed the handshake, the main frame's origin is not granted the event's
    /// namespace, or the message is over the size limit.
    public let wasDelivered: Bool
}

/// Thrown by `HybridWebBridgeTestHarness.waitForEvent(_:timeout:)` when no matching event arrived in time.
public struct HybridWebBridgeTestTimeout: Error, Sendable {}
