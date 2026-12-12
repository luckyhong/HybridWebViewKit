import Foundation
import HybridWebCapabilities
import HybridWebCore
import HybridWebRuntime
import HybridWebTestSupport

/// Records interface requests and answers dialogs with preset values, or waits until cancelled.
@MainActor
final class FakeInterfacePresenter: HybridWebInterfacePresenting {
    var toasts: [(String, TimeInterval)] = []
    var loadingMessages: [String?] = []
    var hideLoadingCount = 0
    var confirmAnswer = true
    var actionSheetAnswer: Int?
    /// When set, dialogs wait until the calling task is cancelled and then signal here.
    var waitsUntilCancelled = false
    let dialogCancelled = TestSignal<Void>()
    let dialogShown = TestSignal<Void>()

    func showToast(_ message: String, duration: TimeInterval) {
        toasts.append((message, duration))
    }

    func showLoading(_ message: String?) {
        loadingMessages.append(message)
    }

    func hideLoading() {
        hideLoadingCount += 1
    }

    func presentAlert(title: String?, message: String, buttonTitle: String?) async {
        await waitIfNeeded()
    }

    func presentConfirm(title: String?, message: String, confirmTitle: String?, cancelTitle: String?) async -> Bool {
        await waitIfNeeded()
        return confirmAnswer
    }

    func presentActionSheet(title: String?, message: String?, options: [String], cancelTitle: String?) async -> Int? {
        await waitIfNeeded()
        return actionSheetAnswer
    }

    private func waitIfNeeded() async {
        dialogShown.send()
        guard waitsUntilCancelled else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        dialogCancelled.send()
    }
}

@MainActor
final class FakeNavigationBarHost: HybridWebNavigationBarHosting {
    var buttons: [HybridWebNavigationButton] = []
    var onTap: ((String) -> Void)?
    var backInterception: (@MainActor () -> Void)?

    func setPageButtons(_ buttons: [HybridWebNavigationButton], onTap: @escaping @MainActor (String) -> Void) {
        self.buttons = buttons
        self.onTap = onTap
    }

    func setBackInterception(_ handler: (@MainActor () -> Void)?) {
        backInterception = handler
    }
}

@MainActor
final class FakeSharer: HybridWebSharing {
    var shared: [HybridWebShareContent] = []
    var completes = true

    func share(_ content: HybridWebShareContent) async -> Bool {
        shared.append(content)
        return completes
    }
}

@MainActor
final class FakeImagePicker: HybridWebImagePicking {
    var images: [Data] = []
    var requestedCounts: [Int] = []

    func pickImageData(maxCount: Int) async -> [Data] {
        requestedCounts.append(maxCount)
        return Array(images.prefix(maxCount))
    }
}

@MainActor
final class FakeScanner: HybridWebCodeScanning {
    var text: String?
    var error: HybridWebBridgeError?

    func scanCode() async throws -> String? {
        if let error { throw error }
        return text
    }
}

@MainActor
final class FakeRouteHandler: HybridWebRouteHandling {
    var routed: [URL] = []
    var handles = true

    func route(_ url: URL, from session: HybridWebSession) -> Bool {
        routed.append(url)
        return handles
    }
}
