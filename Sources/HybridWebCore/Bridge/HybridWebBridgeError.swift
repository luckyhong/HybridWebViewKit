import Foundation

/// A stable, machine-readable bridge error code.
///
/// Codes are part of the wire protocol: existing codes never change meaning, new ones are only added.
/// Plugins may define their own codes; prefix them with the plugin namespace, for example `"share.no_target"`.
public struct HybridWebBridgeErrorCode: RawRepresentable, Sendable, Hashable, Codable, ExpressibleByStringLiteral,
    CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public var description: String {
        rawValue
    }

    /// The message is not a valid bridge envelope.
    public static let invalidMessage: Self = "invalid_message"
    /// The parameters do not match what the method expects.
    public static let invalidParams: Self = "invalid_params"
    /// No plugin handles the method.
    public static let methodNotFound: Self = "method_not_found"
    /// The calling frame's origin, the frame itself or the method is not allowed by the access rules.
    public static let notAuthorized: Self = "not_authorized"
    /// The host's business rules refused the call.
    public static let rejectedByHost: Self = "rejected_by_host"
    /// The user denied a system permission.
    public static let permissionDenied: Self = "permission_denied"
    /// A system permission is restricted (for example by parental controls).
    public static let permissionRestricted: Self = "permission_restricted"
    /// The app lacks the usage description the system requires for the permission.
    public static let missingUsageDescription: Self = "missing_usage_description"
    /// The capability is not available in this app, OS version or device.
    public static let unsupported: Self = "unsupported"
    /// The call did not complete in time.
    public static let timeout: Self = "timeout"
    /// The call was cancelled: the user dismissed the UI, the page navigated away or the session closed.
    public static let cancelled: Self = "cancelled"
    /// Too many requests in flight or per second.
    public static let rateLimited: Self = "rate_limited"
    /// The message exceeds the size or nesting limits.
    public static let payloadTooLarge: Self = "payload_too_large"
    /// The page called a method before the handshake completed.
    public static let handshakeRequired: Self = "handshake_required"
    /// The page and the app share no protocol version.
    public static let versionMismatch: Self = "version_mismatch"
    /// An unexpected failure inside the app.
    public static let internalError: Self = "internal_error"
}

/// An error returned to the page.
///
/// `message` is meant for developers and must not contain personal data; pages should branch on `code`.
public struct HybridWebBridgeError: Error, Sendable, Hashable, Codable, CustomStringConvertible {
    public var code: HybridWebBridgeErrorCode
    public var message: String
    /// Optional structured data for the page, for example which parameter was invalid.
    public var details: HybridWebJSONValue?

    public init(_ code: HybridWebBridgeErrorCode, message: String = "", details: HybridWebJSONValue? = nil) {
        self.code = code
        self.message = message
        self.details = details
    }

    public var description: String {
        message.isEmpty ? code.rawValue : "\(code.rawValue): \(message)"
    }

    /// The error as the `error` member of a response envelope.
    public var jsonValue: HybridWebJSONValue {
        var members: [String: HybridWebJSONValue] = ["code": .string(code.rawValue), "message": .string(message)]
        if let details {
            members["details"] = details
        }
        return .object(members)
    }
}
