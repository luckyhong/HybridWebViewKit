import Foundation
import HybridWebCore
import HybridWebRuntime

/// Scans a code (QR code, bar code) for a page. The app provides the scanner UI.
@MainActor
public protocol HybridWebCodeScanning: AnyObject {
    /// - Returns: The scanned text, or `nil` when the user cancelled. Must dismiss its UI when the
    ///   calling task is cancelled and report camera permission problems by throwing
    ///   `HybridWebBridgeError` with a permission code.
    func scanCode() async throws -> String?
}

/// `scanner.scan` → `{"text": String | null}`. Unsupported without a scanner.
@MainActor
public final class HybridWebScannerPlugin: HybridWebBridgePlugin {
    public let namespace = "scanner"
    public weak var scanner: (any HybridWebCodeScanning)?

    public init(scanner: (any HybridWebCodeScanning)?) {
        self.scanner = scanner
    }

    private struct Result: Encodable {
        var text: String?

        private enum CodingKeys: String, CodingKey {
            case text
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(text, forKey: .text)
        }
    }

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("scan") { [weak self] _ in
                guard let scanner = self?.scanner else {
                    throw HybridWebBridgeError(.unsupported, message: "Scanning is not available")
                }
                let text = try await scanner.scanCode()
                try Task.checkCancellation()
                return Result(text: text)
            },
        ]
    }
}
