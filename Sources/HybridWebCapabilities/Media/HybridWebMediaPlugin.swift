import Foundation
import HybridWebCore
import HybridWebRuntime
import ImageIO
import UIKit

/// `media.pickImages`: lets the user choose images and returns them downscaled as JPEG data URLs.
///
/// Parameters: `{"maxCount"?: 1–9 (1), "maxDimension"?: 256–4096 (1280), "quality"?: 0.1–1 (0.8)}`.
/// Result: `{"images": [{"dataURL", "width", "height"}]}`, empty when the user cancelled.
///
/// Images travel inside the bridge message, so their total size is bounded by ``maxResultBytes``:
/// the plugin lowers the JPEG quality step by step and fails with `payload_too_large` when even the
/// lowest quality does not fit. Keep ``maxResultBytes`` below the bridge's `maxMessageBytes`.
@MainActor
public final class HybridWebMediaPlugin: HybridWebBridgePlugin {
    public let namespace = "media"
    /// Without a picker, `pickImages` is unsupported.
    public weak var picker: (any HybridWebImagePicking)?
    public let maxResultBytes: Int

    public init(picker: (any HybridWebImagePicking)?, maxResultBytes: Int = 900_000) {
        self.picker = picker
        self.maxResultBytes = maxResultBytes
    }

    private struct Params: Decodable {
        var maxCount: Int?
        var maxDimension: Int?
        var quality: Double?
    }

    /// One returned image.
    public struct Image: Encodable, Equatable, Sendable {
        public var dataURL: String
        public var width: Int
        public var height: Int

        package init(dataURL: String, width: Int, height: Int) {
            self.dataURL = dataURL
            self.width = width
            self.height = height
        }
    }

    private struct Result: Encodable {
        var images: [Image]
    }

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("pickImages") { [weak self] (params: Params, _) in
                guard let self, let picker = self.picker else {
                    throw HybridWebBridgeError(.unsupported, message: "Image picking is not available")
                }
                let maxCount = try HybridWebParameterRules.integer(params.maxCount, "maxCount", in: 1...9, default: 1)
                let maxDimension = try HybridWebParameterRules.integer(
                    params.maxDimension,
                    "maxDimension",
                    in: 256...4096,
                    default: 1280
                )
                let quality = try HybridWebParameterRules.number(params.quality, "quality", in: 0.1...1, default: 0.8)
                let chosen = await picker.pickImageData(maxCount: maxCount)
                try Task.checkCancellation()
                let budget = self.maxResultBytes
                let images = try await Task.detached(priority: .userInitiated) {
                    try Self.encode(chosen, maxDimension: maxDimension, quality: quality, budget: budget)
                }.value
                return Result(images: images)
            },
        ]
    }

    /// Downscales and encodes images within `budget` bytes of data URLs, lowering quality when needed.
    package nonisolated static func encode(
        _ sources: [Data],
        maxDimension: Int,
        quality: Double,
        budget: Int
    ) throws -> [Image] {
        let thumbnails = sources.compactMap { thumbnail(from: $0, maxDimension: maxDimension) }
        var currentQuality = quality
        while true {
            let images = thumbnails.compactMap { image -> Image? in
                guard let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: currentQuality) else {
                    return nil
                }
                return Image(
                    dataURL: "data:image/jpeg;base64," + jpeg.base64EncodedString(),
                    width: image.width,
                    height: image.height
                )
            }
            if images.reduce(0, { $0 + $1.dataURL.utf8.count }) <= budget {
                return images
            }
            guard currentQuality > 0.3 else {
                let hint = "Images too large; lower maxCount or maxDimension"
                throw HybridWebBridgeError(.payloadTooLarge, message: hint)
            }
            currentQuality = max(0.3, currentQuality * 0.7)
        }
    }

    /// Decodes at most `maxDimension` pixels on the longer side, applying the EXIF orientation.
    package nonisolated static func thumbnail(from data: Data, maxDimension: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
