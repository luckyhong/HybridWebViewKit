import Foundation

// Wire format, version 1.x. Pages send JSON text through the SDK; native code answers with objects.
//
// Page → native:
//   {"type":"handshake","id":"h1","versions":["1.0"],"sdkVersion":"1.0.0"}
//   {"type":"request","id":"r1","method":"ui.toast","params":{"text":"Hi"}}
// Native → page (reply to the message above):
//   {"id":"r1","ok":true,"result":{...}}
//   {"id":"r1","ok":false,"error":{"code":"invalid_params","message":"..."}}
// Native → page (event):
//   {"type":"event","name":"app.visibility","data":{"visible":false}}

/// A message sent by a page, after validation.
public enum HybridWebBridgeInboundMessage: Sendable, Equatable {
    case handshake(HybridWebBridgeHandshake)
    case request(HybridWebBridgeRequest)

    /// The message identifier, used to address the reply.
    public var id: String {
        switch self {
        case .handshake(let handshake): handshake.id
        case .request(let request): request.id
        }
    }

    /// Parses and validates a message, enforcing the size and nesting limits.
    ///
    /// The nesting limit applies to `params`; the envelope itself adds one level.
    public static func parse(
        _ text: String,
        limits: HybridWebBridgeLimits
    ) throws(HybridWebBridgeInboundFailure) -> Self {
        let value: HybridWebJSONValue
        do throws(HybridWebJSONParsingError) {
            value = try HybridWebJSONValue.parse(
                text,
                maxBytes: limits.maxMessageBytes,
                maxDepth: limits.maxNestingDepth + 1
            )
        } catch .tooLarge {
            throw .rejected(.payloadTooLarge, "Message too large")
        } catch .tooDeep {
            throw .rejected(.payloadTooLarge, "Nesting too deep")
        } catch {
            throw .invalid(nil, "Malformed JSON")
        }

        guard let object = value.objectValue else { throw .invalid(nil, "Message must be an object") }
        guard let id = object["id"]?.stringValue, HybridWebBridgeNames.isValidMessageID(id) else {
            throw .invalid(nil, "Missing or invalid id")
        }
        switch object["type"]?.stringValue {
        case "handshake":
            guard let rawVersions = object["versions"]?.arrayValue, !rawVersions.isEmpty else {
                throw .invalid(id, "Missing versions")
            }
            let versions = rawVersions.compactMap { $0.stringValue.flatMap(HybridWebBridgeProtocolVersion.init) }
            guard versions.count == rawVersions.count else { throw .invalid(id, "Invalid version") }
            let sdkVersion = object["sdkVersion"]?.stringValue
            return .handshake(HybridWebBridgeHandshake(id: id, versions: versions, sdkVersion: sdkVersion))
        case "request":
            guard
                let method = object["method"]?.stringValue,
                let (namespace, name) = HybridWebBridgeNames.split(qualifiedName: method)
            else { throw .invalid(id, "Missing or invalid method") }
            let params = object["params"] ?? .null
            return .request(HybridWebBridgeRequest(id: id, namespace: namespace, method: name, params: params))
        default:
            throw .invalid(id, "Unknown type")
        }
    }
}

/// Why an inbound message was rejected, with the identifier to reply to when one could be read.
public struct HybridWebBridgeInboundFailure: Error, Sendable, Equatable {
    public var requestID: String?
    public var error: HybridWebBridgeError

    public init(requestID: String?, error: HybridWebBridgeError) {
        self.requestID = requestID
        self.error = error
    }

    static func invalid(_ requestID: String?, _ message: String) -> Self {
        Self(requestID: requestID, error: HybridWebBridgeError(.invalidMessage, message: message))
    }

    static func rejected(_ code: HybridWebBridgeErrorCode, _ message: String) -> Self {
        Self(requestID: nil, error: HybridWebBridgeError(code, message: message))
    }
}

/// The first message of a page: the protocol versions its SDK speaks.
public struct HybridWebBridgeHandshake: Sendable, Equatable {
    public var id: String
    public var versions: [HybridWebBridgeProtocolVersion]
    /// The SDK's own version, for diagnostics only.
    public var sdkVersion: String?

    public init(id: String, versions: [HybridWebBridgeProtocolVersion], sdkVersion: String? = nil) {
        self.id = id
        self.versions = versions
        self.sdkVersion = sdkVersion
    }
}

/// A method call from a page.
public struct HybridWebBridgeRequest: Sendable, Equatable {
    /// Unique among the page's pending requests.
    public var id: String
    public var namespace: String
    public var method: String
    public var params: HybridWebJSONValue

    public init(id: String, namespace: String, method: String, params: HybridWebJSONValue = .null) {
        self.id = id
        self.namespace = namespace
        self.method = method
        self.params = params
    }

