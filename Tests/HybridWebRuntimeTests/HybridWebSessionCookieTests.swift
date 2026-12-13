@_spi(HybridWebUnsafe) import HybridWebRuntime
import HybridWebCore
import HybridWebTestSupport
import WebKit
import XCTest

final class HybridWebSessionCookieTests: RuntimeTestCase {
    private func makeNonPersistentSession(_ path: String = "/index.html") throws -> HybridWebSession {
        var configuration = browserConfiguration(path)
        configuration.dataStore = .nonPersistent
        return try makeSession(configuration)
    }

    private func localCookie(_ name: String, value: String = "1", path: String = "/") -> HybridWebCookie {
        HybridWebCookie(
            name: name, value: value, domain: "127.0.0.1", path: path,
            isSecure: false, isHTTPOnly: false, sameSite: nil
        )
    }

    func testSetThenReadCookie() async throws {
        let session = try makeNonPersistentSession()
        let stored = await session.setCookie(localCookie("s", value: "abc"))
        XCTAssertTrue(stored)
        let cookies = await session.cookies(for: server.url("/"))
        XCTAssertEqual(cookies.map(\.name), ["s"])
        XCTAssertEqual(cookies.first?.value, "abc")
        XCTAssertEqual(cookies.first?.domain, "127.0.0.1")
    }

    func testCookiesForURLFiltersByApplicability() async throws {
        let session = try makeNonPersistentSession()
        let rootStored = await session.setCookie(localCookie("root"))
        let deepStored = await session.setCookie(localCookie("deep", path: "/deep"))
        XCTAssertTrue(rootStored)
        XCTAssertTrue(deepStored)

        let atRoot = await session.cookies(for: server.url("/"))
        XCTAssertEqual(atRoot.map(\.name), ["root"])
        let all = await session.cookies()
        XCTAssertEqual(Set(all.map(\.name)), ["root", "deep"])
    }

    func testPageCookieIsVisible() async throws {
        server.route("/index.html", response: .html("<p>ok</p>"))
        let session = try makeNonPersistentSession()
        session.load()
        try await session.waitForFinish()
        _ = try await session.evaluateJavaScript("document.cookie = 'p=1; path=/'; true")
        let cookies = await session.cookies()
        XCTAssertTrue(cookies.contains { $0.name == "p" && $0.value == "1" })
    }

    func testDeleteCookies() async throws {
        server.route("/index.html", response: .html("<p>ok</p>"))
        let session = try makeNonPersistentSession()
        session.load()
        try await session.waitForFinish()
        _ = try await session.evaluateJavaScript("document.cookie = 'p=1; path=/'; true")
        let kept = await session.setCookie(localCookie("keep"))
        XCTAssertTrue(kept)

        await session.deleteCookies { $0.name == "p" }
        let cookies = await session.cookies()
        XCTAssertEqual(cookies.map(\.name), ["keep"])
    }

    func testDeleteCookiesRemovesDomainCookie() async throws {
        let session = try makeNonPersistentSession()
        let stored = await session.setCookie(
            HybridWebCookie(name: "d", value: "1", domain: ".example.com", isSecure: false, isHTTPOnly: false)
        )
        XCTAssertTrue(stored)
        let before = await session.cookies()
        XCTAssertEqual(before.map(\.domain), [".example.com"])

        await session.deleteCookies { $0.name == "d" }
        let after = await session.cookies()
        XCTAssertTrue(after.isEmpty)
    }

    func testInvalidCookieIsRefused() async throws {
        let session = try makeNonPersistentSession()
        let stored = await session.setCookie(
            HybridWebCookie(name: "bad", value: "1", domain: "", isSecure: false)
        )
        XCTAssertFalse(stored)
        let cookies = await session.cookies()
        XCTAssertTrue(cookies.isEmpty)
    }
}

// MARK: - Synchronization with HTTPCookieStorage

extension HybridWebSessionCookieTests {
    /// A cookie storage apart from `HTTPCookieStorage.shared`, emptied before and after each test.
    ///
    /// `HTTPCookieStorage.sharedCookieStorage(forGroupContainerIdentifier:)` works in the simulator test
    /// runner without an app group entitlement: each identifier gives a separate storage that posts
    /// `NSHTTPCookieManagerCookiesChanged` with itself as the object. The simulator registers a group
    /// container for every identifier, which a test cannot remove, so all tests share one fixed identifier
    /// instead of creating a container per test.
    private func makeNativeStorage() -> HTTPCookieStorage {
        let storage = HTTPCookieStorage.sharedCookieStorage(forGroupContainerIdentifier: "hybridweb.test.cookies")
        storage.cookies?.forEach(storage.deleteCookie)
        addTeardownBlock {
            storage.cookies?.forEach(storage.deleteCookie)
        }
        return storage
    }

