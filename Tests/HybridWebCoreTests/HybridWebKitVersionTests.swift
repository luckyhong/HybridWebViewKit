import HybridWebCore
import XCTest

final class HybridWebKitVersionTests: XCTestCase {
    func testBridgeProtocolVersionHasMajorAndMinorComponents() {
        let components = HybridWebKitVersion.bridgeProtocol.split(separator: ".")
        XCTAssertEqual(components.count, 2)
        XCTAssertTrue(components.allSatisfy { Int($0) != nil })
    }
}
