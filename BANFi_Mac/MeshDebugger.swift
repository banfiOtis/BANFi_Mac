import Foundation
import Combine
import CoreBluetooth
import NordicMesh

extension Data {
    static func fromHex(_ hex: String) -> Data {
        let clean = hex.filter { !$0.isWhitespace }
        var data = Data()
        var index = clean.startIndex
        while index < clean.endIndex {
            let next = clean.index(index, offsetBy: 2, limitedBy: clean.endIndex) ?? clean.endIndex
            if let byte = UInt8(clean[index..<next], radix: 16) { data.append(byte) }
            index = next
        }
        return data
    }
    var hexString: String { map { String(format: "%02X", $0) }.joined() }
}

struct UnprovisionedItem: Identifiable {
    var id: UUID { device.uuid }
    var device: UnprovisionedDevice
    var peripheral: CBPeripheral
    var rssi: Int
}

/// Thin Mesh Debugger engine: own test network, provision bench device (No OOB),
/// read composition, add app key, bind models, then free-form send/receive.
/// Flow follows BanfiDeviceProvisioningManager in IOS-BANFi-Mesh.
@MainActor
final class MeshDebugger: NSObject, ObservableObject {
    @Published var log: [String] = []
    @Published var devices: [UnprovisionedItem] = []
    @Published var isScanning = false
    @Published var status = "未初始化"
    @Published var nodeAddress: String?

    private let manager = MeshNetworkManager(using: "banfi-mac-debugger.json")
    private var connection: NetworkConnection?
    private var central: CBCentralManager?
    private var provisioningManager: ProvisioningManager?
    private var bearer: PBGattBearer?
    private var presentNode: Node?
    private var modelsToBind: [Model] = []
    private var compositionRetries = 0

    func setup() {
        guard connection == nil else { return }
        manager.delegate = self
        do {
            if try manager.load(), let network = manager.meshNetwork {
                appendLog("Loaded network \(network.meshName), nodes: \(network.nodes.count)")
            } else {
                createNetwork()
            }
        } catch {
            appendLog("Load failed: \(error), creating new network")
            createNetwork()
        }
        guard let network = manager.meshNetwork else { return }
        manager.localElements = [Element(name: "Primary Element", location: .first, models: [])]
        let conn = NetworkConnection(to: network)
        conn.manager = manager
        conn.dataDelegate = manager
        manager.transmitter = conn
        connection = conn
        conn.open()
        status = "Network 就緒"
        if let node = network.nodes.first(where: { !$0.isLocalProvisioner }) {
            presentNode = node
            nodeAddress = String(format: "0x%04X", node.primaryUnicastAddress)
            status = "已連接節點 \(nodeAddress!)"
        }
    }

    private func createNetwork() {
        let provisioner = Provisioner(name: "BANFi Mac",
                                      allocatedUnicastRange: [AddressRange(Address.minUnicastAddress...Address.maxUnicastAddress)],
                                      allocatedGroupRange: [AddressRange(Address.minGroupAddress...Address.maxGroupAddress)],
                                      allocatedSceneRange: [SceneRange(SceneNumber.minScene...SceneNumber.maxScene)])
        let network = manager.createNewMeshNetwork(withName: "BANFi Mac Debug", by: provisioner)
        do {
            let appKey = try network.add(applicationKey: Data.random128BitKey(), withIndex: 0, name: "BANFi Mac Debug")
            if let netKey = network.networkKeys.first(where: { $0.isPrimary }) {
                try appKey.bind(to: netKey)
            }
        } catch {
            appendLog("App key create failed: \(error)")
        }
        _ = manager.save()
        appendLog("Created network BANFi Mac Debug")
    }

    func resetNetwork() {
        connection?.close()
        connection = nil
        presentNode = nil
        nodeAddress = nil
        createNetwork()
        setup()
        status = "Network 已重建"
    }

    // MARK: - Scan unprovisioned

