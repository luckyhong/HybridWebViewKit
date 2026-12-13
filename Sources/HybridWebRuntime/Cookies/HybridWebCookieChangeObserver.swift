import Foundation
import WebKit

/// Reports changes of a web view's cookie store and of one `HTTPCookieStorage`.
///
/// Kept apart from ``HybridWebCookieSync`` so that the sync's `deinit`, which is not isolated to the main
/// actor, can hand this object to the main actor to unregister it there.
@MainActor
final class HybridWebCookieChangeObserver: NSObject, WKHTTPCookieStoreObserver {
    /// Called on the main actor after either store changed, while installed.
    var onChange: (@MainActor () -> Void)?

    private let cookieStore: WKHTTPCookieStore
    private let nativeStorage: HTTPCookieStorage
    private var isInstalled = false

    init(cookieStore: WKHTTPCookieStore, nativeStorage: HTTPCookieStorage) {
        self.cookieStore = cookieStore
        self.nativeStorage = nativeStorage
    }

    func install() {
        guard !isInstalled else { return }
        isInstalled = true
        cookieStore.add(self)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(nativeCookiesDidChange(_:)),
            name: .NSHTTPCookieManagerCookiesChanged,
            object: nativeStorage
        )
    }

    /// Unregisters from both sources. Idempotent.
    func invalidate() {
        guard isInstalled else { return }
        isInstalled = false
        cookieStore.remove(self)
        NotificationCenter.default.removeObserver(self, name: .NSHTTPCookieManagerCookiesChanged, object: nativeStorage)
    }

    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        guard isInstalled else { return }
        onChange?()
    }

    /// Posted on whichever thread changed the storage.
    @objc
    private nonisolated func nativeCookiesDidChange(_ notification: Notification) {
        Task { @MainActor [weak self] in
            guard let self, isInstalled else { return }
            onChange?()
        }
    }
}
