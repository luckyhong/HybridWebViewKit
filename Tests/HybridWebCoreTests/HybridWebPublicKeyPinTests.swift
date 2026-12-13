import HybridWebCore
import XCTest

final class HybridWebPublicKeyPinTests: XCTestCase {
    private let hashA = Data(repeating: 1, count: 32).base64EncodedString()
    private let hashB = Data(repeating: 2, count: 32).base64EncodedString()

    func testPinMatchesHostCaseInsensitively() {
        let pin = HybridWebPublicKeyPin(host: "Example.com", sha256Base64: [hashA])
        XCTAssertTrue(pin.matches(host: "EXAMPLE.com"))
        XCTAssertFalse(pin.matches(host: "a.example.com"))
    }

    func testPinWithSubdomains() {
        let pin = HybridWebPublicKeyPin(host: "example.com", includesSubdomains: true, sha256Base64: [hashA])
        XCTAssertTrue(pin.matches(host: "a.example.com"))
        XCTAssertTrue(pin.matches(host: "example.com"))
        XCTAssertFalse(pin.matches(host: "badexample.com"))
    }

    func testTrailingDotIsIgnoredOnBothSides() {
        let pin = HybridWebPublicKeyPin(host: "api.example.com", sha256Base64: [hashA])
        XCTAssertTrue(pin.matches(host: "api.example.com."))
        XCTAssertTrue(pin.matches(host: "API.example.com."))
        XCTAssertFalse(pin.matches(host: "api.example.com.."))

        let dotted = HybridWebPublicKeyPin(host: "api.example.com.", sha256Base64: [hashA])
        XCTAssertTrue(dotted.matches(host: "api.example.com"))
        XCTAssertTrue(dotted.matches(host: "api.example.com."))

        let subdomains = HybridWebPublicKeyPin(host: "example.com.", includesSubdomains: true, sha256Base64: [hashA])
        XCTAssertTrue(subdomains.matches(host: "a.example.com"))
        XCTAssertTrue(subdomains.matches(host: "a.example.com."))
        XCTAssertFalse(subdomains.matches(host: "badexample.com."))

        let navigation = HybridWebNavigationConfiguration(publicKeyPins: [pin])
        XCTAssertEqual(navigation.pinnedKeyHashes(forHost: "api.example.com."), [Data(repeating: 1, count: 32)])
    }

    func testPinnedKeyHashesUnionsMatchingPins() {
        let navigation = HybridWebNavigationConfiguration(publicKeyPins: [
            HybridWebPublicKeyPin(host: "example.com", includesSubdomains: true, sha256Base64: [hashA]),
            HybridWebPublicKeyPin(host: "api.example.com", sha256Base64: [hashB]),
        ])
        XCTAssertEqual(
            navigation.pinnedKeyHashes(forHost: "API.example.com"),
            [Data(repeating: 1, count: 32), Data(repeating: 2, count: 32)]
        )
        XCTAssertNil(navigation.pinnedKeyHashes(forHost: "other.com"))
    }
}