    func startScan() {
        setup()
        devices.removeAll()
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)
        } else if central?.state == .poweredOn {
            beginScan()
        }
    }

    func stopScan() {
        central?.stopScan()
        isScanning = false
    }

    private func beginScan() {
        central?.scanForPeripherals(withServices: [MeshProvisioningService.uuid],
                                    options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        isScanning = true
        appendLog("Scanning unprovisioned devices...")
    }

    // MARK: - Provision

    func provision(_ item: UnprovisionedItem) {
        stopScan()
        status = "連接中..."
        let bearer = PBGattBearer(target: item.peripheral)
        bearer.delegate = self
        self.bearer = bearer
        pendingDevice = item.device
        do { try bearer.open() } catch { appendLog("Bearer open failed: \(error)") }
    }

    private var pendingDevice: UnprovisionedDevice?

    private func identify(_ bearer: ProvisioningBearer) {
        guard let device = pendingDevice else { return }
        status = "Identify..."
        do {
            provisioningManager = try manager.provision(unprovisionedDevice: device, over: bearer)
            provisioningManager?.delegate = self
            try provisioningManager?.identify(andAttractFor: 5)
        } catch {
            appendLog("Identify failed: \(error)")
            status = "Identify 失敗"
        }
    }

    private func startProvisioning() {
        guard let pm = provisioningManager,
              let capabilities = pm.provisioningCapabilities,
              let network = manager.meshNetwork else { return }
        status = "Provisioning..."
        if pm.networkKey == nil {
            pm.networkKey = try? network.add(networkKey: Data.random128BitKey(), name: network.meshName)
        }
        do {
            try pm.provision(usingAlgorithm: capabilities.algorithms.strongest,
                             publicKey: .noOobPublicKey,
                             authenticationMethod: .noOob)
        } catch {
            appendLog("Provision failed: \(error)")
            status = "Provision 失敗"
        }
    }

    private func provisionComplete() {
        guard let device = pendingDevice,
              let network = manager.meshNetwork,
              let node = network.node(for: device) else {
            appendLog("Provision complete but node not found")
            return
        }
        presentNode = node
        nodeAddress = String(format: "0x%04X", node.primaryUnicastAddress)
        appendLog("Provisioned node \(nodeAddress!)")
        if let connection, !connection.isConnectionModeAutomatic {
            connection.isConnectionModeAutomatic = true
        }
        status = "讀 Composition..."
        compositionRetries = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.getCompositionData()
        }
    }

    private func getCompositionData() {
        guard let node = presentNode else { return }
        _ = try? manager.send(ConfigCompositionDataGet(), to: node)
    }

    private func addAppKey() {
        guard let node = presentNode,
              let appKey = manager.meshNetwork?.applicationKeys.primaryKey else { return }
        status = "加 App Key..."
        if node.applicationKeys.contains(where: { $0.index == appKey.index }) {
            bindModels()
            return
        }
        _ = try? manager.send(ConfigAppKeyAdd(applicationKey: appKey), to: node)
    }

    private func bindModels() {
        guard let node = presentNode,
              let appKey = manager.meshNetwork?.applicationKeys.primaryKey else { return }
        status = "Bind models..."
        // Config Server/Client (0x0000/0x0001) use device key, cannot bind app key.
        modelsToBind = node.elements.flatMap { $0.models.filter { $0.modelId != 0x0000 && $0.modelId != 0x0001 } }
        bindNext()
    }

    private func bindNext() {
        guard let node = presentNode,
              let appKey = manager.meshNetwork?.applicationKeys.primaryKey else { return }
        guard !modelsToBind.isEmpty else {
            status = "就緒，節點 \(nodeAddress ?? "")"
            appendLog("Configuration done. Ready to debug.")
            _ = manager.save()
            return
        }
        let model = modelsToBind.removeFirst()
        if let message = ConfigModelAppBind(applicationKey: appKey, to: model) {
            _ = try? manager.send(message, to: node)
        } else {
            bindNext()
        }
    }

    // MARK: - Send / reset

    func send(addressHex: String, opcodeHex: String, payloadHex: String, ttlText: String, isConfig: Bool) {
        setup()
        guard let address = UInt16(addressHex, radix: 16),
              let opcode = UInt32(opcodeHex, radix: 16) else {
            appendLog("Address or Op Code invalid")
            return
        }
        let parameters = Data.fromHex(payloadHex)
        if isConfig {
            guard let type = AnyConfigMessage.all[opcode] else {
                appendLog("Unsupported Config Message: 0x\(opcodeHex)")
                return
            }
            guard let message = type.init(parameters: parameters) else {
                appendLog("Config message parameters invalid")
                return
            }
            Task {
                do {
                    if let ack = message as? AcknowledgedConfigMessage {
                        _ = try await manager.forceSend(ack, to: Address(address))
                    } else if let unack = message as? UnacknowledgedConfigMessage {
                        _ = try await manager.forceSend(unack, to: Address(address))
                    }
                    appendLog("Sent config 0x\(opcodeHex) to 0x\(addressHex)")
                } catch {
                    appendLog("Send config failed: \(error)")
                }
            }
        } else {
            guard var message = AnyMessage(parameters: parameters),
                  let appKey = manager.meshNetwork?.applicationKeys.primaryKey else {
                appendLog("No app key")
                return
            }
            message.opCode = opcode
            let ttl = UInt8(ttlText)
            Task {
                do {
                    _ = try await manager.forceSend(message, to: MeshAddress(address), withTtl: ttl, using: appKey)
                    appendLog("Sent 0x\(opcodeHex) to 0x\(addressHex) payload=\(payloadHex)")
                } catch {
                    appendLog("Send failed: \(error)")
                }
            }
        }
    }

    func nodeReset() {
        guard let node = presentNode else { return }
        _ = try? manager.send(ConfigNodeReset(), to: node)
        appendLog("Node Reset sent to \(nodeAddress ?? "")")
        status = "Node Reset 已送出"
    }

    func clearLog() { log.removeAll() }

    private func appendLog(_ text: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        log.insert("[\(f.string(from: Date()))] \(text)", at: 0)
    }
}

