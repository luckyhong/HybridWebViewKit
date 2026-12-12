import CoreLocation
import Foundation
import HybridWebCore
import HybridWebRuntime

/// A one-off location fix as reported to pages.
public struct HybridWebLocation: Encodable, Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    /// Horizontal accuracy in meters.
    public var accuracy: Double
    /// Meters above sea level, when known.
    public var altitude: Double?
    /// Milliseconds since 1970, like JavaScript's `Date.now()`.
    public var timestamp: Double
    /// `false` when the user granted only approximate location.
    public var isPrecise: Bool

    public init(
        latitude: Double,
        longitude: Double,
        accuracy: Double,
        altitude: Double?,
        timestamp: Double,
        isPrecise: Bool
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.altitude = altitude
        self.timestamp = timestamp
        self.isPrecise = isPrecise
    }

    private enum CodingKeys: String, CodingKey {
        case latitude, longitude, accuracy, altitude, timestamp, isPrecise
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(latitude, forKey: .latitude)
        try container.encode(longitude, forKey: .longitude)
        try container.encode(accuracy, forKey: .accuracy)
        try container.encode(altitude, forKey: .altitude)
        try container.encode(timestamp, forKey: .timestamp)
        try container.encode(isPrecise, forKey: .isPrecise)
    }
}

/// Provides one location fix.
@MainActor
public protocol HybridWebLocationProviding: AnyObject {
    /// Called only after when-in-use permission was granted. Must stop when the task is cancelled.
    func currentLocation() async throws -> HybridWebLocation
}

/// `location.getCurrent` → ``HybridWebLocation``.
///
/// Requires `NSLocationWhenInUseUsageDescription` and asks for when-in-use access; with location
/// services switched off the system reports the permission as denied. Location is personal data:
/// grant the `location` namespace only to origins that need it.
@MainActor
public final class HybridWebLocationPlugin: HybridWebBridgePlugin {
    public let namespace = "location"
    public var provider: any HybridWebLocationProviding
    var permission: HybridWebPermissionGate
    private let authorizer = HybridWebLocationAuthorizer()

    public init(provider: (any HybridWebLocationProviding)? = nil, bundle: Bundle = .main) {
        self.provider = provider ?? HybridWebSystemLocationProvider()
        let authorizer = authorizer
        permission = HybridWebPermissionGate(
            usageDescriptionKeys: ["NSLocationWhenInUseUsageDescription"],
            bundle: bundle,
            status: { authorizer.status },
            request: { await authorizer.requestWhenInUse() }
        )
    }

    public var methods: [HybridWebBridgeMethod] {
        [
            .typed("getCurrent") { [weak self] _ in
                guard let self else { throw HybridWebBridgeError(.cancelled) }
                try await self.permission.authorize()
                try Task.checkCancellation()
                do {
                    return try await self.provider.currentLocation()
                } catch let error as HybridWebBridgeError {
                    throw error
                } catch is CancellationError {
                    throw HybridWebBridgeError(.cancelled)
                } catch {
                    throw HybridWebBridgeError(.internalError, message: "Location unavailable")
                }
            },
        ]
    }
}

/// Reads and requests when-in-use location permission.
@MainActor
final class HybridWebLocationAuthorizer: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiters: [CheckedContinuation<HybridWebPermissionStatus, Never>] = []

    override init() {
        super.init()
        manager.delegate = self
    }

    var status: HybridWebPermissionStatus {
        HybridWebPermissionStatus(manager.authorizationStatus)
    }

    func requestWhenInUse() async -> HybridWebPermissionStatus {
        guard status == .notDetermined else { return status }
        return await withCheckedContinuation { continuation in
            waiters.append(continuation)
            manager.requestWhenInUseAuthorization()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            let current = status
            guard current != .notDetermined else { return }
            let waiters = waiters
            self.waiters = []
            waiters.forEach { $0.resume(returning: current) }
        }
    }
}

/// Gets one fix with `CLLocationManager.requestLocation()`.
@MainActor
public final class HybridWebSystemLocationProvider: NSObject, HybridWebLocationProviding, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<HybridWebLocation, any Error>?

    override public init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    public func currentLocation() async throws -> HybridWebLocation {
        guard continuation == nil else {
            throw HybridWebBridgeError(.rateLimited, message: "A location request is already running")
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                manager.requestLocation()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.manager.stopUpdatingLocation()
                self?.finish(.failure(CancellationError()))
            }
        }
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        let fix = HybridWebLocation(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            accuracy: location.horizontalAccuracy,
            altitude: location.verticalAccuracy >= 0 ? location.altitude : nil,
            timestamp: (location.timestamp.timeIntervalSince1970 * 1000).rounded(),
            isPrecise: manager.accuracyAuthorization == .fullAccuracy
        )
        MainActor.assumeIsolated { finish(.success(fix)) }
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        let failure: HybridWebBridgeError = if (error as? CLError)?.code == .denied {
            HybridWebBridgeError(.permissionDenied)
        } else {
            HybridWebBridgeError(.internalError, message: "Location unavailable")
        }
        MainActor.assumeIsolated { finish(.failure(failure)) }
    }

    private func finish(_ result: Result<HybridWebLocation, any Error>) {
        let continuation = continuation
        self.continuation = nil
        continuation?.resume(with: result)
    }
}

extension HybridWebPermissionStatus {
    init(_ status: CLAuthorizationStatus) {
        self = switch status {
        case .authorizedAlways, .authorizedWhenInUse: .authorized
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        @unknown default: .denied
        }
    }
}
