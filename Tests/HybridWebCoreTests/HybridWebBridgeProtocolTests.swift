@testable import HybridWebCore
import XCTest

/// Runs the shared wire-protocol fixtures and the bridge value types.
final class HybridWebBridgeProtocolTests: XCTestCase {
    private struct Fixtures: Decodable {
        struct Valid: Decodable {
            var name: String
            var raw: String
            var expect: HybridWebJSONValue
        }

        struct Invalid: Decodable {
            var name: String
            var raw: String
            var code: String
            var replyTo: String?
        }

        struct Outbound: Decodable {
            var name: String
            var wire: HybridWebJSONValue
        }

        var valid: [Valid]
        var invalid: [Invalid]
        var outbound: [Outbound]
    }

    private func loadFixtures() throws -> Fixtures {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "inbound", withExtension: "json", subdirectory: "Fixtures/BridgeProtocol"))
        return try JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: url))
    }

    func testValidFixtures() throws {
        let fixtures = try loadFixtures()
        XCTAssertFalse(fixtures.valid.isEmpty)
        for fixture in fixtures.valid {
            let message = try HybridWebBridgeInboundMessage.parse(fixture.raw, limits: .default)
            XCTAssertEqual(Self.describe(message), fixture.expect, fixture.name)
        }
    }

    func testInvalidFixtures() throws {
        let fixtures = try loadFixtures()
        XCTAssertFalse(fixtures.invalid.isEmpty)
        for fixture in fixtures.invalid {
            do {
                let message = try HybridWebBridgeInboundMessage.parse(fixture.raw, limits: .default)
                XCTFail("\(fixture.name): accepted \(message)")
            } catch {
                XCTAssertEqual(error.error.code.rawValue, fixture.code, fixture.name)
                XCTAssertEqual(error.requestID, fixture.replyTo, fixture.name)
            }
        }
    }

    func testOutboundFixtures() throws {
        let fixtures = try loadFixtures()
        let produced: [String: HybridWebJSONValue] = [
            "success response": HybridWebBridgeResponse.success(id: "r1", ["shared": true]).jsonValue,
            "failure response": HybridWebBridgeResponse.failure(id: "r1", HybridWebBridgeError(.permissionDenied)).jsonValue,
            "event": HybridWebBridgeEvent(namespace: "app", name: "visibility", data: ["visible": false]).jsonValue,
        ]
        XCTAssertEqual(Set(produced.keys), Set(fixtures.outbound.map(\.name)))
        for fixture in fixtures.outbound {
            XCTAssertEqual(produced[fixture.name], fixture.wire, fixture.name)
        }
    }

    func testResponseDecodesOutboundFixtures() throws {
        let fixtures = try loadFixtures()
        var decoded: [String: HybridWebBridgeResponse] = [:]
        for fixture in fixtures.outbound {
            let response = HybridWebBridgeResponse.decode(wireText: fixture.wire.jsonString())
            if fixture.wire["ok"] == nil {
                // Events are not replies.
                XCTAssertNil(response, fixture.name)
            } else {
                XCTAssertEqual(response?.jsonValue, fixture.wire, fixture.name)
                decoded[fixture.name] = response
            }
        }
        XCTAssertEqual(decoded["success response"], .success(id: "r1", ["shared": true]))
        XCTAssertEqual(decoded["failure response"], .failure(id: "r1", HybridWebBridgeError(.permissionDenied)))
    }

    func testResponseDecodeKeepsErrorDetailsAndRejectsMalformedText() {
        let error = HybridWebBridgeError(.invalidParams, message: "bad", details: ["field": "a"])
        let response = HybridWebBridgeResponse.failure(id: "r2", error)
        XCTAssertEqual(HybridWebBridgeResponse.decode(wireText: response.jsonValue.jsonString()), response)
        let malformed = [
            "not json", "[]", "{}", #"{"id":"r1"}"#, #"{"id":"r1","ok":false}"#,
            #"{"id":"r1","ok":false,"error":{"message":"x"}}"#, #"{"ok":true,"result":1}"#,
        ]
        for text in malformed {
            XCTAssertNil(HybridWebBridgeResponse.decode(wireText: text), text)
        }
    }

    func testMessageSizeAndDepthLimits() {
        var limits = HybridWebBridgeLimits.default
        limits.maxMessageBytes = 64
        let big = #"{"type":"request","id":"r1","method":"ui.toast","params":"\#(String(repeating: "x", count: 64))"}"#
        XCTAssertEqual(Self.failureCode(big, limits), .payloadTooLarge)

        limits = .default
        limits.maxNestingDepth = 2
        let shallow = #"{"type":"request","id":"r1","method":"ui.toast","params":{"a":{"b":1}}}"#
        let deep = #"{"type":"request","id":"r1","method":"ui.toast","params":{"a":{"b":[1]}}}"#
        XCTAssertNil(Self.failureCode(shallow, limits))
        XCTAssertEqual(Self.failureCode(deep, limits), .payloadTooLarge)
    }

    func testHandshakeResult() {
        let result = HybridWebBridgeHandshakeResult(version: .current, methods: ["ui.toast", "app.getInfo"], events: ["app.visibility"])
        XCTAssertEqual(result.jsonValue, ["version": "1.0", "methods": ["app.getInfo", "ui.toast"], "events": ["app.visibility"]])
    }

    func testErrorJSONIncludesDetailsOnlyWhenPresent() {
        XCTAssertEqual(HybridWebBridgeError(.timeout).jsonValue, ["code": "timeout", "message": ""])
        XCTAssertEqual(
            HybridWebBridgeError(.invalidParams, message: "text", details: ["field": "text"]).jsonValue,
            ["code": "invalid_params", "message": "text", "details": ["field": "text"]]
        )
        XCTAssertEqual(HybridWebBridgeError(.invalidParams, message: "m").description, "invalid_params: m")
    }

    // MARK: - Names

    func testNames() {
        XCTAssertTrue(HybridWebBridgeNames.isValidNamespace("navigation"))
        XCTAssertTrue(HybridWebBridgeNames.isValidNamespace("a1"))
        XCTAssertFalse(HybridWebBridgeNames.isValidNamespace("Navigation"))
        XCTAssertFalse(HybridWebBridgeNames.isValidNamespace("_x"))
        XCTAssertFalse(HybridWebBridgeNames.isValidNamespace(String(repeating: "a", count: 33)))
        XCTAssertFalse(HybridWebBridgeNames.isValidMember("set-title"))
        XCTAssertFalse(HybridWebBridgeNames.isValidMember("ü"))
        XCTAssertTrue(HybridWebBridgeNames.isValidMessageID("A-z_0"))
        XCTAssertFalse(HybridWebBridgeNames.isValidMessageID(""))
        XCTAssertNil(HybridWebBridgeNames.split(qualifiedName: "ui."))
        XCTAssertEqual(HybridWebBridgeNames.split(qualifiedName: "ui.toast")?.member, "toast")
    }

    // MARK: - Versions

    func testVersionParsing() {
        XCTAssertEqual(HybridWebBridgeProtocolVersion("1.2"), HybridWebBridgeProtocolVersion(major: 1, minor: 2))
        for invalid in ["1", "1.", ".1", "1.2.3", "-1.0", "a.b", "１.０"] {
            XCTAssertNil(HybridWebBridgeProtocolVersion(invalid), invalid)
        }
        XCTAssertLessThan(HybridWebBridgeProtocolVersion(major: 1, minor: 9), HybridWebBridgeProtocolVersion(major: 2, minor: 0))
    }

    func testVersionNegotiation() {
        let v1_0 = HybridWebBridgeProtocolVersion(major: 1, minor: 0)
        let v1_3 = HybridWebBridgeProtocolVersion(major: 1, minor: 3)
        let v2_1 = HybridWebBridgeProtocolVersion(major: 2, minor: 1)
        XCTAssertEqual(HybridWebBridgeProtocolVersion.negotiate(native: [v1_3], page: [v1_0]), v1_0)
        XCTAssertEqual(HybridWebBridgeProtocolVersion.negotiate(native: [v1_0], page: [v1_3]), v1_0)
        XCTAssertEqual(HybridWebBridgeProtocolVersion.negotiate(native: [v1_3, v2_1], page: [v1_0, v2_1]), v2_1)
        XCTAssertNil(HybridWebBridgeProtocolVersion.negotiate(native: [v2_1], page: [v1_3]))
    }

    func testVersionCodable() throws {
        let data = try JSONEncoder().encode([HybridWebBridgeProtocolVersion.current])
        XCTAssertEqual(String(data: data, encoding: .utf8), #"["1.0"]"#)
        XCTAssertThrowsError(try JSONDecoder().decode([HybridWebBridgeProtocolVersion].self, from: Data(#"["x"]"#.utf8)))
    }

    // MARK: - Authorization

    func testAuthorizerChecksOriginFrameAndMethod() throws {
        let authorizer = HybridWebBridgeAuthorizer(rules: [
            HybridWebBridgeAccessRule(origin: try XCTUnwrap(.exact("https://app.test")), frames: .mainFrameOnly, methods: .all),
            HybridWebBridgeAccessRule(
                origin: .domainAndSubdomains(host: "widgets.test", scheme: "https"),
                frames: .allFrames,
                methods: .methods(["share.open"])
            ),
        ])
        let app = HybridWebOrigin(scheme: "https", host: "app.test")
        let widget = HybridWebOrigin(scheme: "https", host: "a.widgets.test")
        let other = HybridWebOrigin(scheme: "https", host: "other.test")

        XCTAssertNil(authorizer.denial(namespace: "ui", method: "toast", frameOrigin: app, isMainFrame: true))
        XCTAssertEqual(authorizer.denial(namespace: "ui", method: "toast", frameOrigin: app, isMainFrame: false), .frameNotAllowed)
        XCTAssertNil(authorizer.denial(namespace: "share", method: "open", frameOrigin: widget, isMainFrame: false))
        XCTAssertEqual(authorizer.denial(namespace: "ui", method: "toast", frameOrigin: widget, isMainFrame: false), .methodNotAllowed)
        XCTAssertEqual(authorizer.denial(namespace: "ui", method: "toast", frameOrigin: other, isMainFrame: true), .untrustedOrigin)
        XCTAssertEqual(authorizer.denial(namespace: "ui", method: "toast", frameOrigin: nil, isMainFrame: true), .opaqueOrigin)

        XCTAssertTrue(authorizer.admits(frameOrigin: app, isMainFrame: true))
        XCTAssertFalse(authorizer.admits(frameOrigin: app, isMainFrame: false))
        XCTAssertFalse(authorizer.admits(frameOrigin: nil, isMainFrame: true))

        XCTAssertTrue(authorizer.admitsEvents(inNamespace: "app", frameOrigin: app, isMainFrame: true))
        XCTAssertTrue(authorizer.admitsEvents(inNamespace: "share", frameOrigin: widget, isMainFrame: false))
        XCTAssertFalse(authorizer.admitsEvents(inNamespace: "ui", frameOrigin: widget, isMainFrame: false))
        XCTAssertFalse(authorizer.admitsEvents(inNamespace: "app", frameOrigin: other, isMainFrame: true))
    }

    func testMethodSelector() {
        XCTAssertTrue(HybridWebBridgeMethodSelector.namespaces(["ui"]).matches(namespace: "ui", method: "toast"))
        XCTAssertFalse(HybridWebBridgeMethodSelector.namespaces(["ui"]).matches(namespace: "share", method: "open"))
        XCTAssertFalse(HybridWebBridgeMethodSelector.methods(["ui.toast"]).matches(namespace: "ui", method: "alert"))
        XCTAssertTrue(HybridWebBridgeMethodSelector.methods(["ui.toast"]).grantsEvents(inNamespace: "ui"))
        XCTAssertFalse(HybridWebBridgeMethodSelector.methods(["ui.toast"]).grantsEvents(inNamespace: "u"))
        XCTAssertFalse(HybridWebBridgeMethodSelector.namespaces(["ui"]).grantsEvents(inNamespace: "app"))
    }

    func testRateLimiterSlidingWindow() {
        var limiter = HybridWebBridgeRateLimiter(maxPerSecond: 2)
        XCTAssertTrue(limiter.admit(at: 0))
        XCTAssertTrue(limiter.admit(at: 0.5))
        XCTAssertFalse(limiter.admit(at: 0.9))
        XCTAssertTrue(limiter.admit(at: 1.01))
        XCTAssertFalse(limiter.admit(at: 1.2))
        XCTAssertTrue(limiter.admit(at: 3))
    }

    // MARK: - Helpers

    private static func failureCode(_ raw: String, _ limits: HybridWebBridgeLimits) -> HybridWebBridgeErrorCode? {
        do {
            _ = try HybridWebBridgeInboundMessage.parse(raw, limits: limits)
            return nil
        } catch {
            return error.error.code
        }
    }

    /// The message in the fixture's `expect` shape.
    private static func describe(_ message: HybridWebBridgeInboundMessage) -> HybridWebJSONValue {
        switch message {
        case .request(let request):
            return [
                "type": "request",
                "id": .string(request.id),
                "namespace": .string(request.namespace),
                "method": .string(request.method),
                "params": request.params,
            ]
        case .handshake(let handshake):
            var members: [String: HybridWebJSONValue] = [
                "type": "handshake",
                "id": .string(handshake.id),
                "versions": .array(handshake.versions.map { .string($0.description) }),
            ]
            members["sdkVersion"] = handshake.sdkVersion.map(HybridWebJSONValue.string)
            return .object(members)
        }
    }
}
