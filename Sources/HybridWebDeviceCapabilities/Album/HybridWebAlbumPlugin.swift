import Foundation
import HybridWebCapabilities
import HybridWebCore
import HybridWebRuntime
import ImageIO
import Photos

/// Adds images to the photo library.
@MainActor
public protocol HybridWebPhotoLibraryWriting: AnyObject {
    /// Adds the encoded image as a new photo. Called only after add-only permission was granted.
    func addImage(_ data: Data) async throws
}

/// `album.saveImage {"dataURL": "data:image/png;base64,…"}` → `{"saved": true}`.
///
/// Only `data:` URLs of JPEG, PNG, GIF, HEIC or WebP images are accepted, so the plugin never fetches
/// a page-chosen URL. The size is bounded by the bridge's `maxMessageBytes`. Requires
/// `NSPhotoLibraryAddUsageDescription`; asks for add-only access, which cannot read the library.
@MainActor
public final class HybridWebAlbumPlugin: HybridWebBridgePlugin {
    public let namespace = "album"
    public var writer: any HybridWebPhotoLibraryWriting
    var permission: HybridWebPermissionGate

    public init(
        writer: any HybridWebPhotoLibraryWriting = HybridWebSystemPhotoLibraryWriter(),
        bundle: Bundle = .main
    ) {
        self.writer = writer
        permission = HybridWebPermissionGate(
            usageDescriptionKeys: ["NSPhotoLibraryAddUsageDescription"],
            bundle: bundle,
            status: { HybridWebPermissionStatus(PHPhotoLibrary.authorizationStatus(for: .addOnly)) },
            request: {
                HybridWebPermissionStatus(await PHPhotoLibrary.requestAuthorization(for: .addOnly))
            }
        )
    }

    private struct Params: Decodable {
        var dataURL: String
    }

    private struct Result: Encodable {
        var saved: Bool
    }

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("saveImage") { [weak self] (params: Params, _) in
                guard let self else { throw HybridWebBridgeError(.cancelled) }
                let data = try Self.imageData(fromDataURL: params.dataURL)
                try await self.permission.authorize()
                try Task.checkCancellation()
                do {
                    try await self.writer.addImage(data)
                } catch {
                    throw HybridWebBridgeError(.internalError, message: "The image could not be saved")
                }
                return Result(saved: true)
            },
        ]
    }

    /// Decodes a base64 `data:image/…` URL and checks that the bytes are an image ImageIO can read.
    static func imageData(fromDataURL string: String) throws(HybridWebBridgeError) -> Data {
        let allowedTypes = ["image/jpeg", "image/png", "image/gif", "image/heic", "image/webp"]
        guard
            string.hasPrefix("data:"),
            let comma = string.firstIndex(of: ","),
            case let header = string[string.index(string.startIndex, offsetBy: 5)..<comma].lowercased(),
            header.hasSuffix(";base64"),
            allowedTypes.contains(String(header.dropLast(";base64".count))),
            let data = Data(base64Encoded: String(string[string.index(after: comma)...])),
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            CGImageSourceGetCount(source) > 0
        else {
            throw HybridWebBridgeError(.invalidParams, message: "Parameter 'dataURL' must be a base64 image data URL")
        }
        return data
    }
}

/// Writes to the system photo library with `PHAssetCreationRequest`.
@MainActor
public final class HybridWebSystemPhotoLibraryWriter: HybridWebPhotoLibraryWriting {
    public init() {}

    public func addImage(_ data: Data) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
    }
}

extension HybridWebPermissionStatus {
    init(_ status: PHAuthorizationStatus) {
        self = switch status {
        case .authorized, .limited: .authorized
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        @unknown default: .denied
        }
    }
}
