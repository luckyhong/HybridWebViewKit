import HybridWebCore
import XCTest

final class HybridWebTitleResolverTests: XCTestCase {
    func testFixedIgnoresPageAndBridge() {
        let resolver = HybridWebTitleResolver(policy: .fixed("Terms"))
        XCTAssertEqual(resolver.resolve(pageTitle: "Page", bridgeOverride: "Bridge"), "Terms")
        XCTAssertFalse(HybridWebTitlePolicy.fixed("Terms").acceptsBridgeOverride)
    }

    func testHiddenShowsNothing() {
        XCTAssertNil(HybridWebTitleResolver(policy: .hidden).resolve(pageTitle: "Page", bridgeOverride: "Bridge"))
    }

    func testPagePolicyPriority() {
        let resolver = HybridWebTitleResolver(policy: .page(placeholder: "Loading"))
        XCTAssertEqual(resolver.resolve(pageTitle: nil), "Loading")
        XCTAssertEqual(resolver.resolve(pageTitle: "Page"), "Page")
        XCTAssertEqual(resolver.resolve(pageTitle: "Page", bridgeOverride: "Bridge"), "Bridge")
    }

    func testFixedThenPage() {
        let resolver = HybridWebTitleResolver(policy: .fixedThenPage("Details"))
        XCTAssertEqual(resolver.resolve(pageTitle: nil), "Details")
        XCTAssertEqual(resolver.resolve(pageTitle: "  "), "Details")
        XCTAssertEqual(resolver.resolve(pageTitle: " Page \n"), "Page")
    }

    func testPageWithoutPlaceholderAndWhitespaceTitles() {
        let resolver = HybridWebTitleResolver(policy: .page(placeholder: nil))
        XCTAssertNil(resolver.resolve(pageTitle: "\n\t", bridgeOverride: " "))
    }
}
