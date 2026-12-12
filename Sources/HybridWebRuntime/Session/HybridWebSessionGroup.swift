import HybridWebCore
import WebKit

/// Tracks the sessions a host created, so they can be closed together and their data removed,
/// for example when the user signs out.
///
/// The host owns the group; there is no shared instance. The group holds sessions weakly and never
/// keeps one alive.
@MainActor
public final class HybridWebSessionGroup {
    private var sessions: [WeakSession] = []

    public init() {}

    /// Creates a session and adds it to the group.
    ///
    /// - Parameters:
    ///   - configuration: What the session loads and how.
    ///   - plugins: Bridge plugins; only allowed in `HybridWebMode/hybrid(_:)` sessions.
    public func makeSession(
        configuration: HybridWebSessionConfiguration,
        plugins: [any HybridWebBridgePlugin] = []
    ) throws(HybridWebConfigurationError) -> HybridWebSession {
        let session = try HybridWebSession(configuration: configuration, plugins: plugins)
        add(session)
        return session
    }

    /// Adds a session created elsewhere.
    public func add(_ session: HybridWebSession) {
        prune()
        guard !sessions.contains(where: { $0.session === session }) else { return }
        sessions.append(WeakSession(session: session))
    }

    /// Sessions that are still alive and not closed.
    public var liveSessions: [HybridWebSession] {
        prune()
        return sessions.compactMap(\.session).filter { !$0.isClosed }
    }

    /// Closes every live session.
    public func closeAll() {
        liveSessions.forEach { $0.close() }
        prune()
    }

    /// Closes every live session, then removes website data (cookies, storage, caches by default)
    /// from the default data store and from the stores of the closed sessions.
    public func invalidateAll(
        removing dataTypes: Set<String> = WKWebsiteDataStore.allWebsiteDataTypes()
    ) async {
        var stores: [WKWebsiteDataStore] = [.default()]
        for session in liveSessions {
            let store = session.webView.configuration.websiteDataStore
            if !stores.contains(where: { $0 === store }) {
                stores.append(store)
            }
            session.close()
        }
        prune()
        for store in stores {
            await store.removeData(ofTypes: dataTypes, modifiedSince: .distantPast)
        }
    }

    private func prune() {
        sessions.removeAll { $0.session == nil || $0.session?.isClosed == true }
    }

    private struct WeakSession {
        weak var session: HybridWebSession?
    }
}
