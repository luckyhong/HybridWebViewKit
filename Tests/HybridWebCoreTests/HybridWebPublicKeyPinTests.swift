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
