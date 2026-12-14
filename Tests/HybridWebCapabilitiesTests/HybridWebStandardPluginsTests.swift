import HybridWebCapabilities
import HybridWebCore
import HybridWebRuntime
import HybridWebUI
import XCTest

@MainActor
final class HybridWebStandardPluginsTests: CapabilitiesTestCase {
    func testAllPluginsRegisterTogetherUnderDistinctNamespaces() throws {
        let plugins = HybridWebStandardPlugins(store: HybridWebMemoryStore())
        let namespaces = plugins.all.map(\.namespace)
        XCTAssertEqual(Set(namespaces).count, namespaces.count)
        XCTAssertEqual(
            Set(namespaces),
            ["app", "navigation", "ui", "share", "clipboard", "haptics", "network", "storage", "router", "media", "file"]
        )
        XCTAssertNoThrow(try makeSession(plugins: plugins.all), "The registry accepts every name and event")
    }

    func testSystemUIIsWiredAndKeptAlive() throws {
        let plugins = HybridWebStandardPlugins(store: HybridWebMemoryStore())
        let session = try makeSession(plugins: plugins.all)
        let controller = HybridWebViewController(session: session)
        controller.closesSessionOnRemoval = false
        plugins.useSystemUI(in: controller)
        XCTAssertTrue(plugins.interface.presenter is HybridWebSystemInterfacePresenter)
        XCTAssertTrue(plugins.share.sharer is HybridWebSystemSharer)
        XCTAssertTrue(plugins.media.picker is HybridWebSystemImagePicker)
        XCTAssertTrue(plugins.navigation.host === controller, "The controller hosts page buttons")
    }

    func testUseSystemUISkipsNavigationHostWhenControllerDoesNotManageItem() throws {
        let plugins = HybridWebStandardPlugins(store: HybridWebMemoryStore())
        let session = try makeSession(plugins: plugins.all)
        let controller = HybridWebViewController(session: session)
        controller.closesSessionOnRemoval = false
        controller.managesNavigationItem = false
        plugins.useSystemUI(in: controller)
        XCTAssertNil(plugins.navigation.host)
        XCTAssertTrue(plugins.interface.presenter is HybridWebSystemInterfacePresenter, "The other services are still wired")
        controller.managesNavigationItem = true
        plugins.useSystemUI(in: controller)
        XCTAssertTrue(plugins.navigation.host === controller)
    }

    func testControllerHostsPageButtonsAndBackInterception() throws {
        let session = try makeSession()
        let controller = HybridWebViewController(session: session)
        controller.closesSessionOnRemoval = false
        var tapped: [String] = []
        controller.setPageButtons([HybridWebNavigationButton(id: "share", systemImage: "square.and.arrow.up")]) { tapped.append($0) }
        XCTAssertEqual(controller.navigationItem.rightBarButtonItems?.count, 1)
        controller.setPageButtons([]) { _ in }
        XCTAssertEqual(controller.navigationItem.rightBarButtonItems?.count, 0)
        var intercepted = 0
        controller.setBackInterception { intercepted += 1 }
        XCTAssertEqual(controller.navigationItemCoordinator.currentBackAction, .notifyPage)
        controller.navigationItemCoordinator.performBack()
        XCTAssertEqual(intercepted, 1)
        controller.setBackInterception(nil)
        XCTAssertNotEqual(controller.navigationItemCoordinator.currentBackAction, .notifyPage)
        XCTAssertTrue(tapped.isEmpty)
    }
}
