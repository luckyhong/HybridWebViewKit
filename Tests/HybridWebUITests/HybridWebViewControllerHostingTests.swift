import HybridWebCore
import HybridWebRuntime
import HybridWebTestSupport
@testable import HybridWebUI
import XCTest

@MainActor
final class HybridWebViewControllerHostingTests: XCTestCase {
    private var window: UIWindow!
    private var server: LocalHTTPServer!

    override func setUp() async throws {
        try await super.setUp()
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        // Without a host app, animated view controller transitions never finish.
        UIView.setAnimationsEnabled(false)
        server = LocalHTTPServer()
        server.route("/a", response: .html(#"<title>Page</title><a id="b" href="/b">b</a>"#))
        server.route("/b", response: .html("<title>Page B</title>"))
        try await server.start()
    }

    override func tearDown() async throws {
        UIView.setAnimationsEnabled(true)
        window.isHidden = true
        window = nil
        server.stop()
        try await super.tearDown()
    }

    private func makeSession() throws -> HybridWebSession {
        var configuration = HybridWebSessionConfiguration.browser(server.url("/a"))
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        configuration.downloads.isEnabled = true
        return try HybridWebSession(configuration: configuration)
    }

    private func pushed(_ controller: UIViewController) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: UIViewController())
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.pushViewController(controller, animated: false)
        navigation.view.layoutIfNeeded()
        return navigation
    }

    /// Shows `controller` in the window and runs its appearance, as SwiftUI does for a hosted controller.
    private func appear(_ controller: HybridWebViewController) {
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        controller.viewWillAppear(false)
    }

    func testControllerLeavesNavigationItemAloneWhenNotManaging() async throws {
        let session = try makeSession()
        let controller = HybridWebViewController(session: session)
        controller.managesNavigationItem = false
        let navigation = pushed(controller)
        try await session.waitForState { $0.phase == .finished && $0.title == "Page" }
        _ = try await session.evaluateJavaScriptForTesting("document.getElementById('b').click(); true")
        try await session.waitForState { $0.phase == .finished && $0.title == "Page B" && $0.canGoBack }
        XCTAssertNil(controller.navigationItem.title)
        XCTAssertNil(controller.navigationItem.leftBarButtonItems)
        XCTAssertEqual(navigation.interactivePopGestureRecognizer?.isEnabled, true)
    }

    func testCloseRequestHandlerReplacesPerformClose() async throws {
        let session = try makeSession()
        let controller = HybridWebViewController(session: session)
        var calls = 0
        controller.closeRequestHandler = { calls += 1 }
        let navigation = pushed(controller)
        session.requestClose()
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(navigation.topViewController === controller, "The handler decides, the controller is not popped")
    }

    func testCloseRequestWithoutHandlerPopsWithoutManagingNavigationItem() async throws {
        let session = try makeSession()
        let controller = HybridWebViewController(session: session)
        controller.managesNavigationItem = false
        let navigation = pushed(controller)
        var titles: [String?] = []
        let observation = controller.navigationItem.observe(\.title, options: [.new]) { _, change in
            titles.append(change.newValue.flatMap { $0 })
        }
        try await session.waitForState { $0.phase == .finished && $0.title == "Page" }
        _ = try await session.evaluateJavaScriptForTesting("window.close(); true")
        for _ in 0..<50 where navigation.topViewController === controller {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        observation.invalidate()
        XCTAssertFalse(navigation.topViewController === controller, "The close request pops the controller")
        XCTAssertNil(controller.navigationItem.title)
        XCTAssertTrue(titles.isEmpty, "The title was never written: \(titles)")
    }

    func testSwiftUIHostedControllerTakesOverItsPredecessorsPresenters() throws {
        let session = try makeSession()
        let first = HybridWebViewController(session: session)
        first.isHostedBySwiftUI = true
        first.closesSessionOnRemoval = false
        appear(first)
        XCTAssertTrue(session.popupPresenter === first)
        let firstHandler = try XCTUnwrap(session.downloadHandler as? HybridWebFilePreviewDownloadHandler)
        XCTAssertTrue(firstHandler.owningController === first)

        let second = HybridWebViewController(session: session)
        second.isHostedBySwiftUI = true
        second.closesSessionOnRemoval = false
        appear(second)
        XCTAssertTrue(session.popupPresenter === second)
        let secondHandler = try XCTUnwrap(session.downloadHandler as? HybridWebFilePreviewDownloadHandler)
        XCTAssertFalse(secondHandler === firstHandler)
        XCTAssertTrue(secondHandler.owningController === second)
        XCTAssertTrue(session.webView.isDescendant(of: second.view))
        XCTAssertTrue(session.dialogPresenter === second.dialogPresenter)

        // Showing the first one again takes everything back.
        appear(first)
        XCTAssertTrue(session.popupPresenter === first)
        XCTAssertTrue(session.webView.isDescendant(of: first.view))
        XCTAssertTrue((session.downloadHandler as? HybridWebFilePreviewDownloadHandler)?.owningController === first)
        XCTAssertTrue(session.dialogPresenter === first.dialogPresenter)
        XCTAssertTrue(session.downloadHandler === firstHandler, "the controller reuses its own handler")
    }

    func testSwiftUIHostedControllerKeepsHostPresenters() throws {
        let session = try makeSession()
        let presenter = RecordingPopupPresenter()
        let handler = HybridWebFilePreviewDownloadHandler(presentingViewController: nil)
        session.popupPresenter = presenter
        session.downloadHandler = handler
        var controllers: [HybridWebViewController] = []
        for _ in 0..<2 {
            let controller = HybridWebViewController(session: session)
            controller.isHostedBySwiftUI = true
            controller.closesSessionOnRemoval = false
            appear(controller)
            controllers.append(controller)
        }
        XCTAssertTrue(session.popupPresenter === presenter)
        XCTAssertTrue(session.downloadHandler === handler)

        // A dialog presenter the host sets after the controllers loaded survives a re-appearance.
        let dialogPresenter = HybridWebSystemDialogPresenter(presentingViewController: nil)
        session.dialogPresenter = dialogPresenter
        appear(controllers[0])
        XCTAssertTrue(session.dialogPresenter === dialogPresenter)
    }

    func testUIKitControllerPresenterBehaviorIsUnchanged() throws {
        let session = try makeSession()
        let first = HybridWebViewController(session: session)
        first.closesSessionOnRemoval = false
        appear(first)
        let second = HybridWebViewController(session: session)
        second.closesSessionOnRemoval = false
        appear(second)
        XCTAssertTrue(session.popupPresenter === first)
        XCTAssertTrue((session.downloadHandler as? HybridWebFilePreviewDownloadHandler)?.owningController === first)
    }
}

@MainActor
private final class RecordingPopupPresenter: HybridWebPopupPresenting {
    func present(popup: HybridWebSession, openedBy opener: HybridWebSession) {}
    func dismiss(popup: HybridWebSession) {}
}
