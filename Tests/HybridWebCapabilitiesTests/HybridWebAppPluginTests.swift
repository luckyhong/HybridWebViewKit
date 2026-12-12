@testable import HybridWebCapabilities
import HybridWebCore
import HybridWebRuntime
import UIKit
import XCTest

@MainActor
final class HybridWebAppPluginTests: CapabilitiesTestCase {
    func testGetInfoReportsAppAndEnvironmentWithoutIdentifiers() async throws {
        let plugin = HybridWebAppPlugin(bundle: Bundle(for: Self.self))
        let session = try makeSession(plugins: [plugin])
        let info = try await value(plugin, "getInfo", session: session)
        XCTAssertEqual(info["osName"]?.stringValue, UIDevice.current.systemName)
        XCTAssertEqual(info["osVersion"]?.stringValue, UIDevice.current.systemVersion)
        XCTAssertEqual(info["colorScheme"]?.stringValue, "light", "Remote pages are forced light")
        XCTAssertNotNil(info["languages"])
        XCTAssertNotNil(info["safeArea"]?["top"])
        XCTAssertEqual(info["isVisible"], false, "The web view is in no window")
        guard case .object(let members) = info else { return XCTFail("Expected an object") }
        XCTAssertEqual(
            Set(members.keys),
            ["appName", "appVersion", "appBuild", "osName", "osVersion", "languages", "colorScheme", "safeArea", "isVisible"]
        )
    }

    func testGetInfoNeedsTheSession() async {
        let code = await errorCode(HybridWebAppPlugin(), "getInfo")
        XCTAssertEqual(code, .cancelled)
    }

    func testProbeLivesInTheWebViewWhileAttached() throws {
        let plugin = HybridWebAppPlugin()
        let session = try makeSession(plugins: [plugin])
        let probes = { session.webView.subviews.filter { $0 is HybridWebEnvironmentProbe } }
        XCTAssertEqual(probes().count, 1)
        XCTAssertTrue(probes().first?.isHidden ?? false)
        XCTAssertFalse(probes().first?.isUserInteractionEnabled ?? true)
        session.close()
        XCTAssertTrue(probes().isEmpty)
    }

    func testProbeReportsWindowAndAppearanceChanges() throws {
        let probe = HybridWebEnvironmentProbe(frame: .zero)
        var changes: [HybridWebEnvironmentProbe.Change] = []
        probe.onChange = { changes.append($0) }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        window.addSubview(probe)
        probe.removeFromSuperview()
        XCTAssertEqual(changes.filter { if case .attachedToWindow = $0 { true } else { false } },
                       [.attachedToWindow(true), .attachedToWindow(false)])
        XCTAssertEqual(probe.colorScheme, .light)
    }
}
