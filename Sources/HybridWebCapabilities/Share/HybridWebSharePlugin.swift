import Foundation
import HybridWebCore
import HybridWebRuntime
import HybridWebUI
import UIKit

/// What a page asks to share.
public struct HybridWebShareContent: Sendable, Equatable {
    public var title: String?
    public var text: String?
    public var url: URL?

    public init(title: String? = nil, text: String? = nil, url: URL? = nil) {
        self.title = title
        self.text = text
        self.url = url
    }
}

/// Shares content on behalf of a page.
@MainActor
public protocol HybridWebSharing: AnyObject {
    /// - Returns: Whether the user completed sharing. Must dismiss its UI when the task is cancelled.
    func share(_ content: HybridWebShareContent) async -> Bool
}

/// `share.open`: `{"title"?, "text"?, "url"?}` with at least `text` or `url`; `url` must be http(s).
/// Result: `{"completed": Bool}`.
@MainActor
public final class HybridWebSharePlugin: HybridWebBridgePlugin {
    public let namespace = "share"
    /// Without a sharer, `share.open` is unsupported.
    public weak var sharer: (any HybridWebSharing)?

    public init(sharer: (any HybridWebSharing)?) {
        self.sharer = sharer
    }

    private struct Params: Decodable {
        var title: String?
        var text: String?
        var url: String?
    }

    private struct Result: Encodable {
        var completed: Bool
    }

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("open") { [weak self] (params: Params, _) in
                guard let sharer = self?.sharer else {
                    throw HybridWebBridgeError(.unsupported, message: "Sharing is not available")
                }
                let content = HybridWebShareContent(
                    title: try HybridWebParameterRules.optionalText(params.title, "title", maxLength: 100),
                    text: try HybridWebParameterRules.optionalText(params.text, "text", maxLength: 2000),
                    url: try params.url.map { try HybridWebParameterRules.webURL($0, "url") }
                )
                guard content.text != nil || content.url != nil else {
                    throw HybridWebBridgeError(.invalidParams, message: "Share needs 'text' or 'url'")
                }
                let completed = await sharer.share(content)
                try Task.checkCancellation()
                return Result(completed: completed)
            },
        ]
    }
}

/// Shares with `UIActivityViewController`.
@MainActor
public final class HybridWebSystemSharer: HybridWebSharing {
    public weak var viewController: UIViewController?

    public init(viewController: UIViewController?) {
        self.viewController = viewController
    }

    public func share(_ content: HybridWebShareContent) async -> Bool {
        guard let presenter = viewController, let view = presenter.viewIfLoaded, view.window != nil else {
            return false
        }
        var items: [Any] = []
        if let text = content.text { items.append(HybridWebShareItem(text, subject: content.title)) }
        if let url = content.url { items.append(HybridWebShareItem(url, subject: content.title)) }
        let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        let handle = HybridWebPresentedHandle(activity)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                var answered = false
                let finish: @MainActor (Bool) -> Void = { completed in
                    // The handler may run more than once (for example after a share extension), and a
                    // programmatic dismissal never calls it; answer exactly once either way.
                    guard !answered else { return }
                    answered = true
                    continuation.resume(returning: completed)
                }
                activity.completionWithItemsHandler = { _, completed, _, _ in
                    MainActor.assumeIsolated { finish(completed) }
                }
                handle.onDismiss = { finish(false) }
                HybridWebAlertPresentation.topmost(from: presenter).present(activity, animated: true)
            }
        } onCancel: {
            Task { @MainActor in handle.dismiss() }
        }
    }
}

/// A shared item that also provides the page's title as subject, for example for Mail.
private final class HybridWebShareItem: NSObject, UIActivityItemSource {
    private let item: Any
    private let subject: String?

    init(_ item: Any, subject: String?) {
        self.item = item
        self.subject = subject
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        item
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        item
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        subjectForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        subject ?? ""
    }
}

/// Dismisses a presented controller from a cancellation handler.
@MainActor
package final class HybridWebPresentedHandle {
    private weak var controller: UIViewController?
    /// Called after ``dismiss()`` dismissed the controller (or found it already gone).
    package var onDismiss: (@MainActor () -> Void)?

    package init(_ controller: UIViewController) {
        self.controller = controller
    }

    package func dismiss() {
        let onDismiss = onDismiss
        self.onDismiss = nil
        guard let controller, controller.presentingViewController != nil else {
            onDismiss?()
            return
        }
        controller.dismiss(animated: true) { onDismiss?() }
    }
}
