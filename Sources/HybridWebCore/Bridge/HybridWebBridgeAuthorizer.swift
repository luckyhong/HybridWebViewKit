import Foundation

/// Decides whether a frame may call a method, from WebKit's view of the frame only.
package struct HybridWebBridgeAuthorizer: Sendable {
    package let rules: [HybridWebBridgeAccessRule]

    package init(rules: [HybridWebBridgeAccessRule]) {
        self.rules = rules
    }

    /// `nil` when the call is granted, otherwise the first check that failed.
    ///
    /// - Parameter frameOrigin: The calling frame's security origin as reported by WebKit; `nil` for opaque origins.
    package func denial(
        namespace: String,
        method: String,
        frameOrigin: HybridWebOrigin?,
        isMainFrame: Bool
    ) -> HybridWebBridgeDenial? {
        guard let frameOrigin else { return .opaqueOrigin }
        let originRules = rules.filter { $0.origin.matches(frameOrigin) }
        guard !originRules.isEmpty else { return .untrustedOrigin }
        let frameRules = originRules.filter { $0.frames.includes(isMainFrame: isMainFrame) }
        guard !frameRules.isEmpty else { return .frameNotAllowed }
        guard frameRules.contains(where: { $0.methods.matches(namespace: namespace, method: method) }) else {
            return .methodNotAllowed
        }
        return nil
    }

    /// Whether the frame may receive events of `namespace`.
    package func admitsEvents(inNamespace namespace: String, frameOrigin: HybridWebOrigin?, isMainFrame: Bool) -> Bool {
        guard let frameOrigin else { return false }
        return rules.contains {
            $0.origin.matches(frameOrigin)
                && $0.frames.includes(isMainFrame: isMainFrame)
                && $0.methods.grantsEvents(inNamespace: namespace)
        }
    }

    /// Whether the frame may use the bridge at all (handshake and SDK injection).
    package func admits(frameOrigin: HybridWebOrigin?, isMainFrame: Bool) -> Bool {
        guard let frameOrigin else { return false }
        return rules.contains { $0.origin.matches(frameOrigin) && $0.frames.includes(isMainFrame: isMainFrame) }
    }
}

/// Why a bridge call was refused. Reported to diagnostics; pages only see ``HybridWebBridgeErrorCode/notAuthorized``.
package enum HybridWebBridgeDenial: String, Sendable, Hashable {
    case opaqueOrigin
    case untrustedOrigin
    case frameNotAllowed
    case methodNotAllowed
}

/// Admits at most `maxPerSecond` events in any sliding one-second window.
package struct HybridWebBridgeRateLimiter: Sendable {
    package let maxPerSecond: Int
    private var timestamps: [TimeInterval] = []

    package init(maxPerSecond: Int) {
        self.maxPerSecond = maxPerSecond
    }

    /// Records an event at `now` (seconds, monotonic) and returns whether it is within the limit.
    /// Rejected events are not recorded.
    package mutating func admit(at now: TimeInterval) -> Bool {
        let windowStart = now - 1
        if let firstKept = timestamps.firstIndex(where: { $0 > windowStart }) {
            timestamps.removeFirst(firstKept)
        } else {
            timestamps.removeAll(keepingCapacity: true)
        }
        guard timestamps.count < maxPerSecond else { return false }
        timestamps.append(now)
        return true
    }
}
