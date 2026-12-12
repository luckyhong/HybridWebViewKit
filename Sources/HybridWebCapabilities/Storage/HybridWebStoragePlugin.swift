import Foundation
import HybridWebCore
import HybridWebRuntime

/// `storage`: string key-value storage isolated per page origin, with a quota.
///
/// | Method | Parameters | Result |
/// |---|---|---|
/// | `storage.get` | `{"key"}` | `{"value": String \| null}` |
/// | `storage.set` | `{"key", "value": String}` | `null` |
/// | `storage.remove` | `{"key"}` | `null` |
/// | `storage.keys` | — | `{"keys": [String]}` sorted |
/// | `storage.clear` | — | `null` |
///
/// The origin is the calling frame's security origin, so pages cannot read each other's data.
/// Writes beyond the quota fail with `storage.quota_exceeded`.
@MainActor
public final class HybridWebStoragePlugin: HybridWebBridgePlugin {
    /// Error code for writes beyond ``quotaBytes``.
    public static let quotaExceeded: HybridWebBridgeErrorCode = "storage.quota_exceeded"

    public let namespace = "storage"
    public let store: any HybridWebKeyValueStore
    /// Most UTF-8 bytes of keys and values per origin.
    public let quotaBytes: Int
    /// Longest key in characters.
    public let maxKeyLength = 128

    public init(store: any HybridWebKeyValueStore, quotaBytes: Int = 512 * 1024) {
        self.store = store
        self.quotaBytes = quotaBytes
    }

    private struct KeyParams: Decodable {
        var key: String
    }

    private struct SetParams: Decodable {
        var key: String
        var value: String
    }

    private struct ValueResult: Encodable {
        var value: String?

        private enum CodingKeys: String, CodingKey {
            case value
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(value, forKey: .value)
        }
    }

    private struct KeysResult: Encodable {
        var keys: [String]
    }

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("get") { [weak self] (params: KeyParams, call) in
                guard let self else { throw HybridWebBridgeError(.cancelled) }
                let key = try self.validatedKey(params.key)
                return ValueResult(value: self.store.entries(forOrigin: call.origin.description)[key])
            },
            .typed("set") { [weak self] (params: SetParams, call) in
                guard let self else { throw HybridWebBridgeError(.cancelled) }
                try self.set(params.value, forKey: try self.validatedKey(params.key), origin: call.origin.description)
                return HybridWebJSONValue.null
            },
            .typed("remove") { [weak self] (params: KeyParams, call) in
                guard let self else { throw HybridWebBridgeError(.cancelled) }
                let key = try self.validatedKey(params.key)
                var entries = self.store.entries(forOrigin: call.origin.description)
                entries[key] = nil
                self.store.setEntries(entries, forOrigin: call.origin.description)
                return HybridWebJSONValue.null
            },
            .typed("keys") { [weak self] call in
                guard let self else { throw HybridWebBridgeError(.cancelled) }
                return KeysResult(keys: self.store.entries(forOrigin: call.origin.description).keys.sorted())
            },
            .typed("clear") { [weak self] call in
                self?.store.setEntries([:], forOrigin: call.origin.description)
                return HybridWebJSONValue.null
            },
        ]
    }

    private func validatedKey(_ key: String) throws(HybridWebBridgeError) -> String {
        try HybridWebParameterRules.text(key, "key", maxLength: maxKeyLength)
    }

    private func set(_ value: String, forKey key: String, origin: String) throws(HybridWebBridgeError) {
        var entries = store.entries(forOrigin: origin)
        entries[key] = value
        let used = entries.reduce(0) { $0 + $1.key.utf8.count + $1.value.utf8.count }
        guard used <= quotaBytes else {
            throw HybridWebBridgeError(Self.quotaExceeded, message: "Storage quota of \(quotaBytes) bytes exceeded")
        }
        store.setEntries(entries, forOrigin: origin)
    }
}
