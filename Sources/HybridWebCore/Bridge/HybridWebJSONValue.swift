import Foundation

/// A JSON value exchanged with pages.
///
/// Numbers are stored as `Double`, as in JavaScript. Integers beyond ±2^53 lose precision; send them
/// as strings.
public enum HybridWebJSONValue: Sendable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([HybridWebJSONValue])
    case object([String: HybridWebJSONValue])

    // MARK: - Accessors

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var numberValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var arrayValue: [HybridWebJSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var objectValue: [String: HybridWebJSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public var isNull: Bool {
        self == .null
    }

    /// The member `key` of an object, or `nil` for missing members and non-objects.
    public subscript(key: String) -> HybridWebJSONValue? {
        objectValue?[key]
    }

    // MARK: - Parsing with limits

    /// Parses JSON text, rejecting input over `maxBytes` UTF-8 bytes or nested deeper than `maxDepth`.
    public static func parse(_ text: String, maxBytes: Int, maxDepth: Int) throws(HybridWebJSONParsingError) -> Self {
        let data = Data(text.utf8)
        guard data.count <= maxBytes else { throw .tooLarge }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw .malformed
        }
        return try Self(foundationObject: object, maxDepth: maxDepth)
    }

    /// Converts the output of `JSONSerialization` (or a WebKit message body) into a JSON value.
    ///
    /// - Throws: ``HybridWebJSONParsingError/tooDeep`` beyond `maxDepth` levels of arrays and objects,
    ///   ``HybridWebJSONParsingError/unsupportedValue`` for anything that is not JSON (dates, NaN, ...).
    public init(foundationObject: Any, maxDepth: Int) throws(HybridWebJSONParsingError) {
        self = try Self.convert(foundationObject, remainingDepth: maxDepth)
    }

    private static func convert(_ object: Any, remainingDepth: Int) throws(HybridWebJSONParsingError) -> Self {
        switch object {
        case is NSNull:
            return .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            let value = number.doubleValue
            guard value.isFinite else { throw .unsupportedValue }
            return .number(value)
        case let string as String:
            return .string(string)
        case let array as [Any]:
            guard remainingDepth > 0 else { throw .tooDeep }
            var result: [Self] = []
            result.reserveCapacity(array.count)
            for element in array {
                result.append(try convert(element, remainingDepth: remainingDepth - 1))
            }
            return .array(result)
        case let dictionary as [String: Any]:
            guard remainingDepth > 0 else { throw .tooDeep }
            var result: [String: Self] = [:]
            result.reserveCapacity(dictionary.count)
            for (key, value) in dictionary {
                result[key] = try convert(value, remainingDepth: remainingDepth - 1)
            }
            return .object(result)
        default:
            throw .unsupportedValue
        }
    }

    // MARK: - Output

    /// The value as Foundation objects, suitable for WebKit replies and script arguments.
    public var foundationObject: Any {
        switch self {
        case .null: NSNull()
        case .bool(let value): value
        case .number(let value): value
        case .string(let value): value
        case .array(let values): values.map(\.foundationObject)
        case .object(let members): members.mapValues(\.foundationObject)
        }
    }

    /// Compact JSON text with sorted keys.
    public func jsonString() -> String {
        let options: JSONSerialization.WritingOptions = [.fragmentsAllowed, .sortedKeys]
        guard
            let data = try? JSONSerialization.data(withJSONObject: foundationObject, options: options),
            let text = String(data: data, encoding: .utf8)
        else { return "null" }
        return text
    }

    // MARK: - Codable bridging

    /// Encodes a value through `JSONEncoder`.
    public init<T: Encodable>(encoding value: T, encoder: JSONEncoder = JSONEncoder()) throws {
        let data = try encoder.encode(value)
        let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        self = try Self(foundationObject: object, maxDepth: .max)
    }

    /// Decodes a value through `JSONDecoder`.
    public func decode<T: Decodable>(as type: T.Type, decoder: JSONDecoder = JSONDecoder()) throws -> T {
        let data = try JSONSerialization.data(withJSONObject: foundationObject, options: [.fragmentsAllowed])
        return try decoder.decode(type, from: data)
    }
}

extension HybridWebJSONValue: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([HybridWebJSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: HybridWebJSONValue].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

extension HybridWebJSONValue: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByStringLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(nilLiteral: ()) { self = .null }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(stringLiteral value: String) { self = .string(value) }
    public init(arrayLiteral elements: HybridWebJSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, HybridWebJSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
}

/// Why JSON input was rejected.
public enum HybridWebJSONParsingError: Error, Sendable, Equatable {
    case malformed
    case tooLarge
    case tooDeep
    case unsupportedValue
}
