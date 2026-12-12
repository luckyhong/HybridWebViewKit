import Foundation
import HybridWebCore
import HybridWebRuntime
import Network

/// The network path as reported to pages.
public struct HybridWebNetworkStatus: Encodable, Equatable, Sendable {
    public var isConnected: Bool
    /// `wifi`, `cellular`, `wired`, `other` or `none`.
    public var type: String
    /// Whether the path is considered expensive, for example cellular or a personal hotspot.
    public var isExpensive: Bool
    /// Whether Low Data Mode is on for the path.
    public var isConstrained: Bool

    public init(isConnected: Bool, type: String, isExpensive: Bool, isConstrained: Bool) {
        self.isConnected = isConnected
        self.type = type
        self.isExpensive = isExpensive
        self.isConstrained = isConstrained
    }

    init(_ path: NWPath) {
        isConnected = path.status == .satisfied
        type = if !isConnected {
            "none"
        } else if path.usesInterfaceType(.wifi) {
            "wifi"
        } else if path.usesInterfaceType(.cellular) {
            "cellular"
        } else if path.usesInterfaceType(.wiredEthernet) {
            "wired"
        } else {
            "other"
        }
        isExpensive = path.isExpensive
        isConstrained = path.isConstrained
    }
}

/// `network.getStatus` → ``HybridWebNetworkStatus``; event `network.changed` with the same payload.
///
/// Create one instance per session; monitoring runs while the session is open.
@MainActor
public final class HybridWebNetworkPlugin: HybridWebBridgePlugin {
    public let namespace = "network"
    public let events = ["changed"]

    /// The latest status; `nil` until the monitor reported once.
    public private(set) var status: HybridWebNetworkStatus?
    private var monitor: NWPathMonitor?
    private weak var session: HybridWebSession?

    public init() {}

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("getStatus") { [weak self] _ in
                // The monitor reports its first path right after it starts; wait briefly for it.
                for _ in 0..<20 where self?.status == nil {
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
                guard let status = self?.status else {
                    throw HybridWebBridgeError(.unsupported, message: "Network status unavailable")
                }
                return status
            },
        ]
    }

    public func didAttach(to session: HybridWebSession) {
        self.session = session
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let status = HybridWebNetworkStatus(path)
            Task { @MainActor in self?.update(status) }
        }
        monitor.start(queue: DispatchQueue(label: "HybridWebNetworkPlugin"))
        self.monitor = monitor
    }

    public func didDetach(from session: HybridWebSession) {
        monitor?.cancel()
        monitor = nil
        self.session = nil
    }

    /// Records a new status and tells the page when it changed. Internal for tests.
    func update(_ newStatus: HybridWebNetworkStatus) {
        let previous = status
        status = newStatus
        guard let previous, previous != newStatus,
              let data = try? HybridWebJSONValue(encoding: newStatus) else { return }
        session?.emit(HybridWebBridgeEvent(namespace: namespace, name: "changed", data: data))
    }
}
