import Foundation
import HybridWebCore
import HybridWebRuntime
import UIKit

/// `clipboard`: `writeText {"text"}` and, only when enabled by the host, `readText` → `{"text": String | null}`.
///
/// Reading is off by default because pages could collect whatever the user copied elsewhere;
/// when off, `readText` fails with `HybridWebBridgeErrorCode/rejectedByHost`.
@MainActor
public final class HybridWebClipboardPlugin: HybridWebBridgePlugin {
    public let namespace = "clipboard"
    public let allowsReading: Bool
    private let pasteboard: UIPasteboard

    public init(allowsReading: Bool = false, pasteboard: UIPasteboard = .general) {
        self.allowsReading = allowsReading
        self.pasteboard = pasteboard
    }

    private struct WriteParams: Decodable {
        var text: String
    }

    private struct ReadResult: Encodable {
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
            .typed("writeText") { [pasteboard] (params: WriteParams, _) in
                pasteboard.string = try HybridWebParameterRules.text(
                    params.text,
                    "text",
                    maxLength: 100_000,
                    allowsEmpty: true
                )
                return HybridWebJSONValue.null
            },
            .typed("readText") { [allowsReading, pasteboard] _ in
                guard allowsReading else {
                    throw HybridWebBridgeError(.rejectedByHost, message: "Reading the clipboard is disabled")
                }
                return ReadResult(text: pasteboard.string)
            },
        ]
    }
}
