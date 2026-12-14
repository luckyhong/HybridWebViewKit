import Foundation
import HybridWebCore
import HybridWebRuntime
import UIKit

/// `haptics`: `impact {"style"?: "light" | "medium" | "heavy" | "soft" | "rigid"}` (default `medium`),
/// `notification {"type": "success" | "warning" | "error"}` and `selection`.
@MainActor
public final class HybridWebHapticsPlugin: HybridWebBridgePlugin {
    public let namespace = "haptics"

    public init() {}

    private struct ImpactParams: Decodable {
        var style: String?
    }

    private struct NotificationParams: Decodable {
        var type: String
    }

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("impact") { (params: ImpactParams, _) in
                let style: UIImpactFeedbackGenerator.FeedbackStyle = switch params.style ?? "medium" {
                case "light": .light
                case "medium": .medium
                case "heavy": .heavy
                case "soft": .soft
                case "rigid": .rigid
                default: throw HybridWebBridgeError(.invalidParams, message: "Unknown impact style")
                }
                UIImpactFeedbackGenerator(style: style).impactOccurred()
                return HybridWebJSONValue.null
            },
            .typed("notification") { (params: NotificationParams, _) in
                let type: UINotificationFeedbackGenerator.FeedbackType = switch params.type {
                case "success": .success
                case "warning": .warning
                case "error": .error
                default: throw HybridWebBridgeError(.invalidParams, message: "Unknown notification type")
                }
                UINotificationFeedbackGenerator().notificationOccurred(type)
                return HybridWebJSONValue.null
            },
            .typed("selection") { _ in
                UISelectionFeedbackGenerator().selectionChanged()
                return HybridWebJSONValue.null
            },
        ]
    }
}
