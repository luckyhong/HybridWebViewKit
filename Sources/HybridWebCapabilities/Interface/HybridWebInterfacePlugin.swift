import Foundation
import HybridWebCore
import HybridWebRuntime

/// `ui`: toasts, loading indicators and dialogs drawn by the app.
///
/// | Method | Parameters | Result |
/// |---|---|---|
/// | `ui.toast` | `{"message", "duration"?}` (seconds, 0.5–10, default 2) | `null` |
/// | `ui.showLoading` | `{"message"?}` | `null` |
/// | `ui.hideLoading` | — | `null` |
/// | `ui.alert` | `{"title"?, "message", "buttonTitle"?}` | `null` once dismissed |
/// | `ui.confirm` | `{"title"?, "message", "confirmTitle"?, "cancelTitle"?}` | `{"confirmed": Bool}` |
/// | `ui.actionSheet` | `{"title"?, "message"?, "options": [String], "cancelTitle"?}` | `{"index": Int \| null}` |
///
/// A loading indicator left by a page is hidden when the main frame navigates or the session closes.
@MainActor
public final class HybridWebInterfacePlugin: HybridWebBridgePlugin {
    public let namespace = "ui"
    /// Draws the UI. Without one, every method is unsupported.
    public weak var presenter: (any HybridWebInterfacePresenting)?
    private var isShowingLoading = false

    public init(presenter: (any HybridWebInterfacePresenting)?) {
        self.presenter = presenter
    }

    private struct ToastParams: Decodable {
        var message: String
        var duration: Double?
    }

    private struct LoadingParams: Decodable {
        var message: String?
    }

    private struct AlertParams: Decodable {
        var title: String?
        var message: String
        var buttonTitle: String?
    }

    private struct ConfirmParams: Decodable {
        var title: String?
        var message: String
        var confirmTitle: String?
        var cancelTitle: String?
    }

    private struct ActionSheetParams: Decodable {
        var title: String?
        var message: String?
        var options: [String]
        var cancelTitle: String?
    }

    private struct ConfirmResult: Encodable {
        var confirmed: Bool
    }

    private struct ActionSheetResult: Encodable {
        var index: Int?

        private enum CodingKeys: String, CodingKey {
            case index
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            // Always present, `null` when cancelled.
            try container.encode(index, forKey: .index)
        }
    }

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("toast") { [weak self] (params: ToastParams, _) in
                let presenter = try self.requirePresenter()
                let message = try HybridWebParameterRules.text(params.message, "message", maxLength: 200)
                let duration = try HybridWebParameterRules.number(params.duration, "duration", in: 0.5...10, default: 2)
                presenter.showToast(message, duration: duration)
                return HybridWebJSONValue.null
            },
            .typed("showLoading") { [weak self] (params: LoadingParams, _) in
                let presenter = try self.requirePresenter()
                let message = try HybridWebParameterRules.optionalText(params.message, "message", maxLength: 100)
                presenter.showLoading(message)
                self?.isShowingLoading = true
                return HybridWebJSONValue.null
            },
            .typed("hideLoading") { [weak self] _ in
                try self.requirePresenter().hideLoading()
                self?.isShowingLoading = false
                return HybridWebJSONValue.null
            },
            .typed("alert") { [weak self] (params: AlertParams, _) in
                let presenter = try self.requirePresenter()
                let title = try HybridWebParameterRules.optionalText(params.title, "title", maxLength: 64)
                let message = try HybridWebParameterRules.text(params.message, "message", maxLength: 1000)
                let buttonTitle = try HybridWebParameterRules.optionalText(
                    params.buttonTitle,
                    "buttonTitle",
                    maxLength: 16
                )
                await presenter.presentAlert(title: title, message: message, buttonTitle: buttonTitle)
                try Task.checkCancellation()
                return HybridWebJSONValue.null
            },
            .typed("confirm") { [weak self] (params: ConfirmParams, _) in
                let presenter = try self.requirePresenter()
                let title = try HybridWebParameterRules.optionalText(params.title, "title", maxLength: 64)
                let message = try HybridWebParameterRules.text(params.message, "message", maxLength: 1000)
                let confirmTitle = try HybridWebParameterRules.optionalText(
                    params.confirmTitle,
                    "confirmTitle",
                    maxLength: 16
                )
                let cancelTitle = try HybridWebParameterRules.optionalText(
                    params.cancelTitle,
                    "cancelTitle",
                    maxLength: 16
                )
                let confirmed = await presenter.presentConfirm(
                    title: title,
                    message: message,
                    confirmTitle: confirmTitle,
                    cancelTitle: cancelTitle
                )
                try Task.checkCancellation()
                return ConfirmResult(confirmed: confirmed)
            },
            .typed("actionSheet") { [weak self] (params: ActionSheetParams, _) in
                let presenter = try self.requirePresenter()
                guard (1...10).contains(params.options.count) else {
                    throw HybridWebBridgeError(.invalidParams, message: "Parameter 'options' needs 1–10 entries")
                }
                let options = try params.options.map { try HybridWebParameterRules.text($0, "options", maxLength: 32) }
                let title = try HybridWebParameterRules.optionalText(params.title, "title", maxLength: 64)
                let message = try HybridWebParameterRules.optionalText(params.message, "message", maxLength: 200)
                let cancelTitle = try HybridWebParameterRules.optionalText(
                    params.cancelTitle,
                    "cancelTitle",
                    maxLength: 16
                )
                let index = await presenter.presentActionSheet(
                    title: title,
                    message: message,
                    options: options,
                    cancelTitle: cancelTitle
                )
                try Task.checkCancellation()
                return ActionSheetResult(index: index)
            },
        ]
    }

    public func documentDidChange(in session: HybridWebSession) {
        hideLoadingLeftByPage()
    }

    public func didDetach(from session: HybridWebSession) {
        hideLoadingLeftByPage()
    }

    private func hideLoadingLeftByPage() {
        guard isShowingLoading else { return }
        isShowingLoading = false
        presenter?.hideLoading()
    }
}

extension Optional where Wrapped == HybridWebInterfacePlugin {
    /// The plugin's presenter, or `unsupported` when the plugin or its presenter is gone.
    @MainActor
    fileprivate func requirePresenter() throws(HybridWebBridgeError) -> any HybridWebInterfacePresenting {
        guard let presenter = self?.presenter else {
            throw HybridWebBridgeError(.unsupported, message: "No interface presenter")
        }
        return presenter
    }
}
