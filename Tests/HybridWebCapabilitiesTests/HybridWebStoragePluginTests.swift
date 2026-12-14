import HybridWebBridgeTesting
import HybridWebCapabilities
import HybridWebCore
import XCTest

/// Exercises the storage plugin through `HybridWebBridgeTestHarness`: every call travels the production
/// bridge path, including the handshake and the access rules.
@MainActor
final class HybridWebStoragePluginTests: XCTestCase {
    private let appOrigin = HybridWebOrigin(scheme: "https", host: "app.test")!
    private let otherOrigin = HybridWebOrigin(scheme: "https", host: "other.test")!
    private var harnesses: [HybridWebBridgeTestHarness] = []

    override func tearDown() async throws {
        harnesses.forEach { $0.close() }
        harnesses.removeAll()
        try await super.tearDown()
    }

    private func makeHarness(quotaBytes: Int = 256 * 1024) throws -> HybridWebBridgeTestHarness {
        let harness = try HybridWebBridgeTestHarness(
            accessRules: [
                HybridWebBridgeAccessRule(origin: .exact(appOrigin)),
                HybridWebBridgeAccessRule(origin: .exact(otherOrigin)),
            ],
            plugins: [HybridWebStoragePlugin(store: HybridWebMemoryStore(), quotaBytes: quotaBytes)]
        )
        harnesses.append(harness)
        return harness
    }

    /// The result of a call that must succeed.
    private func value(
        _ harness: HybridWebBridgeTestHarness,
        _ method: String,
        _ params: HybridWebJSONValue = .null,
        origin: HybridWebOrigin? = nil
    ) async throws -> HybridWebJSONValue {
        let response = await harness.call("storage.\(method)", params: params, from: .main(origin ?? appOrigin))
        return try XCTUnwrap(response.result, "storage.\(method) failed with \(String(describing: response.errorCode))")
    }

    /// The error code of a call that must fail.
    private func errorCode(
        _ harness: HybridWebBridgeTestHarness,
        _ method: String,
        _ params: HybridWebJSONValue = .null
    ) async -> HybridWebBridgeErrorCode? {
        await harness.call("storage.\(method)", params: params, from: .main(appOrigin)).errorCode
    }

    func testValuesRoundTripAndAreListedSorted() async throws {
        let harness = try makeHarness()
        _ = try await value(harness, "set", ["key": "b", "value": "2"])
        _ = try await value(harness, "set", ["key": "a", "value": "1"])
        let stored = try await value(harness, "get", ["key": "a"])
        XCTAssertEqual(stored, ["value": "1"])
        let missing = try await value(harness, "get", ["key": "zzz"])
        XCTAssertEqual(missing, ["value": .null])
        let keys = try await value(harness, "keys")
        XCTAssertEqual(keys, ["keys": ["a", "b"]])
        _ = try await value(harness, "remove", ["key": "a"])
        let afterRemove = try await value(harness, "keys")
        XCTAssertEqual(afterRemove, ["keys": ["b"]])
        _ = try await value(harness, "clear")
        let afterClear = try await value(harness, "keys")
        XCTAssertEqual(afterClear, ["keys": []])
    }

    func testOriginsCannotSeeEachOther() async throws {
        let harness = try makeHarness()
        _ = try await value(harness, "set", ["key": "token", "value": "app"], origin: appOrigin)
        let other = try await value(harness, "get", ["key": "token"], origin: otherOrigin)
        XCTAssertEqual(other, ["value": .null])
        _ = try await value(harness, "clear", origin: otherOrigin)
        let mine = try await value(harness, "get", ["key": "token"], origin: appOrigin)
        XCTAssertEqual(mine, ["value": "app"])
    }

    func testQuotaAndKeyLimits() async throws {
        let harness = try makeHarness(quotaBytes: 10)
        _ = try await value(harness, "set", ["key": "k", "value": "123456789"])
        let over = await errorCode(harness, "set", ["key": "k2", "value": "x"])
        XCTAssertEqual(over, HybridWebStoragePlugin.quotaExceeded)
        let replaced = await errorCode(harness, "set", ["key": "k", "value": "short"])
        XCTAssertNil(replaced, "Replacing a value counts only the new size")
        let longKey = await errorCode(harness, "set", ["key": .string(String(repeating: "k", count: 129)), "value": ""])
        XCTAssertEqual(longKey, .invalidParams)
        let emptyKey = await errorCode(harness, "get", ["key": ""])
        XCTAssertEqual(emptyKey, .invalidParams)
    }

    func testAnOriginWithoutARuleCannotUseStorage() async throws {
        let harness = try makeHarness()
        let stranger = HybridWebOrigin(scheme: "https", host: "stranger.test")!
        let response = await harness.call("storage.keys", from: .main(stranger))
        XCTAssertEqual(response.errorCode, .notAuthorized)
    }

    func testUserDefaultsStorePersistsPerOrigin() throws {
        let suite = "HybridWebStoragePluginTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HybridWebUserDefaultsStore(defaults: defaults)
        store.setEntries(["a": "1"], forOrigin: appOrigin.description)
        XCTAssertEqual(HybridWebUserDefaultsStore(defaults: defaults).entries(forOrigin: appOrigin.description), ["a": "1"])
        XCTAssertEqual(store.entries(forOrigin: otherOrigin.description), [:])
        store.removeAll()
        XCTAssertEqual(store.entries(forOrigin: appOrigin.description), [:])
    }
}
