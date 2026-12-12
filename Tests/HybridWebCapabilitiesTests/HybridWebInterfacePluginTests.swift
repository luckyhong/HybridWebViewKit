import HybridWebCapabilities
import HybridWebCore
import HybridWebTestSupport
import XCTest

@MainActor
final class HybridWebInterfacePluginTests: CapabilitiesTestCase {
    private var presenter: FakeInterfacePresenter!
    private var plugin: HybridWebInterfacePlugin!

    override func setUp() async throws {
        try await super.setUp()
        presenter = FakeInterfacePresenter()
        plugin = HybridWebInterfacePlugin(presenter: presenter)
    }

    func testEveryMethodIsUnsupportedWithoutAPresenter() async {
        let bare = HybridWebInterfacePlugin(presenter: nil)
        for (method, params) in [
            ("toast", ["message": "hi"]), ("showLoading", .null), ("hideLoading", .null),
            ("alert", ["message": "hi"]), ("confirm", ["message": "hi"]), ("actionSheet", ["options": ["a"]]),
        ] as [(String, HybridWebJSONValue)] {
            let code = await errorCode(bare, method, params)
            XCTAssertEqual(code, .unsupported, method)
        }
    }

    func testToastValidatesAndForwards() async throws {
        _ = try await value(plugin, "toast", ["message": "Saved", "duration": 3])
        XCTAssertEqual(presenter.toasts.map(\.0), ["Saved"])
        XCTAssertEqual(presenter.toasts.first?.1, 3)
        let tooLong = await errorCode(plugin, "toast", ["message": "x", "duration": 60])
        XCTAssertEqual(tooLong, .invalidParams)
        let missing = await errorCode(plugin, "toast", ["duration": 2])
        XCTAssertEqual(missing, .invalidParams)
    }

    func testDialogsReturnTheUsersAnswer() async throws {
        presenter.confirmAnswer = false
        let confirmed = try await value(plugin, "confirm", ["message": "Delete?"])
        XCTAssertEqual(confirmed, ["confirmed": false])
        presenter.actionSheetAnswer = 1
        let chosen = try await value(plugin, "actionSheet", ["options": ["A", "B"]])
        XCTAssertEqual(chosen, ["index": 1])
        presenter.actionSheetAnswer = nil
        let cancelled = try await value(plugin, "actionSheet", ["options": ["A"]])
        XCTAssertEqual(cancelled, ["index": .null], "A cancelled sheet reports an explicit null index")
        let alert = try await value(plugin, "alert", ["message": "Done"])
        XCTAssertEqual(alert, .null)
    }

    func testActionSheetNeedsOneToTenShortOptions() async {
        let none = await errorCode(plugin, "actionSheet", ["options": []])
        XCTAssertEqual(none, .invalidParams)
        let many = await errorCode(plugin, "actionSheet", ["options": .array(Array(repeating: "a", count: 11))])
        XCTAssertEqual(many, .invalidParams)
        let blank = await errorCode(plugin, "actionSheet", ["options": ["ok", " "]])
        XCTAssertEqual(blank, .invalidParams)
    }

    func testCancellingTheCallEndsTheDialog() async throws {
        presenter.waitsUntilCancelled = true
        let task = Task { await self.invoke(self.plugin, "confirm", ["message": "Wait"]) }
        try await presenter.dialogShown.value(timeout: 5)
        task.cancel()
        try await presenter.dialogCancelled.value(timeout: 5)
        guard case .failure(let error) = await task.value else { return XCTFail("Expected cancellation") }
        XCTAssertEqual(error.code, .cancelled)
    }

    func testLoadingLeftByThePageIsHiddenOnNavigationAndClose() async throws {
        let session = try makeSession(plugins: [plugin])
        _ = try await value(plugin, "showLoading", ["message": "Loading"])
        XCTAssertEqual(presenter.loadingMessages, ["Loading"])
        plugin.documentDidChange(in: session)
        XCTAssertEqual(presenter.hideLoadingCount, 1)
        plugin.documentDidChange(in: session)
        XCTAssertEqual(presenter.hideLoadingCount, 1, "Nothing to hide the second time")
        _ = try await value(plugin, "showLoading")
        session.close()
        XCTAssertEqual(presenter.hideLoadingCount, 2, "Closing the session detaches the plugin")
    }
}
