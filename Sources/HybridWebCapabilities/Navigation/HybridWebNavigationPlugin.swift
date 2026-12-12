import Foundation
import HybridWebCore
import HybridWebRuntime

/// A navigation bar button defined by the page.
public struct HybridWebNavigationButton: Sendable, Equatable, Decodable {
    /// Identifies the button in `navigation.buttonTapped`; 1–32 ASCII letters, digits, `_` or `-`.
    public var id: String
    /// The visible title. At least one of `title` and `systemImage` is required.
    public var title: String?
    /// An SF Symbols name, for example `square.and.arrow.up`.
    public var systemImage: String?

    public init(id: String, title: String? = nil, systemImage: String? = nil) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
    }
}

/// The container that shows a page's navigation bar: page-defined buttons and back interception.
@MainActor
public protocol HybridWebNavigationBarHosting: AnyObject {
    /// Replaces the page-defined buttons; an empty list removes them. `onTap` receives the button id.
    func setPageButtons(_ buttons: [HybridWebNavigationButton], onTap: @escaping @MainActor (String) -> Void)
    /// Installs the handler called instead of going back, or removes it with `nil`.
    func setBackInterception(_ handler: (@MainActor () -> Void)?)
}

/// `navigation`: title, buttons, back interception and closing.
///
/// | Member | Kind | Payload |
/// |---|---|---|
/// | `navigation.setTitle` | method | `{"title": String \| null}`; `null` returns to the configured title policy |
/// | `navigation.setButtons` | method | `{"buttons": [{"id", "title"?, "systemImage"?}]}`, at most 2 |
/// | `navigation.setBackInterception` | method | `{"enabled": Bool}` |
/// | `navigation.close` | method | closes the page like `window.close()` |
/// | `navigation.buttonTapped` | event | `{"id": String}` |
/// | `navigation.backRequested` | event | sent instead of going back while interception is enabled |
///
/// Buttons and interception belong to the document that set them and are removed when the main
/// frame navigates. Create one instance per session.
@MainActor
public final class HybridWebNavigationPlugin: HybridWebBridgePlugin {
    /// Most buttons a page may add.
    public static let maxButtons = 2

    public let namespace = "navigation"
    public let events = ["buttonTapped", "backRequested"]
    /// Shows buttons and intercepts back. Without one, `setButtons` and `setBackInterception` are unsupported.
    public weak var host: (any HybridWebNavigationBarHosting)?

    private weak var session: HybridWebSession?

    public init(host: (any HybridWebNavigationBarHosting)? = nil) {
        self.host = host
    }

    private struct TitleParams: Decodable {
        var title: String?
    }

    private struct ButtonsParams: Decodable {
        var buttons: [HybridWebNavigationButton]
    }

    private struct InterceptionParams: Decodable {
        var enabled: Bool
    }

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("setTitle") { (params: TitleParams, call) in
                let title = try HybridWebParameterRules.optionalText(params.title, "title", maxLength: 64)
                call.session?.setPageTitleOverride(title)
                return HybridWebJSONValue.null
            },
            .typed("setButtons") { [weak self] (params: ButtonsParams, _) in
                try self?.setButtons(params.buttons)
                return HybridWebJSONValue.null
            },
            .typed("setBackInterception") { [weak self] (params: InterceptionParams, _) in
                try self?.setBackInterception(params.enabled)
                return HybridWebJSONValue.null
            },
            .typed("close") { call in
                call.session?.requestClose()
                return HybridWebJSONValue.null
            },
        ]
    }

    public func didAttach(to session: HybridWebSession) {
        self.session = session
    }

    public func documentDidChange(in session: HybridWebSession) {
        host?.setPageButtons([]) { _ in }
        host?.setBackInterception(nil)
    }

    public func didDetach(from session: HybridWebSession) {
        documentDidChange(in: session)
        self.session = nil
    }

    private func requireHost() throws(HybridWebBridgeError) -> any HybridWebNavigationBarHosting {
        guard let host else { throw HybridWebBridgeError(.unsupported, message: "No navigation bar") }
        return host
    }

    private func setButtons(_ buttons: [HybridWebNavigationButton]) throws(HybridWebBridgeError) {
        let host = try requireHost()
        guard buttons.count <= Self.maxButtons else {
            throw HybridWebBridgeError(.invalidParams, message: "At most \(Self.maxButtons) buttons")
        }
        var seen: Set<String> = []
        for button in buttons {
            guard HybridWebBridgeNames.isValidMessageID(button.id),
                  button.id.count <= 32,
                  seen.insert(button.id).inserted else {
                let rule = "Button ids must be unique, 1–32 letters, digits, '_' or '-'"
                throw HybridWebBridgeError(.invalidParams, message: rule)
            }
            _ = try HybridWebParameterRules.optionalText(button.title, "title", maxLength: 16)
            _ = try HybridWebParameterRules.optionalText(button.systemImage, "systemImage", maxLength: 64)
            guard button.title != nil || button.systemImage != nil else {
                throw HybridWebBridgeError(.invalidParams, message: "A button needs a title or a systemImage")
            }
        }
        host.setPageButtons(buttons) { [weak self] id in
            self?.emit("buttonTapped", ["id": .string(id)])
        }
    }

    private func setBackInterception(_ enabled: Bool) throws(HybridWebBridgeError) {
        let host = try requireHost()
        guard enabled else {
            host.setBackInterception(nil)
            return
        }
        host.setBackInterception { [weak self] in
            self?.emit("backRequested", .null)
        }
    }

    private func emit(_ name: String, _ data: HybridWebJSONValue) {
        session?.emit(HybridWebBridgeEvent(namespace: namespace, name: name, data: data))
    }
}
