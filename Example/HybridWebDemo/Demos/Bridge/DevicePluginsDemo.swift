import HybridWebDeviceCapabilities
import HybridWebViewKit
import UIKit

extension Demo {
    /// The plugins of `HybridWebDeviceCapabilities`, which need privacy usage descriptions.
    static let devicePlugins = Demo(
        id: "device-plugins",
        category: .bridge,
        title: "Device Plugins",
        summary: "Camera, photo library and location, with permission handling",
        symbolName: "camera",
        tint: .teal,
        overview: """
        HybridWebDeviceCapabilities adds plugins for the camera, saving to the photo library and the \
        current location. They ask for permission when a page first uses them and report a denied or \
        missing permission with a stable error code. The app's Info.plist must contain the matching \
        usage descriptions.
        """,
        steps: [
            "Save the generated badge to Photos and allow add-only access.",
            "Get the current location (in the Simulator, choose a location under Features › Location).",
            "Take a photo on a device; the Simulator has no camera and reports unsupported.",
            "Deny a permission in Settings and try again to see the permission error code.",
        ],
        apis: [
            "HybridWebCameraPlugin + HybridWebSystemCamera",
            "HybridWebAlbumPlugin",
            "HybridWebLocationPlugin",
            "NSCameraUsageDescription",
            "NSPhotoLibraryAddUsageDescription",
            "NSLocationWhenInUseUsageDescription",
        ],
        sourceFile: "Demos/Bridge/DevicePluginsDemo.swift",
        article: .writingPlugins,
        makeViewController: DevicePluginsDemo.make
    )
}

enum DevicePluginsDemo {
    @MainActor
    static func make(context: DemoContext) throws -> UIViewController {
        let virtualHost = try DemoWebContent.virtualHost(scheme: "demo-device", host: "device", page: "device.html")
        guard let origin = virtualHost.origin else { throw DemoError.missingResource("device.html") }
        // Location is personal data: grant these namespaces only to origins that need them.
        let bridge = HybridWebBridgeConfiguration(accessRules: [
            HybridWebBridgeAccessRule(origin: .exact(origin), methods: .namespaces(["camera", "album", "location"])),
        ])
        var configuration = HybridWebSessionConfiguration(
            mode: .hybrid(bridge),
            content: .virtualHost(virtualHost, path: "/index.html"),
            title: .fixed("Device Plugins")
        )
        configuration.applyDemoDefaults(eventSink: context.eventSink(for: .devicePlugins))
        configuration.debug.tracesBridgeMessages = true

        let camera = HybridWebSystemCamera(viewController: nil)
        let plugins: [any HybridWebBridgePlugin] = [
            HybridWebCameraPlugin(capturer: camera),
            HybridWebAlbumPlugin(),
            HybridWebLocationPlugin(),
        ]
        let session = try HybridWebSession(configuration: configuration, plugins: plugins)
        let controller = HybridWebViewController(session: session)
        camera.viewController = controller
        DemoChrome.install(on: controller, demo: .devicePlugins, context: context)
        // The camera plugin holds its capturer weakly.
        context.keepAlive([camera], whileOpen: session)
        return controller
    }
}
