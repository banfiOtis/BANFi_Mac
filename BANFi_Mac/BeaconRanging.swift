import Foundation
import Combine
import CoreLocation

/// Verifies DK iBeacon broadcast via CoreLocation ranging,
/// since CBCentralManager scan filters out iBeacon packets on Apple platforms.
@MainActor
final class BeaconRanging: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var log: [String] = []
    @Published var isRanging = false

    private let manager = CLLocationManager()
    private var constraint: CLBeaconIdentityConstraint?

    override init() {
        super.init()
        manager.delegate = self
    }

    func appendLog(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        log.append("[\(f.string(from: Date()))] \(s)")
    }

    func start(uuid: UUID) {
        let status = manager.authorizationStatus
        appendLog("Location auth status: \(status.rawValue)")
        if status == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        let c = CLBeaconIdentityConstraint(uuid: uuid)
        constraint = c
        manager.startRangingBeacons(satisfying: c)
        isRanging = true
        appendLog("Ranging started for \(uuid.uuidString)")
    }

    func stop() {
        if let c = constraint {
            manager.stopRangingBeacons(satisfying: c)
        }
        isRanging = false
        appendLog("Ranging stopped")
    }

    nonisolated func locationManager(_ manager: CLLocationManager,
                                     didRange beacons: [CLBeacon],
                                     satisfying constraint: CLBeaconIdentityConstraint) {
        let lines = beacons.map {
            "BEACON uuid=\($0.uuid.uuidString) major=\($0.major) minor=\($0.minor) rssi=\($0.rssi) proximity=\($0.proximity.rawValue)"
        }
        Task { @MainActor in
            if lines.isEmpty {
                self.appendLog("Ranging: no beacon in range")
            } else {
                lines.forEach { self.appendLog($0) }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager,
                                     didFailRangingFor constraint: CLBeaconIdentityConstraint,
                                     error: Error) {
        Task { @MainActor in
            self.appendLog("Ranging failed: \(error.localizedDescription)")
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus.rawValue
        Task { @MainActor in
            self.appendLog("Location auth changed: \(status)")
        }
    }
}
