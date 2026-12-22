import Foundation
import Combine
import CoreBluetooth

struct ScannedDevice: Identifiable, Hashable {
    var id: UUID
    var name: String
    var rssi: Int
}

/// BLE central scanner for picking a target device, like iOS ScannerTableViewController (isFromOEM).
@MainActor
final class DeviceScanner: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published var devices: [ScannedDevice] = []
    @Published var isScanning = false
    @Published var stateText = "unknown"

    private var central: CBCentralManager?

    func start() {
        devices.removeAll()
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)
        } else if central?.state == .poweredOn {
            beginScan()
        }
    }

    func stop() {
        central?.stopScan()
        isScanning = false
    }

    private func beginScan() {
        central?.scanForPeripherals(withServices: nil,
                                    options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        isScanning = true
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor in
            self.stateText = "\(state.rawValue)"
            if state == .poweredOn { self.beginScan() }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let id = peripheral.identifier
        let name = peripheral.name
            ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
            ?? "(no name)"
        let rssi = RSSI.intValue
        Task { @MainActor in
            if let i = self.devices.firstIndex(where: { $0.id == id }) {
                self.devices[i].rssi = rssi
                if self.devices[i].name == "(no name)" { self.devices[i].name = name }
            } else {
                self.devices.append(ScannedDevice(id: id, name: name, rssi: rssi))
            }
            self.devices.sort { $0.rssi > $1.rssi }
        }
    }
}
