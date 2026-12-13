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
        direction: HybridWebCookieSyncDirection = .bidirectional
    ) -> HybridWebCookieSyncPlanner {
        HybridWebCookieSyncPlanner(
            domains: [.domainAndSubdomains("example.com")],
            direction: direction,
            includesHTTPOnly: false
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
