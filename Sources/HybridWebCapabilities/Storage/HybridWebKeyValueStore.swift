import Foundation

/// Persists the `storage` namespace. Every page origin has its own dictionary of strings.
///
/// Implementations decide where data lives and how long; hosts usually clear it on sign-out with
/// ``removeAll()``.
@MainActor
public protocol HybridWebKeyValueStore: AnyObject {
    /// All entries of `origin`, for example `https://app.example.com`.
    func entries(forOrigin origin: String) -> [String: String]
    /// Replaces all entries of `origin`; an empty dictionary removes the origin.
    func setEntries(_ entries: [String: String], forOrigin origin: String)
    /// Removes every origin's entries.
    func removeAll()
}

/// Keeps entries in `UserDefaults` under one key per origin.
@MainActor
public final class HybridWebUserDefaultsStore: HybridWebKeyValueStore {
    private let defaults: UserDefaults
    private let keyPrefix: String

    /// - Parameters:
    ///   - defaults: Use a dedicated suite to keep page data apart from app settings.
    ///   - keyPrefix: Prefix of the per-origin keys.
    public init(defaults: UserDefaults = .standard, keyPrefix: String = "HybridWebStorage.") {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
    }

    public func entries(forOrigin origin: String) -> [String: String] {
        defaults.dictionary(forKey: keyPrefix + origin) as? [String: String] ?? [:]
    }

    public func setEntries(_ entries: [String: String], forOrigin origin: String) {
        if entries.isEmpty {
            defaults.removeObject(forKey: keyPrefix + origin)
        } else {
            defaults.set(entries, forKey: keyPrefix + origin)
        }
    }

    public func removeAll() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(keyPrefix) {
            defaults.removeObject(forKey: key)
        }
    }
}

/// Keeps entries in memory, for tests and previews.
@MainActor
public final class HybridWebMemoryStore: HybridWebKeyValueStore {
    private var storage: [String: [String: String]] = [:]

    public init() {}

    public func entries(forOrigin origin: String) -> [String: String] {
        storage[origin] ?? [:]
    }

    public func setEntries(_ entries: [String: String], forOrigin origin: String) {
        storage[origin] = entries.isEmpty ? nil : entries
    }

    public func removeAll() {
        storage.removeAll()
    }
}
