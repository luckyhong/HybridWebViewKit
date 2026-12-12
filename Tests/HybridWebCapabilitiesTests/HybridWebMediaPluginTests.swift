@testable import HybridWebCapabilities
import HybridWebCore
import UIKit
import XCTest

@MainActor
final class HybridWebMediaPluginTests: CapabilitiesTestCase {
    func testPickedImagesAreDownscaledJPEGDataURLs() async throws {
        let picker = FakeImagePicker()
        picker.images = [pngData(width: 2000, height: 1000), pngData(width: 100, height: 300)]
        let plugin = HybridWebMediaPlugin(picker: picker)
        let result = try await value(plugin, "pickImages", ["maxCount": 2, "maxDimension": 500])
        XCTAssertEqual(picker.requestedCounts, [2])
        guard case .array(let images)? = result["images"] else { return XCTFail("Expected images") }
        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(images[0]["width"], 500)
        XCTAssertEqual(images[0]["height"], 250)
        XCTAssertEqual(images[1]["width"], 100, "Small images keep their size")
        let dataURL = try XCTUnwrap(images[0]["dataURL"]?.stringValue)
        XCTAssertTrue(dataURL.hasPrefix("data:image/jpeg;base64,"))
        let decoded = try XCTUnwrap(Data(base64Encoded: String(dataURL.dropFirst("data:image/jpeg;base64,".count))))
        XCTAssertNotNil(UIImage(data: decoded))
    }

    func testCancelledPickingReturnsNoImages() async throws {
        let picker = FakeImagePicker()
        let plugin = HybridWebMediaPlugin(picker: picker)
        let result = try await value(plugin, "pickImages")
        XCTAssertEqual(result, ["images": []])
    }

    func testParametersAndAvailability() async {
        let picker = FakeImagePicker()
        let plugin = HybridWebMediaPlugin(picker: picker)
        for params: HybridWebJSONValue in [["maxCount": 10], ["maxDimension": 100], ["quality": 2]] {
            let code = await errorCode(plugin, "pickImages", params)
            XCTAssertEqual(code, .invalidParams, "\(params)")
        }
        let unsupported = await errorCode(HybridWebMediaPlugin(picker: nil), "pickImages")
        XCTAssertEqual(unsupported, .unsupported)
        plugin.picker = nil
        let released = await errorCode(plugin, "pickImages")
        XCTAssertEqual(released, .unsupported, "The picker is held weakly")
    }

    func testEncodingLowersQualityToFitTheBudgetOrFails() throws {
        let photo = noisyPNG(width: 600, height: 600)
        let generous = try HybridWebMediaPlugin.encode([photo], maxDimension: 600, quality: 1, budget: 10_000_000)
        let full = try XCTUnwrap(generous.first?.dataURL.utf8.count)
        let squeezed = try HybridWebMediaPlugin.encode([photo], maxDimension: 600, quality: 1, budget: full - 1)
        XCTAssertLessThan(try XCTUnwrap(squeezed.first?.dataURL.utf8.count), full)
        XCTAssertThrowsError(try HybridWebMediaPlugin.encode([photo], maxDimension: 600, quality: 1, budget: 100)) { error in
            XCTAssertEqual((error as? HybridWebBridgeError)?.code, .payloadTooLarge)
        }
        XCTAssertEqual(try HybridWebMediaPlugin.encode([Data("not an image".utf8)], maxDimension: 600, quality: 1, budget: 100), [])
    }

    /// A PNG whose JPEG size depends clearly on quality.
    private func noisyPNG(width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        var generator = SystemRandomNumberGenerator()
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { context in
            for x in stride(from: 0, to: width, by: 4) {
                for y in stride(from: 0, to: height, by: 4) {
                    UIColor(
                        red: .random(in: 0...1, using: &generator),
                        green: .random(in: 0...1, using: &generator),
                        blue: .random(in: 0...1, using: &generator),
                        alpha: 1
                    ).setFill()
                    context.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }
    }
}
