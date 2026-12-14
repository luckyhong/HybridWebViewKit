import Foundation
import HybridWebCore

/// Localized strings of the UI module. Hosts can replace any string through ``override``.
@MainActor
public enum HybridWebUIStrings {
    /// Returns a replacement for a key, or `nil` to use the built-in translation.
    /// Keys are listed in the module's `Localizable.strings`.
    public static var override: (@MainActor (String) -> String?)?

    package static func string(_ key: String) -> String {
        if let replacement = override?(key) {
            return replacement
        }
        return Bundle.module.localizedString(forKey: key, value: nil, table: nil)
    }

    package static var ok: String { string("button.ok") }
    package static var cancel: String { string("button.cancel") }
    package static var retry: String { string("button.retry") }
    package static var close: String { string("button.close") }

    /// A short message describing a load failure.
    static func message(for error: HybridWebError) -> String {
        switch error.category {
        case .offline: string("error.offline")
        case .timedOut: string("error.timedOut")
        case .hostUnreachable: string("error.hostUnreachable")
        case .insecureConnection: string("error.insecureConnection")
        case .httpStatus(let status): String(format: string("error.httpStatus"), status)
        case .unsupportedContent: string("error.unsupportedContent")
        case .contentProcessTerminated: string("error.contentProcessTerminated")
        case .blockedByPolicy: string("error.blockedByPolicy")
        case .cancelled, .other: string("error.other")
        }
    }
}
