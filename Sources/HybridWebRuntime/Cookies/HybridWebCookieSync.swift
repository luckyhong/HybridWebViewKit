import Combine
import Foundation
import HybridWebCore

/// Keeps selected cookies equal between an `HTTPCookieStorage` and a session's website data store.
///
/// Typical use: the app signs in natively and the page needs the session cookie, or the page signs in
/// and the app's own requests need it. Without a sync object nothing is synchronized.
///
/// ```swift
/// let sync = HybridWebCookieSync(session: session, domains: [.domainAndSubdomains("example.com")])
/// await sync.start()
/// ```
///
/// - Only cookies whose domain matches one of `domains` are read, written or deleted, on either side.
/// - HTTP-only cookies are left alone on both sides unless `includesHTTPOnlyCookies` is `true`. Without
///   that option, a cookie is also never written over, or deleted in place of, an HTTP-only cookie with
///   the same name, domain and path.
/// - ``start()`` first copies native cookies the web side lacks or holds differently, then web cookies
///   the native side lacks. After that, additions, changes and deletions on one side are copied to the
///   other; an expired cookie counts as deleted. When both sides changed the same cookie, the native value
///   wins. Native changes are noticed through `NSHTTPCookieManagerCookiesChanged`, web changes through
///   WebKit's cookie store observer and, because that observer does not report every change, on every
///   main-frame commit.
/// - On the iOS 18.3 and 26.0 simulators, WebKit's observer reported no changes for `.nonPersistent` or
///   `.identified` data stores (not verified on devices). With such a store, a cookie the page sets without
///   a main-frame commit, for example with `fetch`, reaches the app only at the next commit or the next
///   change on the app's side.
/// - A cookie the other side does not store, or refuses to overwrite (it still holds the cookie it had
///   before the write), is recorded once per value as `HybridWebEvent.cookieSyncRejected(name:domain:)`,
///   without its value, and that value is not written to that side again. A cookie stored with other
///   attributes is taken as stored. Any other value that side holds when the round checks counts as a
///   change made there, except value rewrites the two stores repeat or apply inversely, which are taken as
///   stored so that the stores settle.
/// - Synchronization stops when you call ``stop()``, when the session closes, or when this object is
///   released. A stopped sync cannot be started again; create a new one.
///
/// The website data store may be shared with other sessions (the `.default` store is shared by every
/// session that uses it), and so are its cookies.
@MainActor
public final class HybridWebCookieSync {
    private enum Phase {
        case idle
        case running
        case stopped
    }

    private weak var session: HybridWebSession?
    private let nativeStorage: HTTPCookieStorage
    private let includesHTTPOnlyCookies: Bool
    private var planner: HybridWebCookieSyncPlanner
    private let changeObserver: HybridWebCookieChangeObserver
    private var stateSubscription: AnyCancellable?
    private var phase = Phase.idle
    /// The session phase last seen, to recognize a new main-frame commit.
    private var sessionPhase: HybridWebPhase?
    private var hasAligned = false
    private var isAligning = false
    private var needsAnotherRound = false

    /// Creates a sync object. Nothing happens until ``start()``.
    ///
    /// - Parameters:
    ///   - session: The session whose website data store is synchronized. Not retained.
    ///   - nativeStorage: The app-side cookie storage.
    ///   - domains: The cookie domains to synchronize. Must not be empty, and no domain may be empty once
    ///     a leading dot is removed.
    ///   - direction: Which way changes flow.
    ///   - includesHTTPOnlyCookies: Whether HTTP-only cookies are synchronized as well.
    public init(
        session: HybridWebSession,
        nativeStorage: HTTPCookieStorage = .shared,
        domains: [HybridWebCookieDomain],
        direction: HybridWebCookieSyncDirection = .bidirectional,
        includesHTTPOnlyCookies: Bool = false
    ) {
        if domains.isEmpty {
            preconditionFailure("HybridWebCookieSync needs at least one domain to synchronize.")
        }
        if domains.contains(where: \.isEmpty) {
            preconditionFailure("HybridWebCookieSync needs non-empty cookie domains.")
        }
        self.session = session
        self.nativeStorage = nativeStorage
        self.includesHTTPOnlyCookies = includesHTTPOnlyCookies
        planner = HybridWebCookieSyncPlanner(
            domains: domains,
            direction: direction,
            includesHTTPOnly: includesHTTPOnlyCookies
        )
        changeObserver = HybridWebCookieChangeObserver(
            cookieStore: session.webView.configuration.websiteDataStore.httpCookieStore,
            nativeStorage: nativeStorage
        )
        changeObserver.onChange = { [weak self] in
            self?.requestRound()
        }
    }

