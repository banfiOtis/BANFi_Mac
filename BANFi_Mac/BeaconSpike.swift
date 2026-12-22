import Foundation
import CoreBluetooth
import CoreLocation
import Combine

/// iBeacon 廣播 spike：驗證 macOS 能否廣播等效 iBeacon manufacturer data。
/// 路徑 A：CLBeaconRegion.peripheralData（iOS 現行作法）
/// 路徑 B：手組 manufacturer data（4C 00 02 15 + UUID + major + minor + measured power）
@MainActor
final class BeaconSpike: NSObject, ObservableObject, CBPeripheralManagerDelegate, CBCentralManagerDelegate {

    @Published var log: [String] = []
    @Published var isAdvertising = false
    @Published var stateText = "unknown"

    private var peripheralManager: CBPeripheralManager?
    private var centralManager: CBCentralManager?
    private var seenAdvertisements: Set<String> = []
    private var pendingData: [String: Any]?
    private var pendingLabel = ""

    func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        log.append("[\(formatter.string(from: Date()))] \(message)")
    }

    /// 路徑 A：跟 iOS BeaconBroadcaster 一樣的作法
    func startViaBeaconRegion(uuid: UUID, major: UInt16, minor: UInt16) {
        let region = CLBeaconRegion(uuid: uuid, major: major, minor: minor, identifier: "banfi-spike")
        let data = region.peripheralData(withMeasuredPower: nil) as? [String: Any] ?? [:]
        appendLog("Path A CLBeaconRegion peripheralData keys: \(data.keys.sorted())")
        for (key, value) in data {
            appendLog("  \(key) = \(describe(value))")
        }
        start(data: data, label: "Path A (CLBeaconRegion)")
    }

    /// 路徑 B：手組 iBeacon manufacturer data
    func startViaManufacturerData(uuid: UUID, major: UInt16, minor: UInt16) {
        var bytes: [UInt8] = [0x4C, 0x00, 0x02, 0x15]
        withUnsafeBytes(of: uuid.uuid) { bytes.append(contentsOf: $0) }
        bytes.append(UInt8(major >> 8)); bytes.append(UInt8(major & 0xFF))
        bytes.append(UInt8(minor >> 8)); bytes.append(UInt8(minor & 0xFF))
        bytes.append(0xC5) // measured power -59
        let data: [String: Any] = [CBAdvertisementDataManufacturerDataKey: Data(bytes)]
        appendLog("Path B manufacturer data: \(describe(Data(bytes)))")
        start(data: data, label: "Path B (manufacturer data)")
    }

    /// 路徑 C：舊版 kCBAdvDataAppleBeaconKey（UUID + major + minor + measured power）
    func startViaAppleBeaconKey(uuid: UUID, major: UInt16, minor: UInt16) {
        var bytes: [UInt8] = []
        withUnsafeBytes(of: uuid.uuid) { bytes.append(contentsOf: $0) }
        bytes.append(UInt8(major >> 8)); bytes.append(UInt8(major & 0xFF))
        bytes.append(UInt8(minor >> 8)); bytes.append(UInt8(minor & 0xFF))
        bytes.append(0xC5)
        let data: [String: Any] = ["kCBAdvDataAppleBeaconKey": Data(bytes)]
        appendLog("Path C apple beacon data: \(describe(Data(bytes)))")
        start(data: data, label: "Path C (kCBAdvDataAppleBeaconKey)")
    }

    private func start(data: [String: Any], label: String) {
        stop()
        pendingData = data
        pendingLabel = label
        peripheralManager = CBPeripheralManager(delegate: self, queue: nil, options: nil)
        appendLog("Starting \(label)…")
    }

    func stop() {
        if peripheralManager?.isAdvertising == true {
            peripheralManager?.stopAdvertising()
            appendLog("Stopped advertising")
        }
        peripheralManager = nil
        pendingData = nil
        isAdvertising = false
    }

    func startScan() {
        seenAdvertisements.removeAll()
        if centralManager == nil {
            centralManager = CBCentralManager(delegate: self, queue: nil)
        } else if centralManager?.state == .poweredOn {
            centralManager?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            appendLog("Central scan started")
        }
    }

    func stopScan() {
        centralManager?.stopScan()
        appendLog("Central scan stopped")
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor in
            self.appendLog("Central state: \(self.name(of: state))")
            if state == .poweredOn {
                self.centralManager?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
                self.appendLog("Central scan started")
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "(no name)"
        let manufacturer = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let identifier = peripheral.identifier.uuidString
        let rssi = RSSI.intValue
        Task { @MainActor in
            guard let manufacturer else { return }
            let hex = self.describe(manufacturer)
            let key = identifier + hex
            guard !self.seenAdvertisements.contains(key) else { return }
            self.seenAdvertisements.insert(key)
            self.appendLog("SCAN \(name) rssi=\(rssi) mfr=\(hex)")
        }
    }

    private func describe(_ value: Any) -> String {
        if let data = value as? Data {
            return data.map { String(format: "%02X", $0) }.joined(separator: " ")
        }
        return String(describing: value)
    }

    // MARK: - CBPeripheralManagerDelegate

    nonisolated func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        let state = peripheral.state
        Task { @MainActor in
            self.stateText = self.name(of: state)
            self.appendLog("Peripheral state: \(self.stateText)")
            if state == .poweredOn, let data = self.pendingData {
                self.peripheralManager?.startAdvertising(data)
                self.appendLog("startAdvertising called (\(self.pendingLabel))")
            }
        }
    }

    nonisolated func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        Task { @MainActor in
            if let error {
                self.appendLog("Advertising error: \(error.localizedDescription)")
                self.isAdvertising = false
            } else {
                self.appendLog("Advertising started OK — 用 nRF Connect 掃描確認封包")
                self.isAdvertising = true
            }
        }
    }

    private func name(of state: CBManagerState) -> String {
        switch state {
        case .unknown: return "unknown"
        case .resetting: return "resetting"
        case .unsupported: return "unsupported"
        case .unauthorized: return "unauthorized"
        case .poweredOff: return "poweredOff"
        case .poweredOn: return "poweredOn"
        @unknown default: return "other"
        }
    }
}
