import Combine
import HybridWebBridgeTesting
import HybridWebCapabilities
import HybridWebCore
import HybridWebRuntime
import HybridWebTestSupport
import XCTest

@MainActor
final class HybridWebNavigationPluginTests: CapabilitiesTestCase {
    private var host: FakeNavigationBarHost!
    private var plugin: HybridWebNavigationPlugin!

    override func setUp() async throws {
        try await super.setUp()
        host = FakeNavigationBarHost()
        plugin = HybridWebNavigationPlugin(host: host)
    }

    func testSetTitleFollowsTheTitlePolicy() async throws {
        let session = try makeSession(plugins: [plugin], title: .page(placeholder: "Loading"))
        _ = try await value(plugin, "setTitle", ["title": "From page"], session: session)
        XCTAssertEqual(session.state.title, "From page")
        _ = try await value(plugin, "setTitle", ["title": .null], session: session)
        XCTAssertEqual(session.state.title, "Loading")

        let fixed = try makeSession(title: .fixed("Host title"))
        _ = try await value(plugin, "setTitle", ["title": "From page"], session: fixed)
        XCTAssertEqual(fixed.state.title, "Host title", "A fixed title is a host decision")
        let tooLong = await errorCode(plugin, "setTitle", ["title": .string(String(repeating: "t", count: 65))], session: session)
        XCTAssertEqual(tooLong, .invalidParams)
    }

    // MARK: - Through the bridge test harness

    private var harnesses: [HybridWebBridgeTestHarness] = []

    override func tearDown() async throws {
        harnesses.forEach { $0.close() }
        harnesses.removeAll()
        try await super.tearDown()
    }

    private func makeHarness(with plugin: HybridWebNavigationPlugin) throws -> HybridWebBridgeTestHarness {
        let harness = try HybridWebBridgeTestHarness(
            accessRules: [HybridWebBridgeAccessRule(origin: .exact(appOrigin))],
            plugins: [plugin]
        )
        harnesses.append(harness)
        return harness
    }

    func testSetButtonsValidatesAndShowsButtons() async throws {
        let harness = try makeHarness(with: plugin)
        let buttons: HybridWebJSONValue = ["buttons": [["id": "share", "systemImage": "square.and.arrow.up"], ["id": "more", "title": "More"]]]
        let accepted = await harness.call("navigation.setButtons", params: buttons, from: .main(appOrigin))
        XCTAssertNil(accepted.error)
        XCTAssertEqual(host.buttons.map(\.id), ["share", "more"])

        let cases: [HybridWebJSONValue] = [
            ["buttons": [["id": "a", "title": "A"], ["id": "b", "title": "B"], ["id": "c", "title": "C"]]],
            ["buttons": [["id": "a", "title": "A"], ["id": "a", "title": "B"]]],
            ["buttons": [["id": "a"]]],
            ["buttons": [["id": "bad id", "title": "A"]]],
            ["buttons": [["id": "a", "title": "Seventeen chars!!"]]],
        ]
        for params in cases {
            let rejected = await harness.call("navigation.setButtons", params: params, from: .main(appOrigin))
            XCTAssertEqual(rejected.errorCode, .invalidParams, "\(params)")
        }
        XCTAssertEqual(host.buttons.map(\.id), ["share", "more"], "Rejected calls leave the buttons alone")
        let cleared = await harness.call("navigation.setButtons", params: ["buttons": []], from: .main(appOrigin))
        XCTAssertNil(cleared.error)
        XCTAssertTrue(host.buttons.isEmpty)
    }

    func testButtonsAndInterceptionNeedAHost() async throws {
        let harness = try makeHarness(with: HybridWebNavigationPlugin())
        let buttons = await harness.call("navigation.setButtons", params: ["buttons": []], from: .main(appOrigin))
        XCTAssertEqual(buttons.errorCode, .unsupported)
        let interception = await harness.call("navigation.setBackInterception", params: ["enabled": true], from: .main(appOrigin))
        XCTAssertEqual(interception.errorCode, .unsupported)
    }

    func testPageStateIsClearedWhenTheDocumentChanges() async throws {
        let harness = try makeHarness(with: plugin)
        let buttons = await harness.call("navigation.setButtons", params: ["buttons": [["id": "a", "title": "A"]]], from: .main(appOrigin))
        XCTAssertNil(buttons.error)
        let interception = await harness.call("navigation.setBackInterception", params: ["enabled": true], from: .main(appOrigin))
        XCTAssertNil(interception.error)
        XCTAssertNotNil(host.backInterception)
        harness.simulateDocumentChange()
        XCTAssertTrue(host.buttons.isEmpty)
        XCTAssertNil(host.backInterception)

        _ = await harness.call("navigation.setBackInterception", params: ["enabled": true], from: .main(appOrigin))
        _ = await harness.call("navigation.setBackInterception", params: ["enabled": false], from: .main(appOrigin))
        XCTAssertNil(host.backInterception)
    }

    func testTappedButtonsAndBackRequestsReachThePageAsEvents() async throws {
        let harness = try makeHarness(with: plugin)
        _ = await harness.call("navigation.setButtons", params: ["buttons": [["id": "share", "title": "Share"]]], from: .main(appOrigin))
        _ = await harness.call("navigation.setBackInterception", params: ["enabled": true], from: .main(appOrigin))

        host.onTap?("share")
        let tapped = try await harness.waitForEvent("navigation.buttonTapped")
        XCTAssertEqual(tapped.event.data, ["id": "share"])
        XCTAssertTrue(tapped.wasDelivered)
        host.backInterception?()
        let back = try await harness.waitForEvent("navigation.backRequested")
        XCTAssertEqual(back.event.data, .null)
        XCTAssertEqual(harness.emittedEvents.map(\.wasDelivered), [true, true])
    }

    func testCloseAsksTheHostToClose() async throws {
        let session = try makeSession(plugins: [plugin])
        var activities: [HybridWebSessionActivity] = []
        let subscription = session.activityPublisher.sink { activities.append($0) }
        defer { subscription.cancel() }
        _ = try await value(plugin, "close", session: session)
        XCTAssertEqual(activities, [.closeRequested])
    }
}
