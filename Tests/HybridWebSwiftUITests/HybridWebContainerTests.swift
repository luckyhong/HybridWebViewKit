import HybridWebCore
import HybridWebRuntime
import HybridWebSwiftUI
import HybridWebTestSupport
import HybridWebUI
import SwiftUI
import XCTest

@MainActor
final class HybridWebContainerTests: XCTestCase {
    private var server: LocalHTTPServer!
    private var host: VisibleWebViewHost!
    private var sessions: [HybridWebSession] = []

    override func setUp() async throws {
        try await super.setUp()
        // Without a host app, animated view controller transitions never finish.
        UIView.setAnimationsEnabled(false)
        host = VisibleWebViewHost()
        server = LocalHTTPServer()
        server.route("/page", response: .html(#"<title>Page</title><p>page</p>"#))
        server.route("/other", response: .html(#"<title>Other</title><p>other</p>"#))
        try await server.start()
    }

    override func tearDown() async throws {
        host.removeAll()
        host = nil
        sessions.forEach { $0.close() }
        sessions = []
        server.stop()
        UIView.setAnimationsEnabled(true)
        try await super.tearDown()
    }

    private func makeSession(_ path: String = "/page") throws -> HybridWebSession {
        var configuration = HybridWebSessionConfiguration.browser(server.url(path))
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        let session = try HybridWebSession(configuration: configuration)
        sessions.append(session)
        return session
    }

    private func requestCount(_ path: String) -> Int {
        server.receivedRequests.filter { $0.path == path }.count
    }

    private func show(_ view: some View) -> UIHostingController<AnyView> {
        let hosting = UIHostingController(rootView: AnyView(view))
        host.show(hosting)
        return hosting
    }

    private func waitUntil(
        timeout: TimeInterval = 15,
        _ message: String = "condition not met in time",
        _ condition: @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout * TestTimeouts.scale)
        while !condition() {
            if Date() > deadline { XCTFail(message); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// Gives SwiftUI a few run loop turns to apply pending updates.
    private func settle() async throws {
        try await Task.sleep(nanoseconds: 300_000_000)
    }

    private func closeFromPage(_ session: HybridWebSession) {
        session.webView.evaluateJavaScript("window.close(); true", completionHandler: nil)
    }

    // MARK: Identity

    func testRecomputingBodyDoesNotRecreateControllerOrReload() async throws {
        let session = try makeSession()
        let probe = ContainerProbe(session: session)
        _ = show(ProbeParent(probe: probe))
        try await session.waitForState { $0.phase == .finished && $0.title == "Page" }

        for _ in 0..<5 {
            probe.counter += 1
            try await waitUntil("body was not recomputed") { probe.renderedCounter == probe.counter }
        }
        try await settle()

        XCTAssertEqual(probe.renderedCounter, 5)
        XCTAssertEqual(probe.preparedControllers.count, 1)
        XCTAssertEqual(requestCount("/page"), 1)
        XCTAssertNotEqual(session.state.phase, .closed)
    }

    func testSwappingSessionsCreatesNewControllerAndKeepsOldSessionOpen() async throws {
        let first = try makeSession()
        let second = try makeSession("/other")
        let probe = ContainerProbe(session: first)
        _ = show(ProbeParent(probe: probe))
        try await first.waitForState { $0.phase == .finished }

        probe.session = second
        try await second.waitForState { $0.phase == .finished && $0.title == "Other" }

        XCTAssertEqual(probe.preparedControllers.count, 2)
        XCTAssertTrue(probe.preparedControllers.last?.session === second)
        try await settle()
        XCTAssertNotEqual(first.state.phase, .closed)
        XCTAssertEqual(requestCount("/page"), 1)
    }

    func testRemovingContainerDoesNotCloseSession() async throws {
        let session = try makeSession()
        let probe = ContainerProbe(session: session)
        _ = show(ProbeParent(probe: probe))
        try await session.waitForState { $0.phase == .finished }
        let controller = try XCTUnwrap(probe.preparedControllers.first)

        probe.showsContainer = false
        try await waitUntil("the container was not removed") { controller.viewIfLoaded?.window == nil }
        try await settle()

        XCTAssertNotEqual(session.state.phase, .closed)
    }

    // MARK: Close requests

    func testCloseRequestCallsOnCloseRequest() async throws {
        let session = try makeSession()
        let probe = ContainerProbe(session: session)
        probe.handlesCloseRequests = true
        _ = show(ProbeParent(probe: probe))
        try await session.waitForState { $0.phase == .finished }

        closeFromPage(session)
        try await waitUntil("onCloseRequest was not called") { probe.closeRequests == 1 }
        try await settle()

        XCTAssertEqual(probe.closeRequests, 1)
        XCTAssertNotEqual(session.state.phase, .closed, "The container never closes the session")
    }

    /// Without a host app, UIKit starts modal presentations but never finishes them: the sheet's view never
    /// reaches the window, and UIKit ignores a dismissal while the presentation is still running. The test
    /// puts the sheet's view in the window itself and checks that the environment's `dismiss` cleared
    /// the sheet's binding, which is how SwiftUI dismisses it. The finished dismissal is checked by hand.
    func testCloseRequestDismissesSheetByDefault() async throws {
        let session = try makeSession()
        let probe = ContainerProbe(session: session)
        let hosting = show(SheetParent(probe: probe))
        probe.showsSheet = true
        try await waitUntil("the sheet was not presented") { hosting.presentedViewController != nil }
        let sheet = try XCTUnwrap(hosting.presentedViewController)
        sheet.view.frame = hosting.view.bounds
        hosting.view.window?.addSubview(sheet.view)
        try await session.waitForState { $0.phase == .finished }

        closeFromPage(session)
        try await waitUntil("the sheet was not dismissed") { !probe.showsSheet }

        XCTAssertNotEqual(session.state.phase, .closed, "The container never closes the session")
    }

    // MARK: Sharing and closed sessions

    func testTwoContainersForOneSessionDoNotCrash() async throws {
        let session = try makeSession()
        let probe = ContainerProbe(session: session)
        _ = show(ProbeParent(probe: probe))
        try await session.waitForState { $0.phase == .finished }
        let first = try XCTUnwrap(probe.preparedControllers.first)
        XCTAssertTrue(session.popupPresenter === first)

        probe.showsSecondContainer = true
        try await waitUntil("the second container did not appear") { probe.preparedControllers.count == 2 }
        let second = probe.preparedControllers[1]
        try await waitUntil("the second container did not take the web view") {
            session.webView.isDescendant(of: second.view) && second.view.window != nil
        }

        XCTAssertTrue(session.popupPresenter === second)
        XCTAssertTrue(first.viewIfLoaded?.window != nil, "Both containers stay on screen")
        XCTAssertEqual(requestCount("/page"), 1)
    }

    func testClosedSessionShowsWithoutLoading() async throws {
        let session = try makeSession()
        session.close()
        let probe = ContainerProbe(session: session)
        _ = show(ProbeParent(probe: probe))
        try await waitUntil("the container did not appear") {
            probe.preparedControllers.first?.viewIfLoaded?.window != nil
        }
        try await settle()

        XCTAssertEqual(session.state.phase, .closed)
        XCTAssertEqual(requestCount("/page"), 0)
    }

    // MARK: Navigation gestures

    func testAutomaticNavigationBarEnablesInPageSwipeBack() async throws {
        let session = try makeSession()
        XCTAssertFalse(session.webView.allowsBackForwardNavigationGestures)
        let probe = ContainerProbe(session: session)
        _ = show(ProbeParent(probe: probe))
        try await waitUntil("the container did not appear") { !probe.preparedControllers.isEmpty }
        XCTAssertTrue(session.webView.allowsBackForwardNavigationGestures)
    }

    func testNoNavigationBarLeavesSwipeBackAlone() async throws {
        let session = try makeSession()
        let probe = ContainerProbe(session: session)
        probe.navigationBar = .none
        _ = show(ProbeParent(probe: probe))
        try await waitUntil("the container did not appear") { !probe.preparedControllers.isEmpty }
        XCTAssertFalse(session.webView.allowsBackForwardNavigationGestures)
    }

    // MARK: Appearance

    func testColorSchemeFollowsEnvironment() async throws {
        let session = try makeSession()
        let probe = ContainerProbe(session: session)
        probe.colorScheme = .dark
        _ = show(ProbeParent(probe: probe))
        try await waitUntil("the container did not appear") { !probe.preparedControllers.isEmpty }
        let controller = try XCTUnwrap(probe.preparedControllers.first)
        XCTAssertEqual(controller.overrideUserInterfaceStyle, .dark)

        probe.colorScheme = .light
        try await waitUntil("the controller did not follow the environment") {
            controller.overrideUserInterfaceStyle == .light
        }
        XCTAssertEqual(probe.preparedControllers.count, 1)
    }
}

// MARK: - Test views

/// Drives a parent view from the test and records what the container did.
@MainActor
private final class ContainerProbe: ObservableObject {
    @Published var session: HybridWebSession
    @Published var counter = 0
    @Published var showsContainer = true
    @Published var showsSecondContainer = false
    @Published var showsSheet = false
    @Published var colorScheme: ColorScheme?
    var handlesCloseRequests = false
    var navigationBar: HybridWebContainerNavigationBar = .automatic

    /// The last `counter` value the parent's body rendered.
    var renderedCounter = -1
    var preparedControllers: [HybridWebViewController] = []
    var closeRequests = 0

    init(session: HybridWebSession) {
        self.session = session
    }

    func container() -> HybridWebContainer {
        let container = HybridWebContainer(session: session, navigationBar: navigationBar) { [weak self] controller in
            self?.preparedControllers.append(controller)
        }
        guard handlesCloseRequests else { return container }
        return container.onCloseRequest { [weak self] in self?.closeRequests += 1 }
    }
}

private struct ProbeParent: View {
    @ObservedObject var probe: ContainerProbe

    var body: some View {
        probe.renderedCounter = probe.counter
        return VStack(spacing: 0) {
            Text("Renders: \(probe.counter)")
            if probe.showsContainer {
                schemed(probe.container())
            }
            if probe.showsSecondContainer {
                schemed(probe.container())
            }
        }
    }

    @ViewBuilder
    private func schemed(_ container: HybridWebContainer) -> some View {
        if let colorScheme = probe.colorScheme {
            container.environment(\.colorScheme, colorScheme)
        } else {
            container
        }
    }
}

private struct SheetParent: View {
    @ObservedObject var probe: ContainerProbe

    var body: some View {
        Text("Sheet host")
            .sheet(isPresented: $probe.showsSheet) {
                NavigationView { probe.container() }
            }
    }
}
