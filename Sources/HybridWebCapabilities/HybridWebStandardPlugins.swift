import Foundation
import HybridWebRuntime
import HybridWebUI
import UIKit

/// The built-in plugins of this module for one session, created together.
///
/// Plugins refer to their host services (presenters, sharer, picker, navigation bar) weakly, so the
/// host must keep those alive. This object does that for the system implementations installed by
/// ``useSystemUI(in:)``: keep it as long as the session, for example as a property of the view
/// controller that shows the page.
///
/// ```swift
/// let plugins = HybridWebStandardPlugins(store: HybridWebUserDefaultsStore())
/// let session = try HybridWebSession(configuration: configuration, plugins: plugins.all)
/// let controller = HybridWebViewController(session: session)
/// plugins.useSystemUI(in: controller)
/// ```
///
/// Not included: `scanner` needs an app-provided ``HybridWebCodeScanning`` (add
/// ``HybridWebScannerPlugin`` yourself), and the plugins of `HybridWebDeviceCapabilities` need
/// privacy usage descriptions. Which pages may call which namespaces is decided by the session's
/// bridge access rules, not by this list.
@MainActor
public final class HybridWebStandardPlugins {
    public let app: HybridWebAppPlugin
    public let navigation: HybridWebNavigationPlugin
    public let interface: HybridWebInterfacePlugin
    public let share: HybridWebSharePlugin
    public let clipboard: HybridWebClipboardPlugin
    public let haptics: HybridWebHapticsPlugin
    public let network: HybridWebNetworkPlugin
    public let storage: HybridWebStoragePlugin
    public let router: HybridWebRouterPlugin
    public let media: HybridWebMediaPlugin
    public let file: HybridWebFilePlugin

    /// System implementations installed by ``useSystemUI(in:)``, retained here because plugins hold them weakly.
    private var systemServices: [AnyObject] = []

    /// - Parameters:
    ///   - store: Backing store of `storage`.
    ///   - bundle: The bundle whose name and version `app.getInfo` reports.
    ///   - allowsClipboardReading: Whether pages may read the clipboard; off by default.
    public init(store: any HybridWebKeyValueStore, bundle: Bundle = .main, allowsClipboardReading: Bool = false) {
        app = HybridWebAppPlugin(bundle: bundle)
        navigation = HybridWebNavigationPlugin()
        interface = HybridWebInterfacePlugin(presenter: nil)
        share = HybridWebSharePlugin(sharer: nil)
        clipboard = HybridWebClipboardPlugin(allowsReading: allowsClipboardReading)
        haptics = HybridWebHapticsPlugin()
        network = HybridWebNetworkPlugin()
        storage = HybridWebStoragePlugin(store: store)
        router = HybridWebRouterPlugin()
        media = HybridWebMediaPlugin(picker: nil)
        file = HybridWebFilePlugin()
    }

    /// Every plugin, to pass to `HybridWebSession/init(configuration:plugins:)`.
    public var all: [any HybridWebBridgePlugin] {
        [app, navigation, interface, share, clipboard, haptics, network, storage, router, media, file]
    }

    /// Connects the plugins to `viewController` with the system implementations: UIKit toasts, loading
    /// and alerts, the share sheet and the photo picker. A controller that adopts
    /// ``HybridWebNavigationBarHosting`` also hosts page buttons and back interception, unless it is a
    /// `HybridWebViewController` with `managesNavigationItem` set to `false`: then `navigation.host` stays
    /// as it is, because the host owns the navigation bar.
    ///
    /// Replace any service afterwards by assigning the plugin's property, for example
    /// `plugins.interface.presenter = myPresenter` (keep your own implementation alive yourself).
    public func useSystemUI(in viewController: UIViewController) {
        let presenter = HybridWebSystemInterfacePresenter(viewController: viewController)
        let sharer = HybridWebSystemSharer(viewController: viewController)
        let picker = HybridWebSystemImagePicker(viewController: viewController)
        systemServices = [presenter, sharer, picker]
        interface.presenter = presenter
        share.sharer = sharer
        media.picker = picker
        if let controller = viewController as? HybridWebViewController, !controller.managesNavigationItem {
            return
        }
        if let host = viewController as? any HybridWebNavigationBarHosting {
            navigation.host = host
        }
    }
}
