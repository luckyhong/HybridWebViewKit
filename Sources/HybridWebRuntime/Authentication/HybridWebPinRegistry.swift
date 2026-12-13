import Foundation
import HybridWebCore

/// Which public key pins each identified data store uses, fixed for the life of the process.
///
/// WebKit asks for server trust only when it opens a new TLS connection, and every web view on a data
/// store shares that store's connections and HTTP cache. Those outlive the sessions that created them:
/// if a store were later used with other pins, a pooled connection or a cached response could skip
/// them silently. The first session on an identified store therefore fixes the store's pins, including
/// having none, and every later session on it must use the same pins, even after all earlier sessions
/// closed.
///
/// Non-persistent stores belong to a single session and are not registered.
@MainActor
package enum HybridWebPinRegistry {
    private static var pinsByStore: [UUID: Set<HybridWebPublicKeyPin>] = [:]

    /// Records that a session on `store` uses `pins`. The first registration of a store fixes its pins.
    ///
    /// - Throws: ``HybridWebConfigurationError/conflictingPublicKeyPins`` when the store was registered
    ///   earlier in the process with different pins. Host names are compared case-insensitively and
    ///   without a trailing dot.
    package static func register(store: UUID, pins: Set<HybridWebPublicKeyPin>) throws(HybridWebConfigurationError) {
        let pins = Set(pins.map { pin in
            var pin = pin
            pin.host = HybridWebPublicKeyPin.normalizedHost(pin.host)
            return pin
        })
        guard let registered = pinsByStore[store] else {
            pinsByStore[store] = pins
            return
        }
        guard registered == pins else { throw .conflictingPublicKeyPins }
    }
}
