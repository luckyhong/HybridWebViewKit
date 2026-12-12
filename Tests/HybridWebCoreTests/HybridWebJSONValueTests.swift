import HybridWebCore
import XCTest

final class HybridWebJSONValueTests: XCTestCase {
    func testParsesAllValueKinds() throws {
        let value = try HybridWebJSONValue.parse(#"{"a":[1,true,null,"s",{"b":2.5}]}"#, maxBytes: 1_000, maxDepth: 3)
        XCTAssertEqual(value, ["a": [1, true, nil, "s", ["b": 2.5]]])
    }

    func testBooleansAreNotNumbers() throws {
        let value = try HybridWebJSONValue.parse("[true, 1, 0, false]", maxBytes: 100, maxDepth: 1)
        XCTAssertEqual(value, [true, 1, 0, false])
    }

    func testFragmentsAreAllowed() throws {
        XCTAssertEqual(try HybridWebJSONValue.parse(#""x""#, maxBytes: 10, maxDepth: 0), "x")
    }

    func testSizeLimitCountsUTF8Bytes() {
        // Two Chinese characters are six UTF-8 bytes, plus two quotes.
        XCTAssertNoThrow(try HybridWebJSONValue.parse(#""你好""#, maxBytes: 8, maxDepth: 0))
        XCTAssertThrowsError(try HybridWebJSONValue.parse(#""你好""#, maxBytes: 7, maxDepth: 0)) { error in
            XCTAssertEqual(error as? HybridWebJSONParsingError, .tooLarge)
        }
    }

    func testDepthLimit() {
        let nested = String(repeating: "[", count: 5) + String(repeating: "]", count: 5)
        XCTAssertNoThrow(try HybridWebJSONValue.parse(nested, maxBytes: 100, maxDepth: 5))
        XCTAssertThrowsError(try HybridWebJSONValue.parse(nested, maxBytes: 100, maxDepth: 4)) { error in
            XCTAssertEqual(error as? HybridWebJSONParsingError, .tooDeep)
        }
    }

    func testMalformedInput() {
        XCTAssertThrowsError(try HybridWebJSONValue.parse("{", maxBytes: 100, maxDepth: 4)) { error in
            XCTAssertEqual(error as? HybridWebJSONParsingError, .malformed)
        }
    }

    func testUnsupportedFoundationValues() {
        XCTAssertThrowsError(try HybridWebJSONValue(foundationObject: Date(), maxDepth: 1))
        XCTAssertThrowsError(try HybridWebJSONValue(foundationObject: Double.nan, maxDepth: 1))
    }

    func testFoundationRoundTrip() throws {
        let value: HybridWebJSONValue = ["list": [1, "two", false, nil], "nested": ["x": 1.5]]
        XCTAssertEqual(try HybridWebJSONValue(foundationObject: value.foundationObject, maxDepth: 4), value)
    }

    func testJSONStringIsSortedAndCompact() {
        let value: HybridWebJSONValue = ["b": 1, "a": [true]]
        XCTAssertEqual(value.jsonString(), #"{"a":[true],"b":1}"#)
    }

    func testCodableBridging() throws {
        struct Payload: Codable, Equatable {
            var text: String
            var count: Int
        }
        let value = try HybridWebJSONValue(encoding: Payload(text: "hi", count: 2))
        XCTAssertEqual(value, ["text": "hi", "count": 2])
        XCTAssertEqual(try value.decode(as: Payload.self), Payload(text: "hi", count: 2))
        XCTAssertThrowsError(try HybridWebJSONValue(["text": 1]).decode(as: Payload.self))
    }

    func testCodableConformance() throws {
        let value: HybridWebJSONValue = ["a": [1, nil, "x", true]]
        let data = try JSONEncoder().encode(value)
        XCTAssertEqual(try JSONDecoder().decode(HybridWebJSONValue.self, from: data), value)
    }

    func testAccessors() {
        let value: HybridWebJSONValue = ["s": "x", "n": 1, "b": true, "a": [], "o": [:], "z": nil]
        XCTAssertEqual(value["s"]?.stringValue, "x")
        XCTAssertEqual(value["n"]?.numberValue, 1)
        XCTAssertEqual(value["b"]?.boolValue, true)
        XCTAssertEqual(value["a"]?.arrayValue, [])
        XCTAssertEqual(value["o"]?.objectValue, [:])
        XCTAssertEqual(value["z"]?.isNull, true)
        XCTAssertNil(value["missing"])
        XCTAssertNil(HybridWebJSONValue.string("x")["s"])
    }
}

private extension HybridWebJSONValue {
    init(_ members: [String: HybridWebJSONValue]) {
        self = .object(members)
    }
}
