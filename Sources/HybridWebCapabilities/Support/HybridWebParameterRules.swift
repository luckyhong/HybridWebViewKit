import Foundation
import HybridWebCore

/// Parameter checks shared by the built-in plugins. Every failure is ``HybridWebBridgeErrorCode/invalidParams``
/// with a message that names the parameter but never echoes its value.
package enum HybridWebParameterRules {
    /// Text that must not be empty and must fit `maxLength` characters.
    package static func text(
        _ value: String,
        _ name: String,
        maxLength: Int,
        allowsEmpty: Bool = false
    ) throws(HybridWebBridgeError) -> String {
        if !allowsEmpty && value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw HybridWebBridgeError(.invalidParams, message: "Parameter '\(name)' is empty")
        }
        guard value.count <= maxLength else {
            throw HybridWebBridgeError(.invalidParams, message: "Parameter '\(name)' exceeds \(maxLength) characters")
        }
        return value
    }

    /// Optional text; `nil` stays `nil`.
    package static func optionalText(
        _ value: String?,
        _ name: String,
        maxLength: Int
    ) throws(HybridWebBridgeError) -> String? {
        guard let value else { return nil }
        return try text(value, name, maxLength: maxLength)
    }

    /// An absolute `http` or `https` URL.
    package static func webURL(_ value: String, _ name: String) throws(HybridWebBridgeError) -> URL {
        guard
            value.count <= 4096,
            let url = URL(string: value),
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            url.host?.isEmpty == false
        else {
            throw HybridWebBridgeError(.invalidParams, message: "Parameter '\(name)' must be an absolute http(s) URL")
        }
        return url
    }

    /// An integer within `range`, or `fallback` when missing.
    package static func integer(
        _ value: Int?,
        _ name: String,
        in range: ClosedRange<Int>,
        default fallback: Int
    ) throws(HybridWebBridgeError) -> Int {
        guard let value else { return fallback }
        guard range.contains(value) else {
            let bounds = "\(range.lowerBound)...\(range.upperBound)"
            throw HybridWebBridgeError(.invalidParams, message: "Parameter '\(name)' must be within \(bounds)")
        }
        return value
    }

    /// A number within `range`, or `fallback` when missing.
    package static func number(
        _ value: Double?,
        _ name: String,
        in range: ClosedRange<Double>,
        default fallback: Double
    ) throws(HybridWebBridgeError) -> Double {
        guard let value else { return fallback }
        guard range.contains(value) else {
            let bounds = "\(range.lowerBound)...\(range.upperBound)"
            throw HybridWebBridgeError(.invalidParams, message: "Parameter '\(name)' must be within \(bounds)")
        }
        return value
    }
}