    /// A session on the default website data store, whose cookies are cleared before and after the test.
    ///
    /// On the iOS 18.3 and 26.0 simulators, `WKHTTPCookieStoreObserver` reports cookie changes of the
    /// default store, but none for `.nonPersistent` or `.identified` stores (at most one stray callback
    /// right after registering), whether the observer is added before or after the store is first read or
    /// a page is loaded, or added again after the first commit. Not verified on devices. Tests in which the
    /// web side has to report a change, to the sync or to `waitForCookies`, therefore use the default store.
    private func makeDefaultStoreSession() async throws -> HybridWebSession {
        await Self.clearDefaultStoreCookies()
        addTeardownBlock { @MainActor in
            await Self.clearDefaultStoreCookies()
        }
        return try makeSession(browserConfiguration("/index.html"))
    }

    private static func clearDefaultStoreCookies() async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in await store.allCookies() {
            await store.deleteCookie(cookie)
        }
    }

    private func makeSync(
        _ session: HybridWebSession,
        storage: HTTPCookieStorage,
        domains: [HybridWebCookieDomain] = [.exact("127.0.0.1")]
    ) -> HybridWebCookieSync {
        let sync = HybridWebCookieSync(session: session, nativeStorage: storage, domains: domains)
        addTeardownBlock { @MainActor in sync.stop() }
        return sync
    }

    private func setNative(_ cookie: HybridWebCookie, in storage: HTTPCookieStorage) throws {
        storage.setCookie(try XCTUnwrap(cookie.httpCookie))
    }

    private func nativeNames(_ storage: HTTPCookieStorage) -> Set<String> {
        Set((storage.cookies ?? []).map(\.name))
    }

    /// Waits until `condition` holds for the native and web cookies, checking again on every change of either.
    private func waitForCookies(
        native storage: HTTPCookieStorage,
        web session: HybridWebSession,
        timeout: TimeInterval = 5,
        _ condition: @escaping @MainActor (_ native: [HybridWebCookie], _ web: [HybridWebCookie]) -> Bool
    ) async throws {
        let probe = CookieChangeProbe(storage: storage, session: session, condition: condition)
        defer { probe.invalidate() }
        try await probe.satisfied.value(timeout: timeout)
    }

    func testNativeCookieReachesPage() async throws {
        server.route("/index.html", response: .html("<p>ok</p>"))
        let storage = makeNativeStorage()
        try setNative(localCookie("n"), in: storage)
        let session = try makeNonPersistentSession()
        let sync = makeSync(session, storage: storage)

        await sync.start()
        session.load()
        try await session.waitForFinish()

        let pageCookies = try await session.evaluateJavaScript("document.cookie").stringValue ?? ""
        XCTAssertTrue(pageCookies.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.contains("n=1"))
    }

    func testPageCookieReachesNative() async throws {
        server.route("/index.html", response: .html("<p>ok</p>"))
        let storage = makeNativeStorage()
        let session = try await makeDefaultStoreSession()
        let sync = makeSync(session, storage: storage)

        await sync.start()
        session.load()
        try await session.waitForFinish()
        _ = try await session.evaluateJavaScript("document.cookie = 'w=1; path=/'; true")

        try await waitForCookies(native: storage, web: session) { native, _ in
            native.contains { $0.name == "w" && $0.value == "1" && $0.domain == "127.0.0.1" }
        }
    }

    func testPageCookieReachesNativeOnNextCommit() async throws {
        // Without change reports from WebKit (here: a non-persistent store), the next main-frame commit
        // picks up what the page wrote.
        server.route("/index.html", response: .html("<p>ok</p>"))
        server.route("/next.html", response: .html("<p>next</p>"))
        let storage = makeNativeStorage()
        let session = try makeNonPersistentSession()
        let sync = makeSync(session, storage: storage)

        await sync.start()
        session.load()
        try await session.waitForFinish()
        _ = try await session.evaluateJavaScript("document.cookie = 'w=1; path=/'; location.href = '/next.html'; true")

        try await waitForCookies(native: storage, web: session) { native, _ in
            native.contains { $0.name == "w" && $0.value == "1" }
        }
    }

    func testDeletionPropagates() async throws {
        let storage = makeNativeStorage()
        try setNative(localCookie("n"), in: storage)
        let session = try await makeDefaultStoreSession()
        let sync = makeSync(session, storage: storage)

        await sync.start()
        let synced = await session.cookies()
        XCTAssertTrue(synced.contains { $0.name == "n" })

        for cookie in storage.cookies ?? [] where cookie.name == "n" {
            storage.deleteCookie(cookie)
        }

        try await waitForCookies(native: storage, web: session) { _, web in
            !web.contains { $0.name == "n" }
        }
    }

    func testOutsideDomainUntouched() async throws {
        let storage = makeNativeStorage()
        try setNative(localCookie("n"), in: storage)
        try setNative(
            HybridWebCookie(name: "nativeOnly", value: "1", domain: "native.example", isSecure: false, isHTTPOnly: false),
            in: storage
        )
        let session = try await makeDefaultStoreSession()
        let webOnlyStored = await session.setCookie(
            HybridWebCookie(name: "webOnly", value: "1", domain: "web.example", isSecure: false, isHTTPOnly: false)
        )
        XCTAssertTrue(webOnlyStored)
        let sync = makeSync(session, storage: storage)

        await sync.start()

        let web = await session.cookies()
        XCTAssertEqual(Set(web.map(\.name)), ["n", "webOnly"])
        XCTAssertEqual(nativeNames(storage), ["n", "nativeOnly"])

        // A change outside the allow-list after the initial alignment stays on its side as well.
        let laterStored = await session.setCookie(
            HybridWebCookie(name: "webLater", value: "1", domain: "web.example", isSecure: false, isHTTPOnly: false)
        )
        XCTAssertTrue(laterStored)
        let insideStored = await session.setCookie(localCookie("inside"))
        XCTAssertTrue(insideStored)
        try await waitForCookies(native: storage, web: session) { native, _ in
            native.contains { $0.name == "inside" }
        }
        XCTAssertEqual(nativeNames(storage), ["n", "nativeOnly", "inside"])
    }

    func testStopsWhenSessionCloses() async throws {
        let storage = makeNativeStorage()
        let closing = try makeNonPersistentSession()
        let closingSync = makeSync(closing, storage: storage)
        // A second session on the same native storage shows when a native change has been handled.
        let control = try await makeDefaultStoreSession()
        let controlSync = makeSync(control, storage: storage)
        await closingSync.start()
        await controlSync.start()
        XCTAssertTrue(closingSync.isRunning)

        closing.close()
        XCTAssertFalse(closingSync.isRunning)
        try setNative(localCookie("late"), in: storage)

        try await waitForCookies(native: storage, web: control) { _, web in
            web.contains { $0.name == "late" }
        }
        let closedWeb = await closing.cookies()
        XCTAssertTrue(closedWeb.isEmpty)
    }

    func testStopEndsSynchronization() async throws {
        let storage = makeNativeStorage()
        let session = try makeNonPersistentSession()
        let sync = makeSync(session, storage: storage)
        let control = try await makeDefaultStoreSession()
        let controlSync = makeSync(control, storage: storage)
        await sync.start()
        await controlSync.start()

        sync.stop()
        XCTAssertFalse(sync.isRunning)
        try setNative(localCookie("late"), in: storage)

        try await waitForCookies(native: storage, web: control) { _, web in
            web.contains { $0.name == "late" }
        }
        let web = await session.cookies()
        XCTAssertTrue(web.isEmpty)
    }

    func testReleasingTheSyncEndsSynchronization() async throws {
        let storage = makeNativeStorage()
        let session = try makeNonPersistentSession()
        let control = try await makeDefaultStoreSession()
        let controlSync = makeSync(control, storage: storage)
        await controlSync.start()
        weak var released: HybridWebCookieSync?
        do {
            let sync = HybridWebCookieSync(session: session, nativeStorage: storage, domains: [.exact("127.0.0.1")])
            released = sync
            await sync.start()
            XCTAssertTrue(sync.isRunning)
        }
        // Nothing else holds the sync once `start()` returned, so it is released right here.
        XCTAssertNil(released)
        try setNative(localCookie("late"), in: storage)

        try await waitForCookies(native: storage, web: control) { _, web in
            web.contains { $0.name == "late" }
        }
        let web = await session.cookies()
        XCTAssertTrue(web.isEmpty)
    }

    func testStartAfterCloseDoesNothing() async throws {
        let storage = makeNativeStorage()
        try setNative(localCookie("n"), in: storage)
        let session = try makeNonPersistentSession()
        let sync = makeSync(session, storage: storage)
        session.close()

        await sync.start()

        XCTAssertFalse(sync.isRunning)
        let web = await session.cookies()
        XCTAssertTrue(web.isEmpty)
    }
}

