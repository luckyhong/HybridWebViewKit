import HybridWebCore
import HybridWebRuntime
import HybridWebTestSupport
@testable import HybridWebUI
import XCTest

@MainActor
final class HybridWebViewControllerTests: XCTestCase {
    private var window: UIWindow!
    private var server: LocalHTTPServer!
    private var webViewHost: VisibleWebViewHost!

    override func setUp() async throws {
        try await super.setUp()
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        webViewHost = VisibleWebViewHost()
        // Without a host app, animated view controller transitions never finish.
        UIView.setAnimationsEnabled(false)
        server = LocalHTTPServer()
        server.route("/a", response: .html(#"<title>Page A</title><a id="b" href="/b">b</a>"#))
        server.route("/b", response: .html("<title>Page B</title>"))
        server.route("/opener", response: .html(#"""
        <title>opener</title>
        <button id="open" onclick="window.open('/child')">open</button>
        """#))
        server.route("/child", response: .html(#"""
        <title>child</title>
        <button id="close" onclick="window.close()">close</button>
        """#))
        try await server.start()
    }

    override func tearDown() async throws {
        webViewHost.removeAll()
        webViewHost = nil
        UIView.setAnimationsEnabled(true)
        window.isHidden = true
        window = nil
        server.stop()
        try await super.tearDown()
    }

    private func makeController(title: HybridWebTitlePolicy = .page(placeholder: "Loading")) throws -> HybridWebViewController {
        var configuration = HybridWebSessionConfiguration.browser(server.url("/a"), title: title)
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        return try HybridWebViewController(configuration: configuration)
    }

    private func pushed(_ controller: UIViewController) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: UIViewController())
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.pushViewController(controller, animated: false)
        navigation.view.layoutIfNeeded()
        return navigation
    }

    func testTitleFollowsPageAndBackGoesThroughHistoryBeforePopping() async throws {
        let controller = try makeController()
        let navigation = pushed(controller)
        let session = controller.session
        try await session.waitForState { $0.phase == .finished && $0.title == "Page A" }
        XCTAssertEqual(controller.navigationItem.title, "Page A")
        XCTAssertEqual(controller.navigationItemCoordinator.currentBackAction, .popViewController)
        XCTAssertEqual(controller.navigationItem.leftBarButtonItems?.count, 1)

        _ = try await session.evaluateJavaScriptForTesting("document.getElementById('b').click(); true")
        try await session.waitForState { $0.phase == .finished && $0.title == "Page B" && $0.canGoBack }
        XCTAssertEqual(controller.navigationItem.title, "Page B")
        XCTAssertEqual(controller.navigationItemCoordinator.currentBackAction, .goBackInPage)
        // Back and close buttons while the page has history.
        XCTAssertEqual(controller.navigationItem.leftBarButtonItems?.count, 2)
        XCTAssertEqual(navigation.interactivePopGestureRecognizer?.isEnabled, false)

        controller.navigationItemCoordinator.performBack()
        try await session.waitForState { $0.phase == .finished && $0.title == "Page A" && !$0.canGoBack }
        XCTAssertEqual(controller.navigationItemCoordinator.currentBackAction, .popViewController)
        XCTAssertEqual(navigation.interactivePopGestureRecognizer?.isEnabled, true)
    }

    func testFixedTitleIsNotReplacedByPage() async throws {
        let controller = try makeController(title: .fixed("Agreement"))
        _ = pushed(controller)
        try await controller.session.waitForState { $0.phase == .finished && $0.pageTitle == "Page A" }
        XCTAssertEqual(controller.navigationItem.title, "Agreement")
    }

    func testItemProviderBuildsBackAndCloseButtons() async throws {
        let session = try HybridWebSession(configuration: {
            var configuration = HybridWebSessionConfiguration.browser(server.url("/a"))
            configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
            return configuration
        }())
        let host = UIViewController()
        let navigation = pushed(host)
        var requested: [HybridWebNavigationItemCoordinator.ItemKind] = []
        var actions: [HybridWebNavigationItemCoordinator.ItemKind: @MainActor () -> Void] = [:]
        let coordinator = HybridWebNavigationItemCoordinator(viewController: host, session: session) { kind, action in
            requested.append(kind)
            actions[kind] = action
            return UIBarButtonItem(title: "\(kind)", style: .plain, target: nil, action: nil)
        }
        session.load()
        try await session.waitForState { $0.phase == .finished && $0.title == "Page A" }
        XCTAssertEqual(host.navigationItem.leftBarButtonItems?.map(\.title), ["back"])

        _ = try await session.evaluateJavaScriptForTesting("document.getElementById('b').click(); true")
        try await session.waitForState { $0.phase == .finished && $0.canGoBack }
        XCTAssertEqual(host.navigationItem.leftBarButtonItems?.map(\.title), ["back", "close"])
        // Each button is built once and reused.
        XCTAssertEqual(requested, [.back, .close])

        actions[.back]?()
        try await session.waitForState { $0.phase == .finished && !$0.canGoBack }
        actions[.close]?()
        XCTAssertEqual(navigation.viewControllers.count, 1)
        withExtendedLifetime(coordinator) {}
        session.close()
    }

    func testBackInterceptionNotifiesPage() async throws {
        let controller = try makeController()
        _ = pushed(controller)
        var intercepted = 0
        controller.navigationItemCoordinator.backInterceptionHandler = { intercepted += 1 }
        XCTAssertEqual(controller.navigationItemCoordinator.currentBackAction, .notifyPage)
        controller.navigationItemCoordinator.performBack()
        XCTAssertEqual(intercepted, 1)
    }

    func testControllerClosesSessionAndIsReleasedAfterPop() async throws {
        weak var weakController: HybridWebViewController?
        weak var weakSession: HybridWebSession?
        do {
            let controller = try makeController()
            weakController = controller
            weakSession = controller.session
            let navigation = pushed(controller)
            try await controller.session.waitForFinish()
            navigation.popViewController(animated: false)
            navigation.view.layoutIfNeeded()
            XCTAssertEqual(controller.session.state.phase, .closed)
        }
        window.rootViewController = nil
        for _ in 0..<20 where weakController != nil || weakSession != nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertNil(weakController)
        XCTAssertNil(weakSession)
    }

    func testFailureViewShowsAndRetries() async throws {
        let closed = LocalHTTPServer()
        try await closed.start()
        let url = closed.url("/x")
        closed.stop()
        var configuration = HybridWebSessionConfiguration.browser(url)
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        let controller = try HybridWebViewController(configuration: configuration)
        _ = pushed(controller)
        try await controller.session.waitForFinish()
        XCTAssertFalse(controller.failureView.isHidden)
        XCTAssertTrue(controller.failureView.isRetryVisible)
        XCTAssertEqual(controller.failureView.displayedTitle, HybridWebUIStrings.string("error.hostUnreachable"))
    }

    // MARK: - Popups

    private func popupOpenerConfiguration() -> HybridWebSessionConfiguration {
        var configuration = HybridWebSessionConfiguration.browser(server.url("/opener"))
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        configuration.navigation.newWindowBehavior = .popup
        configuration.downloads.isEnabled = true
        return configuration
    }

    private func click(_ id: String, in session: HybridWebSession) async throws {
        _ = try await session.evaluateJavaScriptForTesting("document.getElementById('\(id)').click(); true")
    }

    /// Polls `condition` until it holds, failing after `timeout` seconds times the timeout scale.
    private func waitUntil(
        _ description: String,
        timeout: TimeInterval = 10,
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout * TestTimeouts.scale)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out waiting until \(description)")
                throw CancellationError()
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// Loads an opener in a pushed controller, lets its page open a popup and waits for the popup's page.
    ///
    /// Without a host app, UIKit starts modal presentations but never finishes them, so the sheet's view
    /// never reaches the window. The test puts it there, keeping the popup's web view visible as on a
    /// device. Dismissal and swipe-down are therefore checked in the Example app, not here.
    private func openPopupFromController() async throws -> PopupFixture {
        let controller = try HybridWebViewController(configuration: popupOpenerConfiguration())
        let navigation = pushed(controller)
        let opener = controller.session
        try await opener.waitForState { $0.phase == .finished && $0.url?.path == "/opener" }
        try await click("open", in: opener)
        try await waitUntil("the popup is presented") { controller.presentedViewController != nil }
        let container = try XCTUnwrap(controller.presentedViewController as? UINavigationController)
        container.view.frame = window.bounds
        window.addSubview(container.view)
        let popup = try XCTUnwrap(opener.popups.first)
        try await popup.waitForState { $0.phase == .finished && $0.url?.path == "/child" }
        return PopupFixture(navigation: navigation, controller: controller, container: container, popup: popup)
    }

    private struct PopupFixture {
        let navigation: UINavigationController
        let controller: HybridWebViewController
        let container: UINavigationController
        let popup: HybridWebSession
    }

    /// Opens a popup with a test presenter instead of a controller, so tests can build the popup's
    /// controller themselves.
    private func openPopupWithTestPresenter() async throws -> (opener: HybridWebSession, popup: HybridWebSession) {
        let presenter = TestPopupPresenter()
        let opener = try HybridWebSession(configuration: popupOpenerConfiguration())
        webViewHost.show(opener.webView)
        opener.popupPresenter = presenter
        opener.load()
        try await opener.waitForState { $0.phase == .finished && $0.url?.path == "/opener" }
        try await click("open", in: opener)
        let popup = try await presenter.didPresent.value()
        try await popup.waitForState { $0.phase == .finished && $0.url?.path == "/child" }
        withExtendedLifetime(presenter) {}
        return (opener, popup)
    }

    func testControllerBecomesPopupPresenter() throws {
        let controller = try HybridWebViewController(configuration: popupOpenerConfiguration())
        controller.loadViewIfNeeded()
        XCTAssertTrue(controller.session.popupPresenter === controller)
    }

    func testControllerKeepsHostsPopupPresenter() throws {
        let presenter = TestPopupPresenter()
        let controller = try HybridWebViewController(configuration: popupOpenerConfiguration())
        controller.session.popupPresenter = presenter
        controller.loadViewIfNeeded()
        XCTAssertTrue(controller.session.popupPresenter === presenter)
    }

    func testPopupControllerNeverLoads() async throws {
        let (opener, popup) = try await openPopupWithTestPresenter()
        // A popup can only become idle after its page was unloaded; a controller must not reload it then.
        popup.unloadContent()
        XCTAssertEqual(popup.state.phase, .idle)
        let childRequests = server.receivedRequests.filter { $0.path == "/child" }.count
        XCTAssertEqual(childRequests, 1)

        let controller = HybridWebViewController(session: popup)
        _ = pushed(controller)

        XCTAssertEqual(popup.state.phase, .idle, "a popup's controller never loads its content source")
        XCTAssertNil(popup.popupPresenter, "a popup's controller does not present further popups")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(server.receivedRequests.filter { $0.path == "/child" }.count, childRequests)
        opener.close()
    }

    // This test cannot fail on the controller's `!session.isPopup` guard alone: a popup session never emits
    // `closeRequested` (`window.close()` ends it through its presenter instead), and tests cannot send the
    // activity from outside the runtime. It checks the outcome a host sees: the popup closes and its
    // controller stays in its container.
    func testPopupControllerIgnoresCloseRequested() async throws {
        let (opener, popup) = try await openPopupWithTestPresenter()
        let controller = HybridWebViewController(session: popup)
        let navigation = pushed(controller)

        try await click("close", in: popup)
        try await waitUntil("the popup closes") { popup.state.phase == .closed }

        // The popup's presenter removes it; the popup's own controller does not leave its container.
        XCTAssertTrue(navigation.topViewController === controller)
        XCTAssertTrue(opener.popups.isEmpty)
        opener.close()
    }

    func testPresentWrapsInNavigationController() async throws {
        let fixture = try await openPopupFromController()

        XCTAssertEqual(fixture.container.modalPresentationStyle, .pageSheet)
        XCTAssertEqual(fixture.container.viewControllers.count, 1)
        let popupController = try XCTUnwrap(fixture.container.viewControllers.first as? HybridWebViewController)
        XCTAssertTrue(popupController.session === fixture.popup)
        XCTAssertTrue(fixture.popup.opener === fixture.controller.session)
        XCTAssertEqual(popupController.navigationItem.leftBarButtonItems?.count, 1)
        // On iOS 27 the page title can arrive after the load finished; until then the host is shown.
        try await fixture.popup.waitForState { $0.pageTitle == "child" }
        XCTAssertEqual(popupController.navigationItem.title, "child", "a popup shows its page's title")
        XCTAssertNil(fixture.popup.popupPresenter, "a popup opens further windows in itself")
        // The opener's built-in download handler previews from the covered opener; the popup gets its own.
        XCTAssertNotNil(fixture.popup.downloadHandler)
        XCTAssertFalse(fixture.popup.downloadHandler === fixture.controller.session.downloadHandler)
    }

    func testCloseButtonClosesPopup() async throws {
        let fixture = try await openPopupFromController()
        let popupController = try XCTUnwrap(fixture.container.viewControllers.first as? HybridWebViewController)
        let closeItem = try XCTUnwrap(popupController.navigationItem.leftBarButtonItems?.first)

        let target = try XCTUnwrap(closeItem.target as? NSObject)
        target.perform(try XCTUnwrap(closeItem.action), with: closeItem)

        XCTAssertEqual(fixture.popup.state.phase, .closed)
        XCTAssertTrue(fixture.controller.session.popups.isEmpty)
        XCTAssertEqual(fixture.controller.session.state.phase, .finished, "the opener stays open")
        XCTAssertTrue(fixture.navigation.topViewController === fixture.controller)
    }

    func testWindowCloseClosesPopupAndKeepsOpener() async throws {
        let fixture = try await openPopupFromController()

        try await click("close", in: fixture.popup)
        try await waitUntil("the popup closes") { fixture.popup.state.phase == .closed }

        XCTAssertTrue(fixture.controller.session.popups.isEmpty)
        XCTAssertEqual(fixture.controller.session.state.phase, .finished, "the opener stays open")
        // Dismissing the popup must not take the opener's controller off its navigation stack.
        XCTAssertTrue(fixture.navigation.topViewController === fixture.controller)
    }

    func testClosingOpenerClosesPopup() async throws {
        let fixture = try await openPopupFromController()

        fixture.controller.session.close()

        XCTAssertEqual(fixture.popup.state.phase, .closed)
        XCTAssertTrue(fixture.controller.session.popups.isEmpty)
    }

    func testPopupClosingDuringPresentationIsDismissedWhenPresentationFinishes() async throws {
        // Without a host app the sheet's presentation never finishes, the state of a popup that closes
        // itself right after it opens. UIKit would ignore a dismissal now, so it must wait.
        let fixture = try await openPopupFromController()
        XCTAssertTrue(fixture.container.isBeingPresented)
        let record = try XCTUnwrap(fixture.controller.presentedPopups.first)
        XCTAssertFalse(record.isPresented)

        try await click("close", in: fixture.popup)
        try await waitUntil("the popup closes") { fixture.popup.state.phase == .closed }

        XCTAssertTrue(record.dismissesWhenPresented, "the dismissal waits for the presentation")
        XCTAssertTrue(fixture.controller.presentedPopups.first === record, "the record is kept until then")
        XCTAssertFalse(fixture.container.isBeingDismissed)

        // What UIKit's presentation completion does.
        fixture.controller.popupPresentationDidFinish(record)

        XCTAssertTrue(record.isPresented)
        XCTAssertTrue(fixture.controller.presentedPopups.isEmpty)
    }

    func testPopupClosingAfterPresentationIsDismissedAtOnce() async throws {
        let fixture = try await openPopupFromController()
        let record = try XCTUnwrap(fixture.controller.presentedPopups.first)
        fixture.controller.popupPresentationDidFinish(record)

        try await click("close", in: fixture.popup)
        try await waitUntil("the popup closes") { fixture.popup.state.phase == .closed }

        XCTAssertFalse(record.dismissesWhenPresented)
        XCTAssertTrue(fixture.controller.presentedPopups.isEmpty)
    }

    func testPopupIsClosedWhenPresentationIsRefused() async throws {
        let sink = RecordingObservabilitySink()
        var configuration = popupOpenerConfiguration()
        configuration.observability = sink
        let controller = try HybridWebViewController(configuration: configuration)
        controller.loadViewIfNeeded()
        let opener = controller.session
        XCTAssertTrue(opener.popupPresenter === controller)
        // The controller's view is in no window, so UIKit refuses to present from it. Only the web view is
        // shown, so that its page loads as on a device.
        webViewHost.show(opener.webView)
        XCTAssertNil(controller.view.window)
        try await opener.waitForState { $0.phase == .finished && $0.url?.path == "/opener" }

        try await click("open", in: opener)
        try await waitUntil("the popup is closed") { sink.events.contains(.sessionClosed) }

        XCTAssertNil(controller.presentedViewController)
        XCTAssertTrue(controller.presentedPopups.isEmpty, "the record of the refused presentation is dropped")
        XCTAssertTrue(opener.popups.isEmpty, "the popup is closed instead of living on unseen")
        XCTAssertFalse(sink.events.contains(.popup(.opened)), "a popup that was never shown is not reported as opened")
        XCTAssertEqual(opener.state.phase, .finished, "the opener stays open")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(server.receivedRequests.contains { $0.path == "/child" }, "the popup's page never loads")
        opener.close()
    }

    func testDismissIgnoresPopupsItDidNotPresent() async throws {
        let fixture = try await openPopupFromController()
        let (otherOpener, otherPopup) = try await openPopupWithTestPresenter()

        fixture.controller.dismiss(popup: otherPopup)

        XCTAssertTrue(fixture.controller.presentedViewController === fixture.container)
        XCTAssertFalse(fixture.container.isBeingDismissed)
        XCTAssertEqual(fixture.popup.state.phase, .finished)
        otherOpener.close()
    }
}

extension HybridWebSession {
    /// Runs page script through the session's unstable SPI.
    func evaluateJavaScriptForTesting(_ script: String) async throws -> HybridWebJSONValue {
        try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(script) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: .null)
                }
            }
        }
    }
}