    /// `namespace.method`.
    public var qualifiedMethod: String {
        "\(namespace).\(method)"
    }
}

/// The reply to a handshake or request.
public struct HybridWebBridgeResponse: Sendable, Equatable {
    public var id: String
    public var outcome: Result<HybridWebJSONValue, HybridWebBridgeError>

    public init(id: String, outcome: Result<HybridWebJSONValue, HybridWebBridgeError>) {
        self.id = id
        self.outcome = outcome
    }

    public static func success(id: String, _ result: HybridWebJSONValue = .null) -> Self {
        Self(id: id, outcome: .success(result))
    }

    public static func failure(id: String, _ error: HybridWebBridgeError) -> Self {
        Self(id: id, outcome: .failure(error))
    }

    /// Parses the wire text of a reply; `nil` when it is not a reply envelope (events are not replies).
    package static func decode(wireText: String) -> HybridWebBridgeResponse? {
        // Outbound replies are size-limited, not depth-limited, so parse without a size cap.
        guard
            let value = try? HybridWebJSONValue.parse(wireText, maxBytes: Int.max, maxDepth: 128),
            let id = value["id"]?.stringValue,
            case .bool(let isOK)? = value["ok"]
        else { return nil }
        if isOK {
            return .success(id: id, value["result"] ?? .null)
        }
        guard
            let error = value["error"],
            let code = error["code"]?.stringValue,
            let message = error["message"]?.stringValue
        else { return nil }
        let bridgeError = HybridWebBridgeError(
            HybridWebBridgeErrorCode(rawValue: code),
            message: message,
            details: error["details"]
        )
        return .failure(id: id, bridgeError)
    }

    /// The wire representation.
    public var jsonValue: HybridWebJSONValue {
        switch outcome {
        case .success(let result):
            ["id": .string(id), "ok": true, "result": result]
        case .failure(let error):
            ["id": .string(id), "ok": false, "error": error.jsonValue]
        }
    }
}

/// The successful reply to a handshake.
public struct HybridWebBridgeHandshakeResult: Sendable, Equatable {
    public var version: HybridWebBridgeProtocolVersion
    /// Methods the calling frame may use, qualified and sorted.
    public var methods: [String]
    /// Events the page may subscribe to, qualified and sorted.
    public var events: [String]

    public init(version: HybridWebBridgeProtocolVersion, methods: [String], events: [String]) {
        self.version = version
        self.methods = methods.sorted()
        self.events = events.sorted()
    }

    public var jsonValue: HybridWebJSONValue {
        [
            "version": .string(version.description),
            "methods": .array(methods.map(HybridWebJSONValue.string)),
            "events": .array(events.map(HybridWebJSONValue.string)),
        ]
    }
}

/// An event pushed to pages.
public struct HybridWebBridgeEvent: Sendable, Equatable {
    public var namespace: String
    public var name: String
    public var data: HybridWebJSONValue

    public init(namespace: String, name: String, data: HybridWebJSONValue = .null) {
        self.namespace = namespace
        self.name = name
        self.data = data
    }

    /// `namespace.name`.
    public var qualifiedName: String {
        "\(namespace).\(name)"
    }

    /// The wire representation.
    public var jsonValue: HybridWebJSONValue {
        ["type": "event", "name": .string(qualifiedName), "data": data]
    }
}

/// Naming rules shared by methods, events and message identifiers.
public enum HybridWebBridgeNames {
    /// Namespaces: a lower-case letter followed by up to 31 ASCII letters or digits, for example `navigation`.
    public static func isValidNamespace(_ name: String) -> Bool {
        isIdentifier(name, maxLength: 32)
    }

    /// Methods and events: a lower-case letter followed by up to 63 ASCII letters or digits, for example `setTitle`.
    public static func isValidMember(_ name: String) -> Bool {
        isIdentifier(name, maxLength: 64)
    }

    /// Message identifiers: 1–64 ASCII letters, digits, `_` or `-`.
    public static func isValidMessageID(_ id: String) -> Bool {
        (1...64).contains(id.utf8.count) && id.utf8.allSatisfy { byte in
            isASCIIAlphanumeric(byte) || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "-")
        }
    }

    /// Splits `namespace.member`, validating both parts.
    public static func split(qualifiedName: String) -> (namespace: String, member: String)? {
        let parts = qualifiedName.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let namespace = String(parts[0])
        let member = String(parts[1])
        guard isValidNamespace(namespace), isValidMember(member) else { return nil }
        return (namespace, member)
    }

    private static func isIdentifier(_ name: String, maxLength: Int) -> Bool {
        let bytes = Array(name.utf8)
        guard let first = bytes.first, bytes.count <= maxLength else { return false }
        return (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(first) && bytes.allSatisfy(isASCIIAlphanumeric)
    }

    private static func isASCIIAlphanumeric(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
            || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }
}