    deinit {
        // `deinit` is not isolated to the main actor, where the observer has to be unregistered.
        let observer = changeObserver
        Task { @MainActor in
            observer.invalidate()
        }
    }

    /// Whether the sync is between ``start()`` and its end.
    package var isRunning: Bool {
        phase == .running
    }

    /// Aligns both sides once, then keeps them aligned. Returns after the initial alignment.
    ///
    /// Does nothing when the sync already started or stopped, or when the session is closed. A second call
    /// while the first is still aligning returns at once, without waiting for that alignment.
    public func start() async {
        guard phase == .idle else { return }
        guard let session, session.state.phase != .closed else {
            phase = .stopped
            return
        }
        phase = .running
        sessionPhase = session.state.phase
        stateSubscription = session.statePublisher.sink(
            receiveCompletion: { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.stop()
                }
            },
            receiveValue: { [weak self] state in
                MainActor.assumeIsolated {
                    self?.sessionStateDidChange(state)
                }
            }
        )
        changeObserver.install()
        await alignUntilSettled()
    }

    /// Stops synchronizing. Idempotent.
    ///
    /// No new write or deletion starts afterwards; one already in progress, such as a deletion from the web
    /// view's cookie store, may still complete.
    public func stop() {
        guard phase != .stopped else { return }
        phase = .stopped
        changeObserver.invalidate()
        stateSubscription?.cancel()
        stateSubscription = nil
    }

    // MARK: - Rounds

    private func sessionStateDidChange(_ state: HybridWebState) {
        let previous = sessionPhase
        sessionPhase = state.phase
        if state.phase == .closed {
            stop()
        } else if state.phase == .interactive, previous != .interactive {
            // A main-frame document was committed. Cookie store notifications can arrive late or not at
            // all on some system versions, so align once more.
            requestRound()
        }
    }

    private func requestRound() {
        guard phase == .running else { return }
        if isAligning {
            needsAnotherRound = true
        } else {
            Task { [weak self] in
                await self?.alignUntilSettled()
            }
        }
    }

    /// Runs rounds one at a time; changes reported during a round lead to exactly one more round.
    private func alignUntilSettled() async {
        guard !isAligning else {
            needsAnotherRound = true
            return
        }
        isAligning = true
        defer { isAligning = false }
        repeat {
            needsAnotherRound = false
            await alignOnce()
        } while needsAnotherRound && phase == .running
    }

    private func alignOnce() async {
        guard phase == .running else { return }
        guard let session else {
            stop()
            return
        }
        let (native, web) = await currentCookies(of: session)
        guard phase == .running else { return }
        let plan = hasAligned
            ? planner.plan(native: native, web: web, now: Date())
            : planner.initialPlan(native: native, web: web, now: Date())
        hasAligned = true
        // Nothing written, so nothing to check: refusals and rewrites concern written keys only, and the
        // planner already expects each side to hold what was just read.
        guard !plan.isEmpty else { return }
        await apply(plan, to: session)
        guard phase == .running else { return }
        let (nativeAfter, webAfter) = await currentCookies(of: session)
        guard phase == .running else { return }
        for cookie in planner.recordObserved(native: nativeAfter, web: webAfter, now: Date()) {
            session.record(.cookieSyncRejected(name: cookie.name, domain: cookie.domain))
        }
    }

    private func currentCookies(
        of session: HybridWebSession
    ) async -> (native: [HybridWebCookie], web: [HybridWebCookie]) {
        let web = await session.cookies()
        let native = (nativeStorage.cookies ?? []).map(HybridWebCookie.init)
        return (native, web)
    }

    /// Performs `plan`, checking before every step that the sync is still running.
    private func apply(_ plan: HybridWebCookieSyncPlan, to session: HybridWebSession) async {
        let includesHTTPOnly = includesHTTPOnlyCookies
        for cookie in plan.toWeb {
            guard phase == .running else { return }
            await session.setCookie(cookie)
        }
        if !plan.deleteFromWeb.isEmpty {
            guard phase == .running else { return }
            let keys = Set(plan.deleteFromWeb)
            await session.deleteCookies { cookie in
                keys.contains(cookie.key) && (includesHTTPOnly || !cookie.isHTTPOnly)
            }
        }
        guard phase == .running else { return }
        for cookie in plan.toNative {
            if let httpCookie = cookie.httpCookie {
                nativeStorage.setCookie(httpCookie)
            }
        }
        if !plan.deleteFromNative.isEmpty {
            let keys = Set(plan.deleteFromNative)
            for stored in nativeStorage.cookies ?? [] {
                let cookie = HybridWebCookie(stored)
                if keys.contains(cookie.key), includesHTTPOnly || !cookie.isHTTPOnly {
                    nativeStorage.deleteCookie(stored)
                }
            }
        }
    }
}
