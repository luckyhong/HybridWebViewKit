import XCTest

/// Taps the buttons of the native dialogs that pages of the Standard Plugins demo ask for, and checks that
/// the page receives the tapped button's answer.
///
/// The package's own tests run without a host app, where UIKit never finishes presenting an alert, so only
/// these tests show real alerts and tap them.
@MainActor
final class DialogAnswerUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-DemoID", "standard-plugins"]
        app.launch()
    }

    override func tearDown() async throws {
        app.terminate()
        app = nil
    }

    func testConfirmAnswersTheTappedButton() throws {
        tapPageButton("Ask for confirmation")
        let alert = app.alerts["Delete Draft?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "the confirmation is shown")
        alert.buttons["Delete"].tap()
        expectConsole(toShow: #""confirmed": true"#)

        tapPageButton("Ask for confirmation")
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons["Keep"].tap()
        expectConsole(toShow: #""confirmed": false"#)
    }

    func testActionSheetAnswersTheTappedOption() throws {
        tapPageButton("Choose from an action sheet")
        let option = app.buttons["Oldest First"]
        XCTAssertTrue(option.waitForExistence(timeout: 10), "the action sheet is shown")
        option.tap()
        expectConsole(toShow: #""index": 1"#)
    }

    // MARK: - Helpers

    /// Taps the page's row whose label starts with `title`; rows also show the method name.
    private func tapPageButton(_ title: String) {
        let button = app.webViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20), "the page shows \(title)")
        button.tap()
    }

    /// Waits until the page's console shows `text`.
    private func expectConsole(toShow text: String) {
        let entry = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "the console shows \(text)")
    }
}
