import Foundation
import HybridWebCore
import HybridWebRuntime
import UIKit

/// `app`: information about the app and its environment, and events when it changes.
///
/// | Member | Kind | Payload |
/// |---|---|---|
/// | `app.getInfo` | method | ``Info`` |
/// | `app.lifecycle` | event | `{"state": "active" \| "inactive" \| "background"}` |
/// | `app.visibility` | event | `{"visible": Bool}`: the web view is in a window and the app is active |
/// | `app.themeChanged` | event | `{"colorScheme": "light" \| "dark"}`: the scheme the page is shown in |
/// | `app.safeAreaChanged` | event | `{"top", "left", "bottom", "right"}` in points |
///
/// No device identifier is exposed. Create one instance per session: the plugin observes the session
/// it is attached to.
@MainActor
public final class HybridWebAppPlugin: NSObject, HybridWebBridgePlugin {
    /// The result of `app.getInfo`.
    public struct Info: Encodable, Equatable, Sendable {
        public var appName: String
        public var appVersion: String
        public var appBuild: String
        public var osName: String
        public var osVersion: String
        /// Preferred languages, most preferred first, for example `["zh-Hans-CN", "en-CN"]`.
        public var languages: [String]
        /// The scheme the page is shown in, `light` or `dark`; forced appearances report the forced scheme.
        public var colorScheme: String
        public var safeArea: SafeArea
        public var isVisible: Bool
    }

    /// Insets in points.
    public struct SafeArea: Encodable, Equatable, Sendable {
        public var top: Double
        public var left: Double
        public var bottom: Double
        public var right: Double

        init(_ insets: UIEdgeInsets) {
            top = Double(insets.top)
            left = Double(insets.left)
            bottom = Double(insets.bottom)
            right = Double(insets.right)
        }
    }

    public let namespace = "app"
    public let events = ["lifecycle", "visibility", "themeChanged", "safeAreaChanged"]

    private let bundle: Bundle
    private weak var session: HybridWebSession?
    private var probe: HybridWebEnvironmentProbe?
    private var lastVisibility: Bool?
    private var lastSafeArea: UIEdgeInsets?

    /// - Parameter bundle: The bundle whose name and version are reported.
    public init(bundle: Bundle = .main) {
        self.bundle = bundle
        super.init()
    }

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("getInfo") { [weak self] call in
                guard let self, let session = call.session else { throw HybridWebBridgeError(.cancelled) }
                return self.info(for: session)
            },
        ]
    }

    public func didAttach(to session: HybridWebSession) {
        self.session = session
        let probe = HybridWebEnvironmentProbe(frame: session.webView.bounds)
        probe.onChange = { [weak self] change in self?.probeDidChange(change) }
        session.webView.addSubview(probe)
        self.probe = probe
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(applicationStateDidChange),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(applicationStateDidChange),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(applicationStateDidChange),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
    }

    public func didDetach(from session: HybridWebSession) {
        NotificationCenter.default.removeObserver(self)
        probe?.removeFromSuperview()
        probe = nil
        self.session = nil
    }

    /// The current environment, as returned by `app.getInfo`.
    public func info(for session: HybridWebSession) -> Info {
        let device = UIDevice.current
        return Info(
            appName: string(for: "CFBundleDisplayName") ?? string(for: "CFBundleName") ?? "",
            appVersion: string(for: "CFBundleShortVersionString") ?? "",
            appBuild: string(for: "CFBundleVersion") ?? "",
            osName: device.systemName,
            osVersion: device.systemVersion,
            languages: Array(Locale.preferredLanguages.prefix(8)),
            colorScheme: (probe?.colorScheme ?? .light).rawValue,
            safeArea: SafeArea(session.webView.safeAreaInsets),
            isVisible: isVisible
        )
    }

    // MARK: - Events

    private var isVisible: Bool {
        session?.webView.window != nil && UIApplication.shared.applicationState == .active
    }

    @objc
    private func applicationStateDidChange() {
        let state = switch UIApplication.shared.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "inactive"
        }
        emit("lifecycle", ["state": .string(state)])
        reportVisibility()
    }

    private func probeDidChange(_ change: HybridWebEnvironmentProbe.Change) {
        switch change {
        case .attachedToWindow:
            reportVisibility()
        case .colorScheme(let scheme):
            emit("themeChanged", ["colorScheme": .string(scheme.rawValue)])
        case .safeArea(let insets):
            guard insets != lastSafeArea else { return }
            lastSafeArea = insets
            let area = SafeArea(insets)
            emit("safeAreaChanged", [
                "top": .number(area.top), "left": .number(area.left),
                "bottom": .number(area.bottom), "right": .number(area.right),
            ])
        }
    }

    private func reportVisibility() {
        let visible = isVisible
        guard visible != lastVisibility else { return }
        lastVisibility = visible
        emit("visibility", ["visible": .bool(visible)])
    }

    private func emit(_ name: String, _ data: HybridWebJSONValue) {
        session?.emit(HybridWebBridgeEvent(namespace: namespace, name: name, data: data))
    }

    private func string(for key: String) -> String? {
        bundle.object(forInfoDictionaryKey: key) as? String
    }
}
