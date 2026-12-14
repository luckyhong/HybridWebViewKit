import Combine
import HybridWebRuntime
import Observation

/// Publishes a session's state to SwiftUI views through Observation, on iOS 17 and later.
///
/// Behaves like `HybridWebSessionObject`: by default it closes the session when it is released.
///
/// Unlike `@StateObject`, `@State var model = HybridWebSessionModel(session: session)` evaluates its
/// initial value every time the parent re-creates the view, and each discarded instance closes the
/// session on release. Build the model once instead, in one of two ways:
/// - Create it in a model owned by a parent, which holds it for as long as the session is shown.
/// - Declare `@State private var model: HybridWebSessionModel?` and create it in `.task` or
///   `.onAppear` when it is `nil`.
///
/// Exactly one state object per session may close it; a session that several owners share must be
/// wrapped with `closesSessionOnRelease: false`.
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
