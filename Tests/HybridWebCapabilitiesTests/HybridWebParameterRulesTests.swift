@testable import HybridWebCapabilities
import HybridWebCore
import XCTest

/// Shared parameter checks: every failure is `invalid_params` and never echoes the value.
final class HybridWebParameterRulesTests: XCTestCase {
    private func code(_ body: () throws -> Void) -> HybridWebBridgeError? {
        do {
            try body()
            return nil
        } catch {
            return error as? HybridWebBridgeError
        }
    }

    func testTextRejectsBlankAndTooLongButNeverEchoesTheValue() {
        XCTAssertEqual(code { _ = try HybridWebParameterRules.text("  \n", "message", maxLength: 10) }?.code, .invalidParams)
        let secret = String(repeating: "s", count: 11)
        let error = code { _ = try HybridWebParameterRules.text(secret, "message", maxLength: 10) }
        XCTAssertEqual(error?.code, .invalidParams)
        XCTAssertFalse(error?.message.contains(secret) ?? true)
        XCTAssertNil(code { _ = try HybridWebParameterRules.text("", "text", maxLength: 10, allowsEmpty: true) })
        XCTAssertNil(code { _ = try HybridWebParameterRules.optionalText(nil, "title", maxLength: 1) })
    }

    func testWebURLAcceptsOnlyAbsoluteHTTP() {
        for good in ["https://example.com/a?b=c", "http://127.0.0.1:8080/"] {
            XCTAssertNil(code { _ = try HybridWebParameterRules.webURL(good, "url") }, good)
        }
        for bad in ["javascript:alert(1)", "/relative", "file:///etc/hosts", "https://", "data:text/html,x"] {
            XCTAssertEqual(code { _ = try HybridWebParameterRules.webURL(bad, "url") }?.code, .invalidParams, bad)
        }
    }

    func testNumbersUseDefaultsAndRanges() throws {
        XCTAssertEqual(try HybridWebParameterRules.integer(nil, "n", in: 1...9, default: 3), 3)
        XCTAssertEqual(try HybridWebParameterRules.integer(9, "n", in: 1...9, default: 3), 9)
        XCTAssertEqual(code { _ = try HybridWebParameterRules.integer(10, "n", in: 1...9, default: 3) }?.code, .invalidParams)
        XCTAssertEqual(try HybridWebParameterRules.number(nil, "q", in: 0.1...1, default: 0.8), 0.8)
        XCTAssertEqual(code { _ = try HybridWebParameterRules.number(0, "q", in: 0.1...1, default: 0.8) }?.code, .invalidParams)
    }
}
