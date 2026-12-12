import HybridWebCore
@testable import HybridWebDeviceCapabilities
import HybridWebTestSupport
import XCTest

/// Permission mapping and the device plugins with fake hardware.
@MainActor
final class HybridWebDeviceCapabilitiesTests: CapabilitiesTestCase {
    /// A bundle whose Info.plist has (or lacks) usage descriptions: the test bundle itself has none.
    private let bundleWithoutDescriptions = Bundle(for: HybridWebDeviceCapabilitiesTests.self)

    private func gate(
        status: HybridWebPermissionStatus,
        after request: HybridWebPermissionStatus = .denied,
        keys: [String] = [],
        requests: (() -> Void)? = nil
    ) -> HybridWebPermissionGate {
        HybridWebPermissionGate(
            usageDescriptionKeys: keys,
            bundle: bundleWithoutDescriptions,
            status: { status },
            request: {
                requests?()
                return request
            }
        )
    }

    private func authorize(_ gate: HybridWebPermissionGate) async -> HybridWebBridgeErrorCode? {
        do {
            try await gate.authorize()
            return nil
        } catch {
            return error.code
        }
    }

    func testPermissionStatesMapToErrorCodes() async {
        let authorized = await authorize(gate(status: .authorized))
        XCTAssertNil(authorized)
        let denied = await authorize(gate(status: .denied))
        XCTAssertEqual(denied, .permissionDenied)
        let restricted = await authorize(gate(status: .restricted))
        XCTAssertEqual(restricted, .permissionRestricted)
        let missing = await authorize(gate(status: .authorized, keys: ["NSCameraUsageDescription"]))
        XCTAssertEqual(missing, .missingUsageDescription, "Checked before anything else")
    }

    func testUndeterminedPermissionIsRequestedOnce() async {
        var requests = 0
        let granted = await authorize(gate(status: .notDetermined, after: .authorized) { requests += 1 })
        XCTAssertNil(granted)
        let refused = await authorize(gate(status: .notDetermined, after: .denied) { requests += 1 })
        XCTAssertEqual(refused, .permissionDenied)
        XCTAssertEqual(requests, 2)
        var noRequest = 0
        _ = await authorize(gate(status: .denied) { noRequest += 1 })
        XCTAssertEqual(noRequest, 0, "A decided permission is never asked again")
    }

    func testPluginsRefuseWithoutUsageDescriptions() async {
        let capturer = FakeCamera()
        let camera = HybridWebCameraPlugin(capturer: capturer, bundle: bundleWithoutDescriptions)
        let cameraCode = await errorCode(camera, "capture")
        XCTAssertEqual(cameraCode, .missingUsageDescription)
        let album = HybridWebAlbumPlugin(writer: FakePhotoLibrary(), bundle: bundleWithoutDescriptions)
        let albumCode = await errorCode(album, "saveImage", ["dataURL": .string(pngDataURL())])
        XCTAssertEqual(albumCode, .missingUsageDescription)
        let location = HybridWebLocationPlugin(provider: FakeLocationProvider(), bundle: bundleWithoutDescriptions)
        let locationCode = await errorCode(location, "getCurrent")
        XCTAssertEqual(locationCode, .missingUsageDescription)
    }

    // MARK: - camera

    func testCameraCapturesADownscaledImage() async throws {
        let camera = FakeCamera()
        camera.data = pngData(width: 3000, height: 2000)
        let plugin = HybridWebCameraPlugin(capturer: camera)
        plugin.permission = gate(status: .authorized)
        let result = try await value(plugin, "capture", ["maxDimension": 300])
        XCTAssertEqual(result["image"]?["width"], 300)
        XCTAssertEqual(result["image"]?["height"], 200)
        camera.data = nil
        let cancelled = try await value(plugin, "capture")
        XCTAssertEqual(cancelled, ["image": .null])
    }

    func testCameraIsUnsupportedWithoutHardware() async {
        let camera = FakeCamera()
        camera.isCameraAvailable = false
        let plugin = HybridWebCameraPlugin(capturer: camera)
        plugin.permission = gate(status: .authorized)
        let code = await errorCode(plugin, "capture")
        XCTAssertEqual(code, .unsupported)
        let working = FakeCamera()
        let denied = HybridWebCameraPlugin(capturer: working)
        denied.permission = gate(status: .denied)
        let deniedCode = await errorCode(denied, "capture")
        XCTAssertEqual(deniedCode, .permissionDenied)
    }

    // MARK: - album

    func testAlbumSavesOnlyImageDataURLs() async throws {
        let library = FakePhotoLibrary()
        let plugin = HybridWebAlbumPlugin(writer: library)
        plugin.permission = gate(status: .authorized)
        let saved = try await value(plugin, "saveImage", ["dataURL": .string(pngDataURL())])
        XCTAssertEqual(saved, ["saved": true])
        XCTAssertEqual(library.saved.count, 1)
        let rejected = [
            "https://example.com/a.png",
            "data:text/html;base64,PGgxPmhpPC9oMT4=",
            "data:image/png,rawtext",
            "data:image/png;base64,bm90IGFuIGltYWdl",
        ]
        for dataURL in rejected {
            let code = await errorCode(plugin, "saveImage", ["dataURL": .string(dataURL)])
            XCTAssertEqual(code, .invalidParams, dataURL)
        }
        XCTAssertEqual(library.saved.count, 1)
        library.fails = true
        let failure = await errorCode(plugin, "saveImage", ["dataURL": .string(pngDataURL())])
        XCTAssertEqual(failure, .internalError)
    }

    // MARK: - location

    func testLocationReturnsTheProvidersFix() async throws {
        let provider = FakeLocationProvider()
        let plugin = HybridWebLocationPlugin(provider: provider)
        plugin.permission = gate(status: .authorized)
        let fix = try await value(plugin, "getCurrent")
        XCTAssertEqual(fix["latitude"], 31.23)
        XCTAssertEqual(fix["altitude"], .null, "Unknown altitude is an explicit null")
        XCTAssertEqual(fix["isPrecise"], false)
        provider.error = HybridWebBridgeError(.permissionDenied)
        let denied = await errorCode(plugin, "getCurrent")
        XCTAssertEqual(denied, .permissionDenied)
        provider.error = URLError(.notConnectedToInternet)
        let other = await errorCode(plugin, "getCurrent")
        XCTAssertEqual(other, .internalError)
    }

    private func pngDataURL() -> String {
        "data:image/png;base64," + pngData(width: 4, height: 4).base64EncodedString()
    }
}

@MainActor
private final class FakeCamera: HybridWebCameraCapturing {
    var isCameraAvailable = true
    var data: Data?

    func captureImageData() async -> Data? {
        data
    }
}

@MainActor
private final class FakePhotoLibrary: HybridWebPhotoLibraryWriting {
    var saved: [Data] = []
    var fails = false

    func addImage(_ data: Data) async throws {
        if fails { throw CocoaError(.fileWriteNoPermission) }
        saved.append(data)
    }
}

@MainActor
private final class FakeLocationProvider: HybridWebLocationProviding {
    var error: (any Error)?

    func currentLocation() async throws -> HybridWebLocation {
        if let error { throw error }
        return HybridWebLocation(latitude: 31.23, longitude: 121.47, accuracy: 65, altitude: nil, timestamp: 0, isPrecise: false)
    }
}