// MARK: - CBCentralManagerDelegate

extension MeshDebugger: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor in
            if state == .poweredOn { self.beginScan() }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard let device = UnprovisionedDevice(advertisementData: advertisementData) else { return }
        let rssi = RSSI.intValue
        Task { @MainActor in
            if let i = self.devices.firstIndex(where: { $0.device.uuid == device.uuid }) {
                self.devices[i].rssi = rssi
                self.devices[i].peripheral = peripheral
            } else {
                self.devices.append(UnprovisionedItem(device: device, peripheral: peripheral, rssi: rssi))
                self.appendLog("Found \(device.name ?? "(no name)") \(device.uuid.uuidString.prefix(8)) rssi=\(rssi)")
            }
        }
    }
}

// MARK: - GattBearerDelegate

extension MeshDebugger: GattBearerDelegate {
    nonisolated func bearerDidConnect(_ bearer: Bearer) {}
    nonisolated func bearerDidDiscoverServices(_ bearer: Bearer) {}

    nonisolated func bearerDidOpen(_ bearer: Bearer) {
        Task { @MainActor in
            if let pBearer = bearer as? ProvisioningBearer {
                self.identify(pBearer)
            }
        }
    }

    nonisolated func bearer(_ bearer: Bearer, didClose error: Error?) {
        Task { @MainActor in
            guard let pm = self.provisioningManager, case .complete = pm.state else {
                if let error { self.appendLog("Bearer closed: \(error)") }
                return
            }
            self.provisioningManager = nil
            _ = self.manager.save()
            self.provisionComplete()
        }
    }
}

// MARK: - ProvisioningDelegate

extension MeshDebugger: ProvisioningDelegate {
    nonisolated func provisioningState(of unprovisionedDevice: UnprovisionedDevice, didChangeTo state: ProvisioningState) {
        Task { @MainActor in
            switch state {
            case .capabilitiesReceived:
                self.startProvisioning()
            case .complete:
                self.appendLog("Provisioning complete")
                try? self.bearer?.close()
            case let .failed(error):
                self.appendLog("Provisioning failed: \(error)")
                self.status = "Provision 失敗"
                try? self.bearer?.close()
            default:
                break
            }
        }
    }

    nonisolated func authenticationActionRequired(_ action: AuthAction) {}
    nonisolated func inputComplete() {}
}

// MARK: - MeshNetworkDelegate

extension MeshDebugger: MeshNetworkDelegate {
    nonisolated func meshNetworkManager(_ manager: MeshNetworkManager,
                                        didReceiveMessage message: MeshMessage,
                                        sentFrom source: Address, to destination: MeshAddress) {
        let text = "RX OpCode: \(String(format: "0x%X", message.opCode)), from: \(String(format: "0x%04X", source)), payload: \(message.parameters?.hexString ?? "nil")"
        let isComposition = message is ConfigCompositionDataStatus
        let isAppKey = (message as? ConfigAppKeyStatus)?.isSuccess
        let isModelApp = message is ConfigModelAppStatus
        Task { @MainActor in
            self.appendLog(text)
            if isComposition {
                self.addAppKey()
            } else if let isAppKey {
                if isAppKey { self.bindModels() } else { self.status = "加 App Key 失敗" }
            } else if isModelApp {
                self.bindNext()
            }
        }
    }

    nonisolated func meshNetworkManager(_ manager: MeshNetworkManager,
                                        failedToSendMessage message: MeshMessage,
                                        from localElement: Element, to destination: MeshAddress,
                                        error: Error) {
        let isCompositionGet = message is ConfigCompositionDataGet
        Task { @MainActor in
            self.appendLog("Send failed OpCode 0x\(String(format: "%X", message.opCode)): \(error)")
            if isCompositionGet {
                self.compositionRetries += 1
                if self.compositionRetries <= 3 {
                    self.getCompositionData()
                } else {
                    self.status = "讀 Composition 失敗"
                }
            }
        }
    }
}
