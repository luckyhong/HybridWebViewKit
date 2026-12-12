import HybridWebCore
import HybridWebRuntime
import HybridWebTestSupport
@testable import HybridWebUI
import XCTest

@MainActor
final class HybridWebViewControllerTests: XCTestCase {
    private var window: UIWindow!
    private var server: LocalHTTPServer!

    override func setUp() async throws {
        try await super.setUp()
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        server = LocalHTTPServer()
        server.route("/a", response: .html(#"<title>Page A</title><a id="b" href="/b">b</a>"#))
        server.route("/b", response: .html("<title>Page B</title>"))
        try await server.start()
    }

    override func tearDown() async throws {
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
