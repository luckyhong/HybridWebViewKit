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

    /// Whether the round writes and deletes nothing.
    package var isEmpty: Bool {
        toWeb.isEmpty && deleteFromWeb.isEmpty && toNative.isEmpty && deleteFromNative.isEmpty
    }
}

/// Decides how to bring the native and web cookie stores in line, without touching either store.
///
/// Each round the caller reads both stores in full, calls ``initialPlan(native:web:now:)`` once and
/// ``plan(native:web:now:)`` afterwards, performs the returned writes and deletions, reads both stores
/// again and passes the result to ``recordObserved(native:web:now:)``.
///
/// Only cookies whose domain is selected, that are not HTTP-only (unless included) and that have not
/// expired take part; an expired cookie counts as deleted. Unless HTTP-only cookies are included, a key
/// a store holds as an HTTP-only cookie is never written to or deleted from that store. Cookies are
/// compared in normalized form, but writes carry the source store's original values. The planner keeps
/// one snapshot per side and copies only what changed on a side relative to its own snapshot, so the echo
/// of its own writes, attributes rewritten by a store, and cookies a store refused never bounce back.
package struct HybridWebCookieSyncPlanner {
    private typealias Store = [HybridWebCookieKey: HybridWebCookie]

    /// A filtered cookie: the value as read from its store and its normalized form.
    private struct Entry {
        var original: HybridWebCookie
        var normalized: HybridWebCookie
    }

    /// One store as the planner sees it.
    private struct Side {
        /// The cookies that take part, by key.
        var entries: [HybridWebCookieKey: Entry] = [:]
        /// Keys of selected, unexpired HTTP-only cookies left out because HTTP-only cookies are not
        /// included. The planner never writes to or deletes these keys on this store.
        var httpOnlyKeys: Set<HybridWebCookieKey> = []
    }

    /// A value a store kept in place of the value written to it.
    private struct ValueRewrite: Hashable {
        var key: HybridWebCookieKey
        var written: String
        var held: String
    }

    /// What the last round wrote to and deleted from one side.
    private struct PendingChanges {
        var writes: [HybridWebCookie] = []
        var deletes: [HybridWebCookieKey] = []
        /// The normalized cookies the side held before the round under the written keys.
        var before: Store = [:]
    }

    /// What the planner learned about how one side stores cookies.
    private struct StoreMemory {
        /// Normalized cookies the side refused to store; never written to it again.
        var rejected: Set<HybridWebCookie> = []
        /// Values the side kept in place of written ones, or changed to while a round ran.
        var valueRewrites: Set<ValueRewrite> = []
    }

    private let domains: [HybridWebCookieDomain]
    private let direction: HybridWebCookieSyncDirection
    private let includesHTTPOnly: Bool

    /// Normalized state each side is expected to hold; `nil` until the initial alignment.
    private var nativeSnapshot: Store?
    private var webSnapshot: Store?
    /// Writes and deletions planned in the last round, checked against the stores in `recordObserved`.
    private var pendingWeb = PendingChanges()
    private var pendingNative = PendingChanges()
    private var webMemory = StoreMemory()
    private var nativeMemory = StoreMemory()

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
        let nativeSide = filtered(native, now: now)
        let webSide = filtered(web, now: now)
        var plan = HybridWebCookieSyncPlan()
        if copiesToWeb {
            plan.toWeb = nativeSide.entries.values
                .filter { $0.normalized != webSide.entries[$0.normalized.key]?.normalized }
                .filter {
                    !webMemory.rejected.contains($0.normalized) && !webSide.httpOnlyKeys.contains($0.normalized.key)
                }
                .map(\.original)
        }
        if copiesToNative {
            plan.toNative = webSide.entries.values
                .filter { entry in
                    guard let existing = nativeSide.entries[entry.normalized.key] else { return true }
                    return direction == .webToNative && existing.normalized != entry.normalized
                }
                .filter {
                    !nativeMemory.rejected.contains($0.normalized)
                        && !nativeSide.httpOnlyKeys.contains($0.normalized.key)
                }
                .map(\.original)
        }
        return finish(plan, native: nativeSide.entries, web: webSide.entries)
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
        let nativeSide = filtered(native, now: now)
        let webSide = filtered(web, now: now)
        let nativeChanges = Self.changedKeys(nativeSide.entries, since: nativeSnapshot)
        let webChanges = Self.changedKeys(webSide.entries, since: webSnapshot)

        var plan = HybridWebCookieSyncPlan()
        if copiesToWeb {
            for key in nativeChanges {
                Self.propagate(key, from: nativeSide.entries, to: webSide, rejected: webMemory.rejected,
                               writes: &plan.toWeb, deletes: &plan.deleteFromWeb)
            }
        }
        if copiesToNative {
            // When both sides changed the same cookie and native changes are copied, native wins.
            for key in webChanges where !(copiesToWeb && nativeChanges.contains(key)) {
                Self.propagate(key, from: webSide.entries, to: nativeSide, rejected: nativeMemory.rejected,
                               writes: &plan.toNative, deletes: &plan.deleteFromNative)
            }
        }
        return finish(plan, native: nativeSide.entries, web: webSide.entries)
    }

    /// Checks the last round's writes and deletions against the stores' state after them, and returns the
    /// planned cookies a store refused.
    ///
    /// Only the target side's snapshot entries for the keys written or deleted in the last round take the
    /// observed state, so every other entry keeps the state expected before the round and a change either
    /// store made while the round ran is still seen, and copied, by the next round. For a written key, in
    /// this order:
    /// - absent: refused. It is recorded as absent (and never deleted at its source) and not written to that
    ///   side again. A written cookie the target deleted before the re-read is indistinguishable from a
    ///   refused one and is reported as refused as well.
    /// - held only as an excluded HTTP-only cookie: not refused; recorded as absent.
    /// - held with the written value but other attributes: rewritten by the store; the rewritten cookie
    ///   becomes the snapshot.
    /// - held with another value that this store kept before in place of the same written value, or that
    ///   the other store rewrote into the written value: a value rewrite already seen, taken as stored like
    ///   an attribute rewrite. This bounds the rounds when the stores rewrite values, for example inversely.
    /// - held exactly as before the round: the store refused the overwrite and kept its old cookie. Refused,
    ///   and the old cookie becomes the snapshot, so the source's new value is not rolled back.
    /// - held with another value: changed by the target while the round ran. The snapshot keeps the written
    ///   cookie, so the next round sees the change and copies it (unless the native side changed too), and
    ///   the pair of values is remembered in case it recurs.
    @discardableResult
    package mutating func recordObserved(
        native: [HybridWebCookie],
        web: [HybridWebCookie],
        now: Date
    ) -> [HybridWebCookie] {
        let nativeSide = filtered(native, now: now)
        let webSide = filtered(web, now: now)
        var newlyRejected = Self.settle(
            pendingWeb, observed: webSide, snapshot: &webSnapshot, memory: &webMemory, otherSide: nativeMemory
        )
        newlyRejected += Self.settle(
            pendingNative, observed: nativeSide, snapshot: &nativeSnapshot, memory: &nativeMemory, otherSide: webMemory
        )
        pendingWeb = PendingChanges()
        pendingNative = PendingChanges()
        return newlyRejected.sorted(by: Self.inKeyOrder)
    }

    // MARK: - Helpers

    private func filtered(_ cookies: [HybridWebCookie], now: Date) -> Side {
        var side = Side()
        for cookie in cookies {
            guard cookie.expiresAt.map({ $0 > now }) ?? true,
                  domains.contains(where: { $0.matches(cookieDomain: cookie.domain) })
            else { continue }
            if cookie.isHTTPOnly, !includesHTTPOnly {
                side.httpOnlyKeys.insert(cookie.key)
                continue
            }
            let normalized = cookie.normalized()
            if let existing = side.entries[normalized.key], !Self.prefers(cookie, over: existing.original) {
                continue
            }
            side.entries[normalized.key] = Entry(original: cookie, normalized: normalized)
        }
        return side
    }

    /// Applies ``recordObserved(native:web:now:)`` to one target side: updates its snapshot for the keys
    /// written to or deleted from it, and returns the written cookies it refused for the first time.
    private static func settle(
        _ pending: PendingChanges,
        observed: Side,
        snapshot: inout Store?,
        memory: inout StoreMemory,
        otherSide: StoreMemory
    ) -> [HybridWebCookie] {
        var newlyRejected: [HybridWebCookie] = []
        for cookie in pending.writes {
            let key = cookie.key
            guard let held = observed.entries[key] else {
                if !observed.httpOnlyKeys.contains(key), memory.rejected.insert(cookie.normalized()).inserted {
                    newlyRejected.append(cookie)
                }
                snapshot?[key] = nil
                continue
            }
            let heldValue = held.original.value
            let rewrite = ValueRewrite(key: key, written: cookie.value, held: heldValue)
            if heldValue == cookie.value
                || memory.valueRewrites.contains(rewrite)
                || otherSide.valueRewrites.contains(ValueRewrite(key: key, written: heldValue, held: cookie.value)) {
                // Rewritten by the store, in its attributes or in a way seen before: take it as stored.
                snapshot?[key] = held.normalized
            } else if held.normalized == pending.before[key] {
                // The store refused the overwrite and kept the cookie it held before the round.
                if memory.rejected.insert(cookie.normalized()).inserted {
                    newlyRejected.append(cookie)
                }
                snapshot?[key] = held.normalized
            } else {
                // Changed by the target during the round: keep the written cookie as expected state.
                memory.valueRewrites.insert(rewrite)
            }
        }
        for key in pending.deletes {
            snapshot?[key] = observed.entries[key]?.normalized
        }
        return newlyRejected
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
    private static func changedKeys(
        _ current: [HybridWebCookieKey: Entry],
        since snapshot: Store
    ) -> Set<HybridWebCookieKey> {
        var keys = Set(snapshot.keys.filter { current[$0] == nil })
        for (key, entry) in current where snapshot[key] != entry.normalized {
            keys.insert(key)
        }
        return keys
    }

    /// Adds the write or deletion that makes `target` match `source` for `key`, unless it already does,
    /// the target refused that exact cookie before, or the target holds the key as an excluded HTTP-only
    /// cookie.
    private static func propagate(
        _ key: HybridWebCookieKey,
        from source: [HybridWebCookieKey: Entry],
        to target: Side,
        rejected: Set<HybridWebCookie>,
        writes: inout [HybridWebCookie],
        deletes: inout [HybridWebCookieKey]
    ) {
        guard !target.httpOnlyKeys.contains(key) else { return }
        if let entry = source[key] {
            if entry.normalized != target.entries[key]?.normalized, !rejected.contains(entry.normalized) {
                writes.append(entry.original)
            }
        } else if target.entries[key] != nil {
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
        nativeSnapshot = Self.applying(
            sorted.toNative,
            deleting: sorted.deleteFromNative,
            to: native.mapValues(\.normalized)
        )
        webSnapshot = Self.applying(sorted.toWeb, deleting: sorted.deleteFromWeb, to: web.mapValues(\.normalized))
        let webKeys = Set(sorted.toWeb.map(\.key))
        let nativeKeys = Set(sorted.toNative.map(\.key))
        pendingWeb = PendingChanges(
            writes: sorted.toWeb,
            deletes: sorted.deleteFromWeb,
            before: web.filter { webKeys.contains($0.key) }.mapValues(\.normalized)
        )
        pendingNative = PendingChanges(
            writes: sorted.toNative,
            deletes: sorted.deleteFromNative,
            before: native.filter { nativeKeys.contains($0.key) }.mapValues(\.normalized)
        )
        return sorted
    }

    private static func applying(
        _ writes: [HybridWebCookie],
        deleting keys: [HybridWebCookieKey],
        to store: Store
    ) -> Store {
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
