import Foundation

/// A `major.minor` version of the bridge wire protocol.
///
/// Sides with the same major version can talk to each other; the minor version only adds optional
/// features. The negotiated version is the highest common major version, with the smaller of the two
/// sides' highest minor versions for that major.
public struct HybridWebBridgeProtocolVersion: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public let major: Int
    public let minor: Int

    public init(major: Int, minor: Int) {
        self.major = major
        self.minor = minor
    }

    /// Parses `"major.minor"`. Returns `nil` for anything else, including negative numbers.
    public init?(_ string: String) {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard
            parts.count == 2,
            parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
            let major = Int(parts[0]),
            let minor = Int(parts[1])
        else { return nil }
        self.init(major: major, minor: minor)
    }

    /// The version this package implements.
    public static let current = HybridWebBridgeProtocolVersion(major: 1, minor: 0)

    public var description: String {
        "\(major).\(minor)"
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor) < (rhs.major, rhs.minor)
    }

    /// Picks the version both sides speak, or `nil` when they share no major version.
    public static func negotiate(native: [Self], page: [Self]) -> Self? {
        let commonMajors = Set(native.map(\.major)).intersection(page.map(\.major))
        guard let major = commonMajors.max() else { return nil }
        let nativeMinor = native.filter { $0.major == major }.map(\.minor).max() ?? 0
        let pageMinor = page.filter { $0.major == major }.map(\.minor).max() ?? 0
        return Self(major: major, minor: min(nativeMinor, pageMinor))
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let string = try container.decode(String.self)
        guard let version = Self(string) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid protocol version \(string)"
            )
        }
        self = version
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
