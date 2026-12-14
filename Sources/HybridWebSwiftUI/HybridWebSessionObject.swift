import Combine
import HybridWebRuntime

/// Publishes a session's state to SwiftUI views through `ObservableObject`.
///
/// Create one per session and keep it in a `@StateObject`. By default the object closes the session
/// when it is released, so the session lives exactly as long as the view that owns it.
@MainActor
public final class HybridWebSessionObject: ObservableObject {
    /// The session whose state this object publishes.
    public let session: HybridWebSession
    /// The session's current state.
    @Published public private(set) var state: HybridWebState

    private let closesSessionOnRelease: Bool
    private var subscription: AnyCancellable?

    /// - Parameters:
    ///   - session: The session to follow.
    ///   - closesSessionOnRelease: Whether releasing this object closes `session`. Pass `false` when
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
