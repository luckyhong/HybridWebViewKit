import Foundation

/// Which way cookie changes flow between the app's cookie storage and a web view's cookie store.
public enum HybridWebCookieSyncDirection: Sendable {
    /// Changes flow both ways. When the same cookie changes on both sides at once, the app's value wins.
    case bidirectional
    /// Only changes in the app's cookie storage are copied to the web view.
    case nativeToWeb
    /// Only changes in the web view's cookie store are copied to the app.
    case webToNative
}

/// The writes and deletions one synchronization round performs, each list sorted by cookie key.
package struct HybridWebCookieSyncPlan: Equatable, Sendable {
    package var toWeb: [HybridWebCookie]
    package var deleteFromWeb: [HybridWebCookieKey]
    package var toNative: [HybridWebCookie]
    package var deleteFromNative: [HybridWebCookieKey]

    package init(
        toWeb: [HybridWebCookie] = [],
        deleteFromWeb: [HybridWebCookieKey] = [],
        toNative: [HybridWebCookie] = [],
        deleteFromNative: [HybridWebCookieKey] = []
    ) {
        self.toWeb = toWeb
        self.deleteFromWeb = deleteFromWeb
        self.toNative = toNative
        self.deleteFromNative = deleteFromNative
    }
}

/// Decides how to bring the native and web cookie stores in line, without touching either store.
///
/// Each round the caller reads both stores in full, calls ``initialPlan(native:web:now:)`` once and
/// ``plan(native:web:now:)`` afterwards, performs the returned writes and deletions, reads both stores
/// again and passes the result to ``recordObserved(native:web:now:)``.
///
/// Only cookies whose domain is selected, that are not HTTP-only (unless included) and that have not
/// expired take part; an expired cookie counts as deleted. Cookies are compared in normalized form,
/// but writes carry the source store's original values. The planner keeps one snapshot per side and
/// copies only what changed on a side relative to its own snapshot, so the echo of its own writes,
/// values rewritten by a store, and cookies a store refused never bounce back.
package struct HybridWebCookieSyncPlanner {
    private typealias Store = [HybridWebCookieKey: HybridWebCookie]

    /// A filtered cookie: the value as read from its store and its normalized form.
    private struct Entry {
        var original: HybridWebCookie
        var normalized: HybridWebCookie
    }

    private let domains: [HybridWebCookieDomain]
    private let direction: HybridWebCookieSyncDirection
    private let includesHTTPOnly: Bool

    /// Normalized state each side is expected to hold; `nil` until the initial alignment.
    private var nativeSnapshot: Store?
    private var webSnapshot: Store?
    /// Writes and deletions planned in the last round, checked against the stores in `recordObserved`.
    private var pendingToWeb: [HybridWebCookie] = []
    private var pendingToNative: [HybridWebCookie] = []
    private var pendingDeleteFromWeb: [HybridWebCookieKey] = []
    private var pendingDeleteFromNative: [HybridWebCookieKey] = []
    /// Normalized cookies each side refused to store; never written to that side again.
    private var rejectedByWeb: Set<HybridWebCookie> = []
    private var rejectedByNative: Set<HybridWebCookie> = []

    package init(domains: [HybridWebCookieDomain], direction: HybridWebCookieSyncDirection, includesHTTPOnly: Bool) {
        self.domains = domains
        self.direction = direction
        self.includesHTTPOnly = includesHTTPOnly
    }

    private var copiesToWeb: Bool { direction != .webToNative }
    private var copiesToNative: Bool { direction != .nativeToWeb }

    /// Plans the first alignment: native cookies the web side lacks or holds differently are copied to
    /// the web side, then web cookies the native side lacks are copied back. Nothing is deleted.
    /// With `.webToNative`, web cookies the native side lacks or holds differently are copied instead.
    package mutating func initialPlan(
        native: [HybridWebCookie],
        web: [HybridWebCookie],
        now: Date
    ) -> HybridWebCookieSyncPlan {
        let nativeEntries = filtered(native, now: now)
        let webEntries = filtered(web, now: now)
        var plan = HybridWebCookieSyncPlan()
        if copiesToWeb {
            plan.toWeb = nativeEntries.values
                .filter { $0.normalized != webEntries[$0.normalized.key]?.normalized }
                .filter { !rejectedByWeb.contains($0.normalized) }
                .map(\.original)
        }
        if copiesToNative {
            plan.toNative = webEntries.values
                .filter { entry in
                    guard let existing = nativeEntries[entry.normalized.key] else { return true }
                    return direction == .webToNative && existing.normalized != entry.normalized
                }
                .filter { !rejectedByNative.contains($0.normalized) }
                .map(\.original)
        }
        return finish(plan, native: nativeEntries, web: webEntries)
    }

    /// Plans one round after the initial alignment: whatever changed on a side since its snapshot is
    /// copied to, or deleted from, the other side. Called before the initial alignment, it performs it.
    package mutating func plan(
        native: [HybridWebCookie],
        web: [HybridWebCookie],
        now: Date
    ) -> HybridWebCookieSyncPlan {
        guard let nativeSnapshot, let webSnapshot else {
            return initialPlan(native: native, web: web, now: now)
        }
        let nativeEntries = filtered(native, now: now)
        let webEntries = filtered(web, now: now)
        let nativeChanges = Self.changedKeys(nativeEntries, since: nativeSnapshot)
        let webChanges = Self.changedKeys(webEntries, since: webSnapshot)

        var plan = HybridWebCookieSyncPlan()
        if copiesToWeb {
            for key in nativeChanges {
                Self.propagate(key, from: nativeEntries, to: webEntries, rejected: rejectedByWeb,
                               writes: &plan.toWeb, deletes: &plan.deleteFromWeb)
            }
        }
        if copiesToNative {
            // When both sides changed the same cookie and native changes are copied, native wins.
            for key in webChanges where !(copiesToWeb && nativeChanges.contains(key)) {
                Self.propagate(key, from: webEntries, to: nativeEntries, rejected: rejectedByNative,
                               writes: &plan.toNative, deletes: &plan.deleteFromNative)
            }
        }
        return finish(plan, native: nativeEntries, web: webEntries)
    }

    /// Checks the last round's writes and deletions against the stores' state after them, and returns the
    /// planned cookies a store refused, that is, whose key it does not hold.
    ///
    /// Only the target side's snapshot entries for the keys written or deleted in the last round take the
    /// observed state: a refused cookie is recorded as absent (and never deleted at its source), and a
    /// cookie a store holds with a different value was rewritten, not refused, so its rewritten value
    /// becomes the snapshot. Every other entry keeps the state expected before the round, so a change
    /// either store made while the round ran is still seen, and copied, by the next round.
    @discardableResult
    package mutating func recordObserved(
        native: [HybridWebCookie],
        web: [HybridWebCookie],
        now: Date
    ) -> [HybridWebCookie] {
        let nativeEntries = filtered(native, now: now)
        let webEntries = filtered(web, now: now)
        var newlyRejected: [HybridWebCookie] = []
        for cookie in pendingToWeb where webEntries[cookie.key] == nil {
            if rejectedByWeb.insert(cookie.normalized()).inserted {
                newlyRejected.append(cookie)
            }
        }
        for cookie in pendingToNative where nativeEntries[cookie.key] == nil {
            if rejectedByNative.insert(cookie.normalized()).inserted {
                newlyRejected.append(cookie)
            }
        }
        for key in pendingToWeb.map(\.key) + pendingDeleteFromWeb {
            webSnapshot?[key] = webEntries[key]?.normalized
        }
        for key in pendingToNative.map(\.key) + pendingDeleteFromNative {
            nativeSnapshot?[key] = nativeEntries[key]?.normalized
        }
        pendingToWeb = []
        pendingToNative = []
        pendingDeleteFromWeb = []
        pendingDeleteFromNative = []
        return newlyRejected.sorted(by: Self.inKeyOrder)
    }

    // MARK: - Helpers

    private func filtered(_ cookies: [HybridWebCookie], now: Date) -> [HybridWebCookieKey: Entry] {
        var entries: [HybridWebCookieKey: Entry] = [:]
        for cookie in cookies {
            guard includesHTTPOnly || !cookie.isHTTPOnly,
                  cookie.expiresAt.map({ $0 > now }) ?? true,
                  domains.contains(where: { $0.matches(cookieDomain: cookie.domain) })
            else { continue }
            let normalized = cookie.normalized()
            if let existing = entries[normalized.key], !Self.prefers(cookie, over: existing.original) {
                continue
            }
            entries[normalized.key] = Entry(original: cookie, normalized: normalized)
        }
        return entries
    }

    /// Picks one of two cookies a store holds under the same key (for example a host-only `example.com`
    /// cookie and a `.example.com` cookie), independent of the order the store returns them in.
    ///
    /// Prefers, in turn: the domain with a leading dot (the broader cookie an app injects), the larger
    /// value, the later expiry (a session cookie, with no expiry, loses to any dated one), and finally the
    /// larger textual description, so that any two distinct cookies are ordered.
    private static func prefers(_ lhs: HybridWebCookie, over rhs: HybridWebCookie) -> Bool {
        let lhsDotted = lhs.domain.hasPrefix(".")
        if lhsDotted != rhs.domain.hasPrefix(".") { return lhsDotted }
        if lhs.value != rhs.value { return lhs.value > rhs.value }
        if lhs.expiresAt != rhs.expiresAt {
            return (lhs.expiresAt ?? .distantPast) > (rhs.expiresAt ?? .distantPast)
        }
        return String(describing: lhs) > String(describing: rhs)
    }

    /// Keys added, changed or removed in `current` relative to `snapshot`.
    private static func changedKeys(_ current: [HybridWebCookieKey: Entry], since snapshot: Store) -> Set<HybridWebCookieKey> {
        var keys = Set(snapshot.keys.filter { current[$0] == nil })
        for (key, entry) in current where snapshot[key] != entry.normalized {
            keys.insert(key)
        }
        return keys
    }

    /// Adds the write or deletion that makes `target` match `source` for `key`, unless it already does
    /// or the target refused that exact cookie before.
    private static func propagate(
        _ key: HybridWebCookieKey,
        from source: [HybridWebCookieKey: Entry],
        to target: [HybridWebCookieKey: Entry],
        rejected: Set<HybridWebCookie>,
        writes: inout [HybridWebCookie],
        deletes: inout [HybridWebCookieKey]
    ) {
        if let entry = source[key] {
            if entry.normalized != target[key]?.normalized, !rejected.contains(entry.normalized) {
                writes.append(entry.original)
            }
        } else if target[key] != nil {
            deletes.append(key)
        }
    }

    /// Sorts `plan`, remembers its writes, and advances both snapshots to the state expected after it.
    private mutating func finish(
        _ plan: HybridWebCookieSyncPlan,
        native: [HybridWebCookieKey: Entry],
        web: [HybridWebCookieKey: Entry]
    ) -> HybridWebCookieSyncPlan {
        let sorted = HybridWebCookieSyncPlan(
            toWeb: plan.toWeb.sorted(by: Self.inKeyOrder),
            deleteFromWeb: plan.deleteFromWeb.sorted(by: Self.inKeyOrder),
            toNative: plan.toNative.sorted(by: Self.inKeyOrder),
            deleteFromNative: plan.deleteFromNative.sorted(by: Self.inKeyOrder)
        )
        nativeSnapshot = Self.applying(sorted.toNative, deleting: sorted.deleteFromNative, to: native.mapValues(\.normalized))
        webSnapshot = Self.applying(sorted.toWeb, deleting: sorted.deleteFromWeb, to: web.mapValues(\.normalized))
        pendingToWeb = sorted.toWeb
        pendingToNative = sorted.toNative
        pendingDeleteFromWeb = sorted.deleteFromWeb
        pendingDeleteFromNative = sorted.deleteFromNative
        return sorted
    }

    private static func applying(_ writes: [HybridWebCookie], deleting keys: [HybridWebCookieKey], to store: Store) -> Store {
        var store = store
        for cookie in writes {
            store[cookie.key] = cookie.normalized()
        }
        for key in keys {
            store[key] = nil
        }
        return store
    }

    private static func inKeyOrder(_ lhs: HybridWebCookie, _ rhs: HybridWebCookie) -> Bool {
        inKeyOrder(lhs.key, rhs.key)
    }

    private static func inKeyOrder(_ lhs: HybridWebCookieKey, _ rhs: HybridWebCookieKey) -> Bool {
        (lhs.name, lhs.domain, lhs.path) < (rhs.name, rhs.domain, rhs.path)
    }
}