/// Re-checks a condition on both cookie stores whenever either of them reports a change.
@MainActor
private final class CookieChangeProbe: NSObject, WKHTTPCookieStoreObserver {
    let satisfied = TestSignal<Void>()
    private let storage: HTTPCookieStorage
    private let session: HybridWebSession
    private let condition: @MainActor ([HybridWebCookie], [HybridWebCookie]) -> Bool
    private var token: (any NSObjectProtocol)?

    init(
        storage: HTTPCookieStorage,
        session: HybridWebSession,
        condition: @escaping @MainActor ([HybridWebCookie], [HybridWebCookie]) -> Bool
    ) {
        self.storage = storage
        self.session = session
        self.condition = condition
        super.init()
        session.webView.configuration.websiteDataStore.httpCookieStore.add(self)
        token = NotificationCenter.default.addObserver(
            forName: .NSHTTPCookieManagerCookiesChanged, object: storage, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        check()
    }

    func invalidate() {
        session.webView.configuration.websiteDataStore.httpCookieStore.remove(self)
        token.map(NotificationCenter.default.removeObserver)
        token = nil
    }

    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        check()
    }

    private func check() {
        Task {
            let web = await session.cookies()
            let native = (storage.cookies ?? []).map(HybridWebCookie.init)
            if condition(native, web) {
                satisfied.send()
            }
        }
    }
}
