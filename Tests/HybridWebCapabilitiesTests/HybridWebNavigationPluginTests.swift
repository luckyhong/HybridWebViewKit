import Combine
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

    func testSetButtonsValidatesAndShowsButtons() async throws {
        _ = try makeSession(plugins: [plugin])
        let buttons: HybridWebJSONValue = ["buttons": [["id": "share", "systemImage": "square.and.arrow.up"], ["id": "more", "title": "More"]]]
        _ = try await value(plugin, "setButtons", buttons)
        XCTAssertEqual(host.buttons.map(\.id), ["share", "more"])

        let cases: [HybridWebJSONValue] = [
            ["buttons": [["id": "a", "title": "A"], ["id": "b", "title": "B"], ["id": "c", "title": "C"]]],
            ["buttons": [["id": "a", "title": "A"], ["id": "a", "title": "B"]]],
            ["buttons": [["id": "a"]]],
            ["buttons": [["id": "bad id", "title": "A"]]],
            ["buttons": [["id": "a", "title": "Seventeen chars!!"]]],
        ]
        for params in cases {
            let code = await errorCode(plugin, "setButtons", params)
            XCTAssertEqual(code, .invalidParams, "\(params)")
        }
        XCTAssertEqual(host.buttons.map(\.id), ["share", "more"], "Rejected calls leave the buttons alone")
        _ = try await value(plugin, "setButtons", ["buttons": []])
        XCTAssertTrue(host.buttons.isEmpty)
    }

    func testButtonsAndInterceptionNeedAHost() async {
        let bare = HybridWebNavigationPlugin()
        let buttons = await errorCode(bare, "setButtons", ["buttons": []])
        XCTAssertEqual(buttons, .unsupported)
        let interception = await errorCode(bare, "setBackInterception", ["enabled": true])
        XCTAssertEqual(interception, .unsupported)
    }

    func testPageStateIsClearedWhenTheDocumentChanges() async throws {
        // A terminated content process counts as a document change; no reload, the page is never loaded.
        let session = try makeSession(plugins: [plugin]) { $0.recovery.reloadsAutomatically = false }
        _ = try await value(plugin, "setButtons", ["buttons": [["id": "a", "title": "A"]]])
        _ = try await value(plugin, "setBackInterception", ["enabled": true])
        XCTAssertNotNil(host.backInterception)
        session.contentProcessDidTerminate()
        XCTAssertTrue(host.buttons.isEmpty)
        XCTAssertNil(host.backInterception)

        _ = try await value(plugin, "setBackInterception", ["enabled": true])
        _ = try await value(plugin, "setBackInterception", ["enabled": false])
        XCTAssertNil(host.backInterception)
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
