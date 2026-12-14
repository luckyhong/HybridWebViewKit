import Combine
import HybridWebRuntime
import Observation

/// Publishes a session's state to SwiftUI views through Observation, on iOS 17 and later.
///
/// Behaves like `HybridWebSessionObject`: keep it in a `@State` and, by default, it closes the session
/// when it is released.
@available(iOS 17.0, *)
@MainActor
@Observable
public final class HybridWebSessionModel {
    /// The session whose state this model publishes.
    @ObservationIgnored public let session: HybridWebSession
    /// The session's current state.
    public private(set) var state: HybridWebState

    @ObservationIgnored private let closesSessionOnRelease: Bool
    @ObservationIgnored private var subscription: AnyCancellable?

    /// - Parameters:
    ///   - session: The session to follow.
    ///   - closesSessionOnRelease: Whether releasing this model closes `session`. Pass `false` when
    ///     the host owns the session's lifetime.
    public init(session: HybridWebSession, closesSessionOnRelease: Bool = true) {
        self.session = session
        self.closesSessionOnRelease = closesSessionOnRelease
        state = session.state
        subscription = session.statePublisher.sink { [weak self] state in
            MainActor.assumeIsolated { self?.state = state }
        }
    }

    deinit {
        if closesSessionOnRelease {
            Task { @MainActor [session] in session.close() }
        }
    }
}
