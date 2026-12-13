@testable import HybridWebCore
import XCTest

final class HybridWebCookieSyncPlannerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func cookie(
        _ name: String,
        _ value: String,
        domain: String = "example.com",
        expiresAt: Date? = nil,
        isHTTPOnly: Bool = false,
        sameSite: HybridWebCookieSameSite? = .lax
    ) -> HybridWebCookie {
        HybridWebCookie(
            name: name,
            value: value,
            domain: domain,
            expiresAt: expiresAt,
            isHTTPOnly: isHTTPOnly,
            sameSite: sameSite
        )
    }

    private func makePlanner(
        direction: HybridWebCookieSyncDirection = .bidirectional,
        includesHTTPOnly: Bool = false
    ) -> HybridWebCookieSyncPlanner {
        HybridWebCookieSyncPlanner(
            domains: [.domainAndSubdomains("example.com")],
            direction: direction,
            includesHTTPOnly: includesHTTPOnly
        )
    }

    /// Runs the initial alignment with both sides already holding `cookies`.
    private func aligned(
        _ cookies: [HybridWebCookie],
        direction: HybridWebCookieSyncDirection = .bidirectional
    ) -> HybridWebCookieSyncPlanner {
        var planner = makePlanner(direction: direction)
        let plan = planner.initialPlan(native: cookies, web: cookies, now: now)
        XCTAssertEqual(plan, .empty)
        planner.recordObserved(native: cookies, web: cookies, now: now)
        return planner
    }

    /// Runs rounds until a plan is empty or `limit` rounds wrote something. Each store keeps a written
    /// value as mapped by its table (values not in the table are kept as written).
    private func runRounds(
        _ planner: inout HybridWebCookieSyncPlanner,
        native: inout [HybridWebCookie],
        web: inout [HybridWebCookie],
        webStores: [String: String],
        nativeStores: [String: String],
        limit: Int = 10
    ) -> (rounds: Int, rejected: [HybridWebCookie]) {
        func store(_ cookie: HybridWebCookie, in cookies: inout [HybridWebCookie], mapping: [String: String]) {
            cookies.removeAll { $0.key == cookie.key }
            var stored = cookie
            stored.value = mapping[cookie.value] ?? cookie.value
            cookies.append(stored)
        }
        var rounds = 0
        var rejected: [HybridWebCookie] = []
        while rounds < limit {
            let plan = planner.plan(native: native, web: web, now: now)
            if plan == .empty { break }
            rounds += 1
            plan.toWeb.forEach { store($0, in: &web, mapping: webStores) }
            plan.toNative.forEach { store($0, in: &native, mapping: nativeStores) }
            rejected += planner.recordObserved(native: native, web: web, now: now)
        }
        return (rounds, rejected)
    }

    func testInitialPlanCopiesNativeFirst() {
        var planner = makePlanner()
        let nativeA = cookie("a", "1", domain: ".Example.com", sameSite: nil)
        let plan = planner.initialPlan(
            native: [nativeA],
            web: [cookie("a", "2"), cookie("b", "1")],
            now: now
        )
        // The original native cookie is written, not its normalized copy.
        XCTAssertEqual(plan.toWeb, [nativeA])
        XCTAssertEqual(plan.toNative, [cookie("b", "1")])
        XCTAssertEqual(plan.deleteFromWeb, [])
        XCTAssertEqual(plan.deleteFromNative, [])
    }

    func testFilteredCookiesAreIgnored() {
        var planner = makePlanner()
        let filtered = [
            cookie("other", "1", domain: "example.org"),
            cookie("secret", "1", isHTTPOnly: true),
            cookie("old", "1", expiresAt: now.addingTimeInterval(-1)),
        ]
        XCTAssertEqual(planner.initialPlan(native: filtered, web: [], now: now), .empty)
        XCTAssertEqual(planner.initialPlan(native: [], web: filtered, now: now), .empty)
        planner.recordObserved(native: [], web: [], now: now)
        XCTAssertEqual(planner.plan(native: filtered, web: [], now: now), .empty)
        XCTAssertEqual(planner.plan(native: [], web: filtered, now: now), .empty)
    }

    func testWebChangeFlowsToNative() {
        var planner = aligned([cookie("a", "1"), cookie("b", "1")])
        let plan = planner.plan(
            native: [cookie("a", "1"), cookie("b", "1")],
            web: [cookie("a", "1"), cookie("b", "2")],
            now: now
        )
        XCTAssertEqual(plan.toNative, [cookie("b", "2")])
        XCTAssertEqual(plan.toWeb, [])
        XCTAssertEqual(plan.deleteFromWeb, [])
        XCTAssertEqual(plan.deleteFromNative, [])
    }

    func testDeletionFlows() {
        var planner = aligned([cookie("a", "1"), cookie("b", "1")])
        let plan = planner.plan(
            native: [cookie("b", "1")],
            web: [cookie("a", "1"), cookie("b", "1")],
            now: now
        )
        XCTAssertEqual(plan.deleteFromWeb, [cookie("a", "1").key])
        XCTAssertEqual(plan.toWeb, [])
        XCTAssertEqual(plan.toNative, [])
        XCTAssertEqual(plan.deleteFromNative, [])
    }

    func testEchoIsIgnored() {
        var planner = aligned([cookie("a", "1")])
        let first = planner.plan(native: [cookie("a", "2")], web: [cookie("a", "1")], now: now)
        XCTAssertEqual(first.toWeb, [cookie("a", "2")])
        // The web store's change notification for our own write arrives before the re-read.
        XCTAssertEqual(planner.plan(native: [cookie("a", "2")], web: [cookie("a", "2")], now: now), .empty)
        planner.recordObserved(native: [cookie("a", "2")], web: [cookie("a", "2")], now: now)
        XCTAssertEqual(planner.plan(native: [cookie("a", "2")], web: [cookie("a", "2")], now: now), .empty)
    }

    func testConflictPrefersNative() {
        var planner = aligned([cookie("a", "1")])
        let plan = planner.plan(native: [cookie("a", "2")], web: [cookie("a", "3")], now: now)
        XCTAssertEqual(plan.toWeb, [cookie("a", "2")])
        XCTAssertEqual(plan.toNative, [])
        XCTAssertEqual(plan.deleteFromWeb, [])
        XCTAssertEqual(plan.deleteFromNative, [])
    }

    func testRejectedCookieIsNotDeletedAtSource() {
        var planner = aligned([cookie("a", "1")])
        let first = planner.plan(native: [cookie("a", "1"), cookie("c", "1")], web: [cookie("a", "1")], now: now)
        XCTAssertEqual(first.toWeb, [cookie("c", "1")])

        let rejected = planner.recordObserved(
            native: [cookie("a", "1"), cookie("c", "1")],
            web: [cookie("a", "1")],
            now: now
        )
        XCTAssertEqual(rejected, [cookie("c", "1")])
        XCTAssertEqual(planner.plan(native: [cookie("a", "1"), cookie("c", "1")], web: [cookie("a", "1")], now: now), .empty)

        // A new value is a new attempt; the rejected value is never retried.
        let second = planner.plan(native: [cookie("a", "1"), cookie("c", "2")], web: [cookie("a", "1")], now: now)
        XCTAssertEqual(second, HybridWebCookieSyncPlan(toWeb: [cookie("c", "2")]))
        XCTAssertEqual(
            planner.recordObserved(native: [cookie("a", "1"), cookie("c", "2")], web: [cookie("a", "1")], now: now),
            [cookie("c", "2")]
        )
        XCTAssertEqual(planner.plan(native: [cookie("a", "1"), cookie("c", "1")], web: [cookie("a", "1")], now: now), .empty)
    }

    func testRewrittenCookieDoesNotBounce() {
        var planner = aligned([cookie("a", "1")])
        let written = cookie("c", "1", expiresAt: now.addingTimeInterval(3_600))
        let plan = planner.plan(native: [cookie("a", "1"), written], web: [cookie("a", "1")], now: now)
        XCTAssertEqual(plan.toWeb, [written])

        let rewritten = cookie("c", "1", expiresAt: now.addingTimeInterval(7_200))
        let rejected = planner.recordObserved(
            native: [cookie("a", "1"), written],
            web: [cookie("a", "1"), rewritten],
            now: now
        )
        XCTAssertEqual(rejected, [])
        XCTAssertEqual(planner.plan(native: [cookie("a", "1"), written], web: [cookie("a", "1"), rewritten], now: now), .empty)
    }

    func testChangeDuringRoundIsCopiedNextRound() {
        var planner = aligned([cookie("a", "1")])
        let plan = planner.plan(native: [cookie("a", "2")], web: [cookie("a", "1")], now: now)
        XCTAssertEqual(plan, HybridWebCookieSyncPlan(toWeb: [cookie("a", "2")]))

        // While the round wrote `a`, the native side gained `x` and the web side gained `y`.
        planner.recordObserved(
            native: [cookie("a", "2"), cookie("x", "1")],
            web: [cookie("a", "2"), cookie("y", "1")],
            now: now
        )
        let next = planner.plan(
            native: [cookie("a", "2"), cookie("x", "1")],
            web: [cookie("a", "2"), cookie("y", "1")],
            now: now
        )
        XCTAssertEqual(next, HybridWebCookieSyncPlan(toWeb: [cookie("x", "1")], toNative: [cookie("y", "1")]))
    }

    func testDeletionDuringRoundIsCopiedNextRound() {
        var planner = aligned([cookie("a", "1"), cookie("b", "1")])
        XCTAssertEqual(planner.plan(native: [cookie("a", "1"), cookie("b", "1")], web: [cookie("a", "1"), cookie("b", "1")], now: now), .empty)

        // `b` disappeared from the web side between the round's two reads.
        planner.recordObserved(native: [cookie("a", "1"), cookie("b", "1")], web: [cookie("a", "1")], now: now)
        let next = planner.plan(native: [cookie("a", "1"), cookie("b", "1")], web: [cookie("a", "1")], now: now)
        XCTAssertEqual(next, HybridWebCookieSyncPlan(deleteFromNative: [cookie("b", "1").key]))
    }

    func testDuplicateKeyChoiceIgnoresReadOrder() {
        // Host-only and domain cookies with the same name and path share one key.
        let hostOnly = cookie("sid", "9")
        let dotted = cookie("sid", "1", domain: ".example.com")
        for native in [[hostOnly, dotted], [dotted, hostOnly]] {
            var planner = makePlanner()
            XCTAssertEqual(planner.initialPlan(native: native, web: [], now: now), HybridWebCookieSyncPlan(toWeb: [dotted]))
            planner.recordObserved(native: native, web: [dotted], now: now)
            XCTAssertEqual(planner.plan(native: native.reversed(), web: [dotted], now: now), .empty)
        }
    }

    func testDirectionNativeToWebNeverWritesNative() {
        var planner = makePlanner(direction: .nativeToWeb)
        let initial = planner.initialPlan(native: [cookie("a", "1")], web: [cookie("a", "2"), cookie("b", "1")], now: now)
        XCTAssertEqual(initial, HybridWebCookieSyncPlan(toWeb: [cookie("a", "1")]))
        planner.recordObserved(native: [cookie("a", "1")], web: [cookie("a", "1"), cookie("b", "1")], now: now)

        let plan = planner.plan(native: [], web: [cookie("a", "3"), cookie("d", "1")], now: now)
        XCTAssertEqual(plan, HybridWebCookieSyncPlan(deleteFromWeb: [cookie("a", "1").key]))
    }

    func testDirectionWebToNativeNeverWritesWeb() {
        var planner = makePlanner(direction: .webToNative)
        // Web cookies the native side lacks or holds differently are copied; native-only cookies stay.
        let initial = planner.initialPlan(
            native: [cookie("a", "1"), cookie("n", "1")],
            web: [cookie("a", "2"), cookie("b", "1")],
            now: now
        )
        XCTAssertEqual(initial, HybridWebCookieSyncPlan(toNative: [cookie("a", "2"), cookie("b", "1")]))
        let observed = planner.recordObserved(
            native: [cookie("a", "2"), cookie("b", "1"), cookie("n", "1")],
            web: [cookie("a", "2"), cookie("b", "1")],
            now: now
        )
        XCTAssertEqual(observed, [])

        // Both sides changed `a`: only the web change flows, and nothing is written to or deleted from web.
        let plan = planner.plan(
            native: [cookie("a", "3"), cookie("b", "1")],
            web: [cookie("a", "4"), cookie("w", "1")],
            now: now
        )
        XCTAssertEqual(plan, HybridWebCookieSyncPlan(
            toNative: [cookie("a", "4"), cookie("w", "1")],
            deleteFromNative: [cookie("b", "1").key]
        ))
    }

    func testHTTPOnlyCookiesTakePartWhenIncluded() {
        var planner = makePlanner(includesHTTPOnly: true)
        let sid = cookie("sid", "1", isHTTPOnly: true)
        let token = cookie("tok", "1", isHTTPOnly: true)
        let initial = planner.initialPlan(native: [sid], web: [token], now: now)
        XCTAssertEqual(initial, HybridWebCookieSyncPlan(toWeb: [sid], toNative: [token]))
        XCTAssertEqual(planner.recordObserved(native: [sid, token], web: [sid, token], now: now), [])

        let changedSid = cookie("sid", "2", isHTTPOnly: true)
        let plan = planner.plan(native: [changedSid, token], web: [sid], now: now)
        XCTAssertEqual(plan, HybridWebCookieSyncPlan(toWeb: [changedSid], deleteFromNative: [token.key]))
    }

    func testHTTPOnlyCookieOnTargetIsNeverReplaced() {
        // Without `includesHTTPOnly`, a key the target holds as HTTP-only is not the sync's to write.
        let httpOnly = cookie("sid", "secret", isHTTPOnly: true)
        let cases: [(native: [HybridWebCookie], web: [HybridWebCookie], changed: ([HybridWebCookie], [HybridWebCookie]))] = [
            ([httpOnly], [cookie("sid", "1")], ([httpOnly], [cookie("sid", "2")])),
            ([cookie("sid", "1")], [httpOnly], ([cookie("sid", "2")], [httpOnly])),
        ]
        for (native, web, changed) in cases {
            var planner = makePlanner()
            XCTAssertEqual(planner.initialPlan(native: native, web: web, now: now), .empty)
            XCTAssertEqual(planner.recordObserved(native: native, web: web, now: now), [])
            XCTAssertEqual(planner.plan(native: native, web: web, now: now), .empty)
            XCTAssertEqual(planner.recordObserved(native: native, web: web, now: now), [])
            // A later change of the plain cookie is not written over the HTTP-only one either.
            XCTAssertEqual(planner.plan(native: changed.0, web: changed.1, now: now), .empty)
            XCTAssertEqual(planner.recordObserved(native: changed.0, web: changed.1, now: now), [])
        }
    }

    func testWriteFoundHTTPOnlyOnTargetIsNotRejected() {
        var planner = aligned([cookie("a", "1")])
        let plan = planner.plan(native: [cookie("a", "1"), cookie("c", "1")], web: [cookie("a", "1")], now: now)
        XCTAssertEqual(plan, HybridWebCookieSyncPlan(toWeb: [cookie("c", "1")]))

        // The target now holds `c` as HTTP-only: it stores the key, outside what the sync handles.
        let web = [cookie("a", "1"), cookie("c", "9", isHTTPOnly: true)]
        XCTAssertEqual(planner.recordObserved(native: [cookie("a", "1"), cookie("c", "1")], web: web, now: now), [])
        XCTAssertEqual(planner.plan(native: [cookie("a", "1"), cookie("c", "1")], web: web, now: now), .empty)
    }

    func testValueChangedOnTargetDuringRoundIsCopiedBack() {
        var planner = aligned([cookie("a", "1")])
        XCTAssertEqual(
            planner.plan(native: [cookie("a", "2")], web: [cookie("a", "1")], now: now),
            HybridWebCookieSyncPlan(toWeb: [cookie("a", "2")])
        )
        // Before the re-read the page set `a` to 3: a change on the web side, not a rewrite of the write.
        XCTAssertEqual(planner.recordObserved(native: [cookie("a", "2")], web: [cookie("a", "3")], now: now), [])
        XCTAssertEqual(
            planner.plan(native: [cookie("a", "2")], web: [cookie("a", "3")], now: now),
            HybridWebCookieSyncPlan(toNative: [cookie("a", "3")])
        )
    }

    func testValueChangedOnTargetDuringRoundLosesToNewNativeChange() {
        var planner = aligned([cookie("a", "1")])
        _ = planner.plan(native: [cookie("a", "2")], web: [cookie("a", "1")], now: now)
        planner.recordObserved(native: [cookie("a", "2")], web: [cookie("a", "3")], now: now)
        // Native changed `a` again as well, so native wins.
        XCTAssertEqual(
            planner.plan(native: [cookie("a", "4")], web: [cookie("a", "3")], now: now),
            HybridWebCookieSyncPlan(toWeb: [cookie("a", "4")])
        )
    }

    func testRewrittenAttributesAreAbsorbed() {
        var planner = aligned([cookie("a", "1")])
        let written = cookie("a", "2")
        XCTAssertEqual(planner.plan(native: [written], web: [cookie("a", "1")], now: now), HybridWebCookieSyncPlan(toWeb: [written]))

        // The store kept the value but changed other attributes: taken as stored, nothing flows back.
        let rewritten = cookie("a", "2", sameSite: .strict)
        XCTAssertEqual(planner.recordObserved(native: [written], web: [rewritten], now: now), [])
        XCTAssertEqual(planner.plan(native: [written], web: [rewritten], now: now), .empty)
    }

    func testOverwriteRefusedByTargetIsRejectedNotRolledBack() {
        var planner = aligned([cookie("a", "1")])
        XCTAssertEqual(
            planner.plan(native: [cookie("a", "2")], web: [cookie("a", "1")], now: now),
            HybridWebCookieSyncPlan(toWeb: [cookie("a", "2")])
        )
        // The web store refused the overwrite and still holds its old cookie.
        let rejected = planner.recordObserved(native: [cookie("a", "2")], web: [cookie("a", "1")], now: now)
        XCTAssertEqual(rejected.map(\.name), ["a"])
        XCTAssertEqual(rejected.map(\.domain), ["example.com"])
        XCTAssertEqual(rejected, [cookie("a", "2")])
        // The app's new value is not rolled back.
        XCTAssertEqual(planner.plan(native: [cookie("a", "2")], web: [cookie("a", "1")], now: now), .empty)
        // A later native change is planned normally.
        XCTAssertEqual(
            planner.plan(native: [cookie("a", "3")], web: [cookie("a", "1")], now: now),
            HybridWebCookieSyncPlan(toWeb: [cookie("a", "3")])
        )
    }

    func testInverseValueRewritesSettle() {
        var planner = aligned([cookie("a", "0")])
        var native = [cookie("a", "x")]
        var web = [cookie("a", "0")]
        // The web store keeps `x` as `y`, the native store keeps `y` as `x`.
        let result = runRounds(
            &planner, native: &native, web: &web,
            webStores: ["x": "y"], nativeStores: ["y": "x"]
        )
        XCTAssertLessThanOrEqual(result.rounds, 3)
        XCTAssertEqual(result.rejected, [])
        XCTAssertEqual(planner.plan(native: native, web: web, now: now), .empty)
    }

    func testRecurringValueRewriteCycleSettles() {
        var planner = aligned([cookie("a", "0")])
        var native = [cookie("a", "x")]
        var web = [cookie("a", "0")]
        // x -> y (web) -> z (native) -> w (web) -> x (native): the web side's first rewrite recurs.
        let result = runRounds(
            &planner, native: &native, web: &web,
            webStores: ["x": "y", "z": "w"], nativeStores: ["y": "z", "w": "x"]
        )
        XCTAssertLessThanOrEqual(result.rounds, 5)
        XCTAssertEqual(result.rejected, [])
        XCTAssertEqual(planner.plan(native: native, web: web, now: now), .empty)
    }

    func testEmptyRoundNeedsNoRecordObserved() {
        var planner = aligned([cookie("a", "1")])
        XCTAssertEqual(planner.plan(native: [cookie("a", "1")], web: [cookie("a", "1")], now: now), .empty)
        // The sync skips the re-read after an empty plan; the next round still sees every change.
        XCTAssertEqual(
            planner.plan(native: [cookie("a", "1")], web: [cookie("a", "1"), cookie("b", "1")], now: now),
            HybridWebCookieSyncPlan(toNative: [cookie("b", "1")])
        )
    }

    func testExpiredCookieCountsAsDeleted() {
        var planner = aligned([cookie("a", "1", expiresAt: now.addingTimeInterval(3_600))])
        let plan = planner.plan(
            native: [cookie("a", "1", expiresAt: now.addingTimeInterval(-60))],
            web: [cookie("a", "1", expiresAt: now.addingTimeInterval(3_600))],
            now: now
        )
        XCTAssertEqual(plan, HybridWebCookieSyncPlan(deleteFromWeb: [cookie("a", "1").key]))
    }
}

private extension HybridWebCookieSyncPlan {
    static var empty: Self { Self() }
}
