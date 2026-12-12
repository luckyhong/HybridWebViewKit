import Foundation
import HybridWebCore

/// A privacy permission's state, independent of the framework that reports it.
enum HybridWebPermissionStatus: Sendable, Equatable {
    case authorized
    case notDetermined
    case denied
    case restricted
}

/// Checks a privacy permission before a plugin touches a protected resource.
///
/// In order: the usage description must be in the Info.plist (without it the system would terminate
/// the app), then an undetermined permission is requested once, then anything but `authorized` fails:
///
/// | Situation | Error code |
/// |---|---|
/// | Usage description missing | `missing_usage_description` |
/// | User denied | `permission_denied` |
/// | Restricted (for example by parental controls) | `permission_restricted` |
@MainActor
struct HybridWebPermissionGate {
    /// Info.plist keys that must all have a non-empty value.
    var usageDescriptionKeys: [String]
    var bundle: Bundle
    var status: @MainActor () -> HybridWebPermissionStatus
    var request: @MainActor () async -> HybridWebPermissionStatus

    func authorize() async throws(HybridWebBridgeError) {
        for key in usageDescriptionKeys {
            let value = bundle.object(forInfoDictionaryKey: key) as? String
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw HybridWebBridgeError(.missingUsageDescription, message: "Info.plist lacks \(key)")
            }
        }
        var current = status()
        if current == .notDetermined {
            current = await request()
        }
        switch current {
        case .authorized:
            return
        case .restricted:
            throw HybridWebBridgeError(.permissionRestricted)
        case .denied, .notDetermined:
            throw HybridWebBridgeError(.permissionDenied)
        }
    }
}
