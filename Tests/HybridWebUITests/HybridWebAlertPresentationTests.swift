import HybridWebTestSupport
@testable import HybridWebUI
import XCTest

/// Checks how ``HybridWebAlertPresentation`` settles on an answer.
///
/// Without a host app, UIKit starts modal presentations but never finishes them, so these tests cannot tap
/// a button of an alert on screen. They replay what UIKit does when a button is tapped instead: it ends the
/// alert's disappearance (`viewDidDisappear`) and then, in the same turn of the main queue, calls the
/// tapped action's handler. The Example app's UI tests tap real buttons.
@MainActor
final class HybridWebAlertPresentationTests: XCTestCase {
    private var window: UIWindow!
    private var presenter: UIViewController!

    override func setUp() async throws {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        presenter = UIViewController()
        window.rootViewController = presenter
        window.isHidden = false
    }

    override func tearDown() async throws {
        window.rootViewController = nil
        window.isHidden = true
        window = nil
        presenter = nil
    }

    func testTappedButtonAnswersEvenThoughTheAlertDisappearsFirst() async throws {
        let dialog = try await present(defaultAnswer: false)

        dialog.disappear()
        dialog.answer(true)

        let answer = await dialog.result
        XCTAssertTrue(answer, "the tapped button's answer, not the default")
    }

    func testTappedActionSheetOptionAnswersEvenThoughTheSheetDisappearsFirst() async throws {
        let dialog = try await present(style: .actionSheet, defaultAnswer: Int?.none)

        dialog.disappear()
        dialog.answer(1)

        let answer = await dialog.result
        XCTAssertEqual(answer, 1)
    }

    func testAlertThatDisappearsWithoutAnAnswerAnswersTheDefault() async throws {
        let dialog = try await present(defaultAnswer: "default")

        dialog.disappear()

        let answer = await dialog.result
        XCTAssertEqual(answer, "default")
    }

    func testOnlyTheFirstAnswerCounts() async throws {
        let dialog = try await present(defaultAnswer: 0)

        dialog.answer(1)
        dialog.answer(2)
        dialog.disappear()

        let answer = await dialog.result
        XCTAssertEqual(answer, 1)
    }

    // MARK: - Helpers

    /// Presents an alert from the visible presenter and waits until its buttons are built.
    private func present<Answer: Sendable>(
        style: UIAlertController.Style = .alert,
        defaultAnswer: Answer
    ) async throws -> PresentedDialog<Answer> {
        let built = BuiltDialog<Answer>()
        let presenter = presenter
        let task = Task { @MainActor in
            await HybridWebAlertPresentation.present(
                from: presenter,
                title: "Title",
                message: "Message",
                style: style,
                defaultAnswer: defaultAnswer
            ) { alert, finish in
                built.alert = alert
                built.finish = finish
            }
        }
        let deadline = Date().addingTimeInterval(5 * TestTimeouts.scale)
        while built.alert == nil {
            guard Date() < deadline else {
                task.cancel()
                XCTFail("Timed out waiting for the alert to be built")
                throw CancellationError()
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let alert = try XCTUnwrap(built.alert)
        let finish = try XCTUnwrap(built.finish)
        return PresentedDialog(alert: alert, finish: finish, task: task)
    }
}

/// What the `build` closure of ``HybridWebAlertPresentation/present(from:title:message:style:defaultAnswer:build:)``
/// was given.
@MainActor
private final class BuiltDialog<Answer: Sendable> {
    var alert: UIAlertController?
    var finish: (@MainActor (Answer) -> Void)?
}

@MainActor
private struct PresentedDialog<Answer: Sendable> {
    let alert: UIAlertController
    let finish: @MainActor (Answer) -> Void
    let task: Task<Answer, Never>

    /// The answer the presentation settled on.
    var result: Answer {
        get async { await task.value }
    }

    /// Ends the alert's appearance on screen, as UIKit does when the alert is dismissed.
    func disappear() {
        alert.beginAppearanceTransition(false, animated: false)
        alert.endAppearanceTransition()
    }

    /// Calls what a button's handler calls.
    func answer(_ value: Answer) {
        finish(value)
    }
}
