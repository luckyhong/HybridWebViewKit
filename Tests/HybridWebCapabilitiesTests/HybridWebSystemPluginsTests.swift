@testable import HybridWebCapabilities
import HybridWebCore
import HybridWebRuntime
import HybridWebTestSupport
import UIKit
import XCTest

/// Share, clipboard, haptics, network, router, file and scanner.
@MainActor
final class HybridWebSystemPluginsTests: CapabilitiesTestCase {
    // MARK: - share

    func testShareValidatesAndUsesTheSharer() async throws {
        let sharer = FakeSharer()
        let plugin = HybridWebSharePlugin(sharer: sharer)
        let result = try await value(plugin, "open", ["title": "T", "url": "https://example.com/a"])
        XCTAssertEqual(result, ["completed": true])
        XCTAssertEqual(sharer.shared, [HybridWebShareContent(title: "T", url: URL(string: "https://example.com/a"))])
        let empty = await errorCode(plugin, "open", ["title": "Only a title"])
        XCTAssertEqual(empty, .invalidParams)
        let script = await errorCode(plugin, "open", ["url": "javascript:alert(1)"])
        XCTAssertEqual(script, .invalidParams)
        let unsupported = await errorCode(HybridWebSharePlugin(sharer: nil), "open", ["text": "hi"])
        XCTAssertEqual(unsupported, .unsupported)
    }

    // MARK: - clipboard

    func testClipboardWritesAndReadsOnlyWhenAllowed() async throws {
        let pasteboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        let writer = HybridWebClipboardPlugin(pasteboard: pasteboard)
        _ = try await value(writer, "writeText", ["text": "copied"])
        XCTAssertEqual(pasteboard.string, "copied")
        let denied = await errorCode(writer, "readText")
        XCTAssertEqual(denied, .rejectedByHost)
        let reader = HybridWebClipboardPlugin(allowsReading: true, pasteboard: pasteboard)
        let read = try await value(reader, "readText")
        XCTAssertEqual(read, ["text": "copied"])
    }

    // MARK: - haptics

    func testHapticsAcceptKnownStylesOnly() async throws {
        let plugin = HybridWebHapticsPlugin()
        _ = try await value(plugin, "impact")
        _ = try await value(plugin, "impact", ["style": "rigid"])
        _ = try await value(plugin, "notification", ["type": "success"])
        _ = try await value(plugin, "selection")
        let style = await errorCode(plugin, "impact", ["style": "explosive"])
        XCTAssertEqual(style, .invalidParams)
        let type = await errorCode(plugin, "notification", ["type": "info"])
        XCTAssertEqual(type, .invalidParams)
    }

    // MARK: - network

    func testNetworkStatusAndChanges() async throws {
        let plugin = HybridWebNetworkPlugin()
        let wifi = HybridWebNetworkStatus(isConnected: true, type: "wifi", isExpensive: false, isConstrained: false)
        plugin.update(wifi)
        let status = try await value(plugin, "getStatus")
        XCTAssertEqual(status, ["isConnected": true, "type": "wifi", "isExpensive": false, "isConstrained": false])
        let offline = HybridWebNetworkStatus(isConnected: false, type: "none", isExpensive: false, isConstrained: false)
        plugin.update(offline)
        XCTAssertEqual(plugin.status, offline)
    }

    func testNetworkMonitorStartsWithTheSession() async throws {
        let plugin = HybridWebNetworkPlugin()
        let session = try makeSession(plugins: [plugin])
        let status = try await value(plugin, "getStatus", session: session)
        XCTAssertNotNil(status["isConnected"]?.boolValue, "The path monitor reported within a second")
    }

    // MARK: - router

    func testRouterOpenNeedsAHandler() async throws {
        let plugin = HybridWebRouterPlugin()
        let session = try makeSession()
        let unsupported = await errorCode(plugin, "open", ["url": "app://orders/1"], session: session)
        XCTAssertEqual(unsupported, .unsupported)
        let handler = FakeRouteHandler()
        session.routeHandler = handler
        let result = try await value(plugin, "open", ["url": "app://orders/1"], session: session)
        XCTAssertEqual(result, ["handled": true])
        XCTAssertEqual(handler.routed, [URL(string: "app://orders/1")!])
        let relative = await errorCode(plugin, "open", ["url": "orders/1"], session: session)
        XCTAssertEqual(relative, .invalidParams)
    }

    func testRouterOpensOnlyAllowedExternalSchemes() async throws {
        let plugin = HybridWebRouterPlugin()
        let opener = FakeURLOpener()
        let session = try makeSession { $0.navigation.allowedExternalSchemes = ["tel"] }
        session.externalURLOpener = opener
        let web = try await value(plugin, "openExternal", ["url": "https://example.com"], session: session)
        XCTAssertEqual(web, ["opened": true])
        _ = try await value(plugin, "openExternal", ["url": "tel:10086"], session: session)
        let other = await errorCode(plugin, "openExternal", ["url": "weixin://pay"], session: session)
        XCTAssertEqual(other, .rejectedByHost)
        XCTAssertEqual(opener.openedURLs.map(\.absoluteString), ["https://example.com", "tel:10086"])
    }

    // MARK: - file

    func testDownloadRequiresAHandlerAndRespectsInsecureHTTP() async throws {
        let plugin = HybridWebFilePlugin()
        let session = try makeSession { $0.downloads = HybridWebDownloadPolicy(isEnabled: true) }
        let noHandler = await errorCode(plugin, "download", ["url": "https://example.com/a.pdf"], session: session)
        XCTAssertEqual(noHandler, .unsupported)
        let insecure = await errorCode(plugin, "download", ["url": "http://example.com/a.pdf"], session: session)
        XCTAssertEqual(insecure, .rejectedByHost)
        let script = await errorCode(plugin, "download", ["url": "javascript:void(0)"], session: session)
        XCTAssertEqual(script, .invalidParams)

        let disabled = try makeSession()
        disabled.downloadHandler = FakeDownloadHandler()
        let off = await errorCode(plugin, "download", ["url": "https://example.com/a.pdf"], session: disabled)
        XCTAssertEqual(off, .unsupported)
    }

    // MARK: - scanner

    func testScannerReportsTextCancellationAndErrors() async throws {
        let scanner = FakeScanner()
        let plugin = HybridWebScannerPlugin(scanner: scanner)
        scanner.text = "https://example.com/qr"
        let scanned = try await value(plugin, "scan")
        XCTAssertEqual(scanned, ["text": "https://example.com/qr"])
        scanner.text = nil
        let cancelled = try await value(plugin, "scan")
        XCTAssertEqual(cancelled, ["text": .null])
        scanner.error = HybridWebBridgeError(.permissionDenied)
        let denied = await errorCode(plugin, "scan")
        XCTAssertEqual(denied, .permissionDenied)
        let unsupported = await errorCode(HybridWebScannerPlugin(scanner: nil), "scan")
        XCTAssertEqual(unsupported, .unsupported)
    }
}
