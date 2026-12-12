@testable import HybridWebCapabilities
import HybridWebCore
@testable import HybridWebRuntime
import HybridWebTestSupport
import UIKit
import XCTest

/// Base class for plugin tests: calls plugin methods directly, the way the bridge kernel does, and
/// owns the sessions it creates.
@MainActor
class CapabilitiesTestCase: XCTestCase {
    let appOrigin = HybridWebOrigin(scheme: "https", host: "app.test")!
    let otherOrigin = HybridWebOrigin(scheme: "https", host: "other.test")!
    private var sessions: [HybridWebSession] = []

    override func tearDown() async throws {
        sessions.forEach { $0.close() }
        sessions.removeAll()
        try await super.tearDown()
    }

    /// A hybrid session for `https://app.test/` that is never loaded.
    func makeSession(
        plugins: [any HybridWebBridgePlugin] = [],
        title: HybridWebTitlePolicy = .page(placeholder: nil),
        configure: (inout HybridWebSessionConfiguration) -> Void = { _ in }
    ) throws -> HybridWebSession {
        let bridge = HybridWebBridgeConfiguration(accessRules: [HybridWebBridgeAccessRule(origin: .exact(appOrigin))])
        var configuration = HybridWebSessionConfiguration.hybrid(URL(string: "https://app.test/")!, bridge: bridge, title: title)
        configure(&configuration)
        let session = try HybridWebSession(configuration: configuration, plugins: plugins)
        sessions.append(session)
        return session
    }

    /// Calls `method` of `plugin` and maps errors like the kernel: bridge errors stay, cancellation
    /// becomes `cancelled`, anything else `internal_error`.
    func invoke(
        _ plugin: any HybridWebBridgePlugin,
        _ method: String,
        _ params: HybridWebJSONValue = .null,
        origin: HybridWebOrigin? = nil,
        session: HybridWebSession? = nil
    ) async -> Result<HybridWebJSONValue, HybridWebBridgeError> {
        guard let handler = plugin.methods.first(where: { $0.name == method }) else {
            return .failure(HybridWebBridgeError(.methodNotFound))
        }
        let call = HybridWebBridgeCall(
            request: HybridWebBridgeRequest(id: "r1", namespace: plugin.namespace, method: method, params: params),
            origin: origin ?? appOrigin,
            isMainFrame: true,
            session: session
        )
        do {
            return .success(try await handler.handler(call))
        } catch let error as HybridWebBridgeError {
            return .failure(error)
        } catch is CancellationError {
            return .failure(HybridWebBridgeError(.cancelled))
        } catch {
            return .failure(HybridWebBridgeError(.internalError))
        }
    }

    /// The result of a call that must succeed.
    func value(
        _ plugin: any HybridWebBridgePlugin,
        _ method: String,
        _ params: HybridWebJSONValue = .null,
        origin: HybridWebOrigin? = nil,
        session: HybridWebSession? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws -> HybridWebJSONValue {
        let result = await invoke(plugin, method, params, origin: origin, session: session)
        switch result {
        case .success(let value):
            return value
        case .failure(let error):
            XCTFail("\(plugin.namespace).\(method) failed with \(error.code)", file: file, line: line)
            throw error
        }
    }

    /// The error code of a call that must fail.
    func errorCode(
        _ plugin: any HybridWebBridgePlugin,
        _ method: String,
        _ params: HybridWebJSONValue = .null,
        origin: HybridWebOrigin? = nil,
        session: HybridWebSession? = nil
    ) async -> HybridWebBridgeErrorCode? {
        if case .failure(let error) = await invoke(plugin, method, params, origin: origin, session: session) {
            return error.code
        }
        return nil
    }

    /// A small PNG of `width` × `height` pixels.
    func pngData(width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }
}
