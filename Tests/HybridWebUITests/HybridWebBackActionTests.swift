import HybridWebUI
import XCTest

final class HybridWebBackActionTests: XCTestCase {
    func testDecisionTable() {
        // (canGoBackInPage, intercepted, canPop, presented) -> action
        let table: [((Bool, Bool, Bool, Bool), HybridWebBackAction)] = [
            ((false, false, false, false), .none),
            ((false, false, false, true), .dismiss),
            ((false, false, true, false), .popViewController),
            ((false, false, true, true), .popViewController),
            ((true, false, false, false), .goBackInPage),
            ((true, false, true, true), .goBackInPage),
            ((false, true, false, false), .notifyPage),
            ((true, true, true, true), .notifyPage),
        ]
        for ((canGoBack, intercepted, canPop, presented), expected) in table {
            let action = HybridWebBackAction.resolve(
                canGoBackInPage: canGoBack,
                isInterceptedByPage: intercepted,
                canPop: canPop,
                isPresented: presented
            )
            XCTAssertEqual(action, expected, "\((canGoBack, intercepted, canPop, presented))")
        }
    }

    func testCloseIgnoresPageHistory() {
        XCTAssertEqual(HybridWebBackAction.resolveClose(canPop: true, isPresented: true), .popViewController)
        XCTAssertEqual(HybridWebBackAction.resolveClose(canPop: false, isPresented: true), .dismiss)
        XCTAssertEqual(HybridWebBackAction.resolveClose(canPop: false, isPresented: false), .none)
    }
}
