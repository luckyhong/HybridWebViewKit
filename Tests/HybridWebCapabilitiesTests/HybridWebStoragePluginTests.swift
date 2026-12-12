import HybridWebCapabilities
import HybridWebCore
import XCTest

@MainActor
final class HybridWebStoragePluginTests: CapabilitiesTestCase {
    func testValuesRoundTripAndAreListedSorted() async throws {
        let plugin = HybridWebStoragePlugin(store: HybridWebMemoryStore())
        _ = try await value(plugin, "set", ["key": "b", "value": "2"])
        _ = try await value(plugin, "set", ["key": "a", "value": "1"])
        let stored = try await value(plugin, "get", ["key": "a"])
        XCTAssertEqual(stored, ["value": "1"])
        let missing = try await value(plugin, "get", ["key": "zzz"])
        XCTAssertEqual(missing, ["value": .null])
        let keys = try await value(plugin, "keys")
        XCTAssertEqual(keys, ["keys": ["a", "b"]])
        _ = try await value(plugin, "remove", ["key": "a"])
        let afterRemove = try await value(plugin, "keys")
        XCTAssertEqual(afterRemove, ["keys": ["b"]])
        _ = try await value(plugin, "clear")
        let afterClear = try await value(plugin, "keys")
        XCTAssertEqual(afterClear, ["keys": []])
    }

    func testOriginsCannotSeeEachOther() async throws {
        let plugin = HybridWebStoragePlugin(store: HybridWebMemoryStore())
        _ = try await value(plugin, "set", ["key": "token", "value": "app"], origin: appOrigin)
        let other = try await value(plugin, "get", ["key": "token"], origin: otherOrigin)
        XCTAssertEqual(other, ["value": .null])
        _ = try await value(plugin, "clear", origin: otherOrigin)
        let mine = try await value(plugin, "get", ["key": "token"], origin: appOrigin)
        XCTAssertEqual(mine, ["value": "app"])
    }

    func testQuotaAndKeyLimits() async throws {
        let plugin = HybridWebStoragePlugin(store: HybridWebMemoryStore(), quotaBytes: 10)
        _ = try await value(plugin, "set", ["key": "k", "value": "123456789"])
        let over = await errorCode(plugin, "set", ["key": "k2", "value": "x"])
        XCTAssertEqual(over, HybridWebStoragePlugin.quotaExceeded)
        let replaced = await errorCode(plugin, "set", ["key": "k", "value": "short"])
        XCTAssertNil(replaced, "Replacing a value counts only the new size")
        let longKey = await errorCode(plugin, "set", ["key": .string(String(repeating: "k", count: 129)), "value": ""])
        XCTAssertEqual(longKey, .invalidParams)
        let emptyKey = await errorCode(plugin, "get", ["key": ""])
        XCTAssertEqual(emptyKey, .invalidParams)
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
