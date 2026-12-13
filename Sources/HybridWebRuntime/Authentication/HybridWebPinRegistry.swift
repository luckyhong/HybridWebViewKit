import Foundation
import HybridWebCore

/// Which public key pins the live sessions of each identified data store use.
///
/// WebKit asks for server trust only when it opens a new TLS connection, and every web view on a data
/// store shares that store's connections and cache. If two sessions on one store had different pins,
/// the pins of one could be skipped silently because the other already connected. Sessions on an
/// identified store therefore have to agree on their pins, including on having none.
///
/// Non-persistent stores belong to a single session and are not registered.
@MainActor
package enum HybridWebPinRegistry {
    private struct Entry {
        let pins: Set<HybridWebPublicKeyPin>
        var count: Int
    }

    private static var entries: [UUID: Entry] = [:]

    /// Records one more session on `store` using `pins`.
    ///
    /// - Throws: ``HybridWebConfigurationError/conflictingPublicKeyPins`` when live sessions on the store
    ///   use different pins. Host names are compared case-insensitively.
    package static func register(store: UUID, pins: Set<HybridWebPublicKeyPin>) throws(HybridWebConfigurationError) {
        let pins = Set(pins.map { pin in
            var pin = pin
            pin.host = pin.host.lowercased()
            return pin
        })
        guard var entry = entries[store] else {
            entries[store] = Entry(pins: pins, count: 1)
            return
        }
        guard entry.pins == pins else { throw .conflictingPublicKeyPins }
        entry.count += 1
        entries[store] = entry
    }

    /// Records that one session on `store` closed. The store is forgotten with its last session.
    package static func unregister(store: UUID) {
        guard var entry = entries[store] else { return }
        if entry.count > 1 {
            entry.count -= 1
            entries[store] = entry
        } else {
            entries[store] = nil
        }
    }
}
