import HybridWebCore
import HybridWebRuntime
@testable import HybridWebUI
import XCTest

@MainActor
final class HybridWebUIPartsTests: XCTestCase {
    func testLocalizedStringsComeFromBundle() {
        let keys = ["button.ok", "button.retry", "toolbar.back", "error.offline", "error.hint"]
        for key in keys {
            XCTAssertNotEqual(HybridWebUIStrings.string(key), key, key)
        }
        XCTAssertTrue(HybridWebUIStrings.message(for: .httpStatus(503, url: nil)).contains("503"))
    }

    func testHostCanOverrideStrings() {
        HybridWebUIStrings.override = { $0 == "button.retry" ? "Again" : nil }
        defer { HybridWebUIStrings.override = nil }
        XCTAssertEqual(HybridWebUIStrings.retry, "Again")
        XCTAssertNotEqual(HybridWebUIStrings.ok, "Again")
    }

    func testFailureViewRetryVisibility() {
        let view = HybridWebPageStateView()
        view.show(HybridWebError(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)))
        XCTAssertTrue(view.isRetryVisible)
        view.show(HybridWebError.blockedByPolicy(url: nil))
        XCTAssertFalse(view.isRetryVisible)
        XCTAssertEqual(view.displayedTitle, HybridWebUIStrings.string("error.blockedByPolicy"))
    }

    func testProgressBar() {
        let bar = HybridWebProgressBar(frame: CGRect(x: 0, y: 0, width: 100, height: 2))
        bar.setProgress(0.5, isLoading: true, animated: false)
        XCTAssertEqual(bar.alpha, 1)
        XCTAssertEqual(bar.displayedProgress, 0.5)
        bar.setProgress(1, isLoading: false, animated: false)
        XCTAssertEqual(bar.alpha, 0)
        XCTAssertEqual(bar.intrinsicContentSize.height, 2)
    }

    func testDialogPresenterWithoutVisibleControllerAnswersDefaults() async {
        let presenter = HybridWebSystemDialogPresenter(presentingViewController: UIViewController())
        await presenter.presentAlert(message: "a", from: nil)
        let confirmed = await presenter.presentConfirm(message: "b", from: nil)
        let prompted = await presenter.presentPrompt(message: "c", defaultText: "d", from: nil)
        XCTAssertFalse(confirmed)
        XCTAssertNil(prompted)
    }

    func testDownloadFileNames() throws {
        XCTAssertEqual(HybridWebFilePreviewDownloadHandler.sanitized("../../etc/passwd"), "passwd")
        XCTAssertEqual(HybridWebFilePreviewDownloadHandler.sanitized(".hidden"), "hidden")
        XCTAssertEqual(HybridWebFilePreviewDownloadHandler.sanitized(""), "download")
        XCTAssertEqual(HybridWebFilePreviewDownloadHandler.sanitized("a:b.pdf"), "a_b.pdf")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = HybridWebFilePreviewDownloadHandler.uniqueURL(for: "a.pdf", in: directory)
        XCTAssertEqual(first.lastPathComponent, "a.pdf")
        FileManager.default.createFile(atPath: first.path, contents: Data())
        XCTAssertEqual(HybridWebFilePreviewDownloadHandler.uniqueURL(for: "a.pdf", in: directory).lastPathComponent, "a-2.pdf")
    }
}
