import AVFoundation
import Foundation
import HybridWebCapabilities
import HybridWebCore
import HybridWebRuntime

/// Takes a photo with the camera for a page.
@MainActor
public protocol HybridWebCameraCapturing: AnyObject {
    /// Whether this device has a usable camera.
    var isCameraAvailable: Bool { get }
    /// - Returns: The encoded photo, or `nil` when the user cancelled. Must dismiss its UI when the
    ///   calling task is cancelled. Called only after camera permission was granted.
    func captureImageData() async -> Data?
}

/// `camera.capture` → `{"image": {"dataURL", "width", "height"} | null}` (`null` when cancelled).
///
/// Parameters as `media.pickImages`: `{"maxDimension"?: 256–4096 (1280), "quality"?: 0.1–1 (0.8)}`.
/// Requires `NSCameraUsageDescription`. Unsupported without a camera (for example in the Simulator)
/// or without a capturer.
@MainActor
public final class HybridWebCameraPlugin: HybridWebBridgePlugin {
    public let namespace = "camera"
    /// Without a capturer, `capture` is unsupported.
    public weak var capturer: (any HybridWebCameraCapturing)?
    /// Largest result in bytes of data URL; keep it below the bridge's `maxMessageBytes`.
    public let maxResultBytes: Int
    var permission: HybridWebPermissionGate

    public init(capturer: (any HybridWebCameraCapturing)?, maxResultBytes: Int = 900_000, bundle: Bundle = .main) {
        self.capturer = capturer
        self.maxResultBytes = maxResultBytes
        permission = HybridWebPermissionGate(
            usageDescriptionKeys: ["NSCameraUsageDescription"],
            bundle: bundle,
            status: { HybridWebPermissionStatus(AVCaptureDevice.authorizationStatus(for: .video)) },
            request: {
                await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
            }
        )
    }

    private struct Params: Decodable {
        var maxDimension: Int?
        var quality: Double?
    }

    private struct Result: Encodable {
        var image: HybridWebMediaPlugin.Image?

        private enum CodingKeys: String, CodingKey {
            case image
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(image, forKey: .image)
        }
    }

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("capture") { [weak self] (params: Params, _) in
                guard let self, let capturer = self.capturer, capturer.isCameraAvailable else {
                    throw HybridWebBridgeError(.unsupported, message: "Camera is not available")
                }
                let maxDimension = try HybridWebParameterRules.integer(
                    params.maxDimension,
                    "maxDimension",
                    in: 256...4096,
                    default: 1280
                )
                let quality = try HybridWebParameterRules.number(params.quality, "quality", in: 0.1...1, default: 0.8)
                try await self.permission.authorize()
                try Task.checkCancellation()
                guard let data = await capturer.captureImageData() else { return Result(image: nil) }
                try Task.checkCancellation()
                let budget = self.maxResultBytes
                let images = try await Task.detached(priority: .userInitiated) {
                    try HybridWebMediaPlugin.encode(
                        [data],
                        maxDimension: maxDimension,
                        quality: quality,
                        budget: budget
                    )
                }.value
                return Result(image: images.first)
            },
        ]
    }
}

extension HybridWebPermissionStatus {
    init(_ status: AVAuthorizationStatus) {
        self = switch status {
        case .authorized: .authorized
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        @unknown default: .denied
        }
    }
}
