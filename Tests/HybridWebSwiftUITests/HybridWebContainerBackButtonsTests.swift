@testable import HybridWebSwiftUI
import XCTest

final class HybridWebContainerBackButtonsTests: XCTestCase {
    private struct Row {
        var canGoBackInPage: Bool
        var isInterceptedByPage: Bool
        var isPresented: Bool
        var expected: HybridWebContainerBackButtons
    }

    func testBackButtonsTable() {
        func buttons(_ back: Bool, _ close: Bool, _ hides: Bool) -> HybridWebContainerBackButtons {
            HybridWebContainerBackButtons(showsBack: back, showsClose: close, hidesSystemBackButton: hides)
        }
        let rows = [
            Row(canGoBackInPage: false, isInterceptedByPage: false, isPresented: false, expected: buttons(false, false, false)),
            Row(canGoBackInPage: false, isInterceptedByPage: false, isPresented: true, expected: buttons(false, false, false)),
            Row(canGoBackInPage: true, isInterceptedByPage: false, isPresented: false, expected: buttons(true, false, true)),
            Row(canGoBackInPage: true, isInterceptedByPage: false, isPresented: true, expected: buttons(true, true, true)),
            Row(canGoBackInPage: false, isInterceptedByPage: true, isPresented: false, expected: buttons(true, false, true)),
            Row(canGoBackInPage: false, isInterceptedByPage: true, isPresented: true, expected: buttons(true, true, true)),
            Row(canGoBackInPage: true, isInterceptedByPage: true, isPresented: false, expected: buttons(true, false, true)),
            Row(canGoBackInPage: true, isInterceptedByPage: true, isPresented: true, expected: buttons(true, true, true)),
        ]
        for row in rows {
            let result = HybridWebContainerBackButtons.resolve(
                canGoBackInPage: row.canGoBackInPage,
                isInterceptedByPage: row.isInterceptedByPage,
                isPresented: row.isPresented
            )
            XCTAssertEqual(
                result,
                row.expected,
                "canGoBack=\(row.canGoBackInPage) intercepted=\(row.isInterceptedByPage) presented=\(row.isPresented)"
            )
        }
    }
}
