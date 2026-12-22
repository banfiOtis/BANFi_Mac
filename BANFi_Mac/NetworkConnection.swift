import Foundation
import CoreBluetooth
import NordicMesh

// Adapted from IOS-BANFi-Mesh Source/Mesh/Mesh Network/NetworkConnection.swift
// (Nordic nRF Mesh sample), with Toast/TimeSync/app-singleton parts removed.
class NetworkConnection: NSObject, Bearer {
    private let connectionModeKey = "connectionMode"
    static let maxConnections = 1
    let centralManager: CBCentralManager
    let meshNetwork: MeshNetwork
    var proxies: [GattBearer] = []
    var isOpen: Bool = false
    private var sortingProxies: [GattBearer] = []
    private var isDelayPosted: Bool = false
    weak var manager: MeshNetworkManager?
    weak var uiDelegate: BearerDelegate?
    weak var delegate: BearerDelegate?
    weak var dataDelegate: BearerDataDelegate?
    weak var logger: LoggerDelegate? {
        didSet { proxies.forEach { $0.logger = logger } }
    }
    public var supportedPduTypes: PduTypes { [.networkPdu, .meshBeacon, .proxyConfiguration] }
    private var isStarted: Bool = false
    var isConnected: Bool { proxies.contains { $0.isOpen } }
    var name: String? { proxies.first { $0.isOpen }?.name }
    var isConnectionModeAutomatic: Bool {
        get { UserDefaults.standard.bool(forKey: connectionModeKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: connectionModeKey)
            if newValue && isStarted && centralManager.state == .poweredOn && proxies.count < NetworkConnection.maxConnections {
                centralManager.scanForPeripherals(withServices: [MeshProxyService.uuid], options: nil)
            }
        }
    }
    var priorityNodes: [Node] = []
    init(to meshNetwork: MeshNetwork) {
        centralManager = CBCentralManager()
        self.meshNetwork = meshNetwork
        super.init()
        centralManager.delegate = self
        UserDefaults.standard.register(defaults: [connectionModeKey: true])
    }
    func open() {
        if !isStarted && isConnectionModeAutomatic && centralManager.state == .poweredOn {
            centralManager.scanForPeripherals(withServices: [MeshProxyService.uuid], options: nil)
        }
        isStarted = true
    }
    func close() {
        centralManager.stopScan()
        proxies.forEach { $0.close() }
        proxies.removeAll()
        sortingProxies.removeAll()
        isDelayPosted = false
        isStarted = false
    }
    func disconnect() { proxies.forEach { $0.close() } }
    func send(_ data: Data, ofType type: PduType) throws {
        var success = false
        var e: Error = BearerError.bearerClosed
        proxies.filter { $0.isOpen }.forEach {
            do { try $0.send(data, ofType: type); success = true } catch { e = error }
        }
        if !success { throw e }
    }
    func use(proxy bearer: GattBearer) {
        guard !proxies.contains(where: { $0.identifier == bearer.identifier }) else { return }
        if proxies.count >= NetworkConnection.maxConnections { proxies.last?.close() }
        bearer.delegate = self
        bearer.dataDelegate = self
        bearer.logger = logger
        proxies.append(bearer)
        if bearer.isOpen { bearerDidOpen(self) } else { bearer.open() }
        if proxies.count >= NetworkConnection.maxConnections { centralManager.stopScan() }
    }
}

extension NetworkConnection: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if isStarted && isConnectionModeAutomatic && proxies.count < NetworkConnection.maxConnections {
                central.scanForPeripherals(withServices: [MeshProxyService.uuid], options: nil)
            }
        case .poweredOff, .resetting:
            proxies.forEach { $0.close() }
            proxies.removeAll()
        default: break
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        var node: Node?
        if let networkIdentity = advertisementData.networkIdentity {
            guard meshNetwork.matches(networkIdentity: networkIdentity) else { return }
        } else {
            guard let nodeIdentity = advertisementData.nodeIdentity, let target = meshNetwork.node(matchingNodeIdentity: nodeIdentity) else { return }
            node = target
        }
        if priorityNodes.isEmpty {
            if let idx = sortingProxies.firstIndex(where: { $0.identifier == peripheral.identifier }) {
                sortingProxies[idx].RSSI = RSSI
            } else {
                let gatt = GattBearer(target: peripheral)
                gatt.RSSI = RSSI
                sortingProxies.append(gatt)
            }
            guard !isDelayPosted else { return }
            isDelayPosted = true
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self] in
                guard let self = self else { return }
                let strongestGatt = self.sortingProxies.sorted(by: { $0.RSSI.intValue > $1.RSSI.intValue }).first!
                guard !self.proxies.contains(where: { $0.identifier == strongestGatt.identifier }) else { return }
                self.sortingProxies.removeAll()
                self.isDelayPosted = false
                self.use(proxy: strongestGatt)
            }
        } else if let node = node {
            guard !proxies.contains(where: { $0.identifier == peripheral.identifier }) else { return }
            guard let target = priorityNodes.first, target.primaryUnicastAddress == node.primaryUnicastAddress else { return }
            use(proxy: GattBearer(target: peripheral))
            priorityNodes.removeAll()
        }
    }
}

extension NetworkConnection: GattBearerDelegate, BearerDataDelegate {
    func bearerDidOpen(_ bearer: Bearer) {
        guard !isOpen else { return }
        isOpen = true
        delegate?.bearerDidOpen(self)
        uiDelegate?.bearerDidOpen(self)
    }
    func bearer(_ bearer: Bearer, didClose error: Error?) {
        if let index = proxies.firstIndex(of: bearer as! GattBearer) { proxies.remove(at: index) }
        manager?.proxyFilter.proxyDidDisconnect()
        manager?.proxyFilter.clear()
        if isStarted && isConnectionModeAutomatic && proxies.count < NetworkConnection.maxConnections {
            centralManager.scanForPeripherals(withServices: [MeshProxyService.uuid], options: nil)
        }
        if proxies.isEmpty {
            isOpen = false
            delegate?.bearer(self, didClose: nil)
            uiDelegate?.bearer(self, didClose: nil)
        }
    }
    func bearerDidConnect(_ bearer: Bearer) {
        if !isOpen, let delegate = delegate as? GattBearerDelegate { delegate.bearerDidConnect(bearer) }
        if !isOpen, let delegate = uiDelegate as? GattBearerDelegate { delegate.bearerDidConnect(bearer) }
    }
    func bearerDidDiscoverServices(_ bearer: Bearer) {
        if !isOpen, let delegate = delegate as? GattBearerDelegate { delegate.bearerDidDiscoverServices(bearer) }
        if !isOpen, let delegate = uiDelegate as? GattBearerDelegate { delegate.bearerDidDiscoverServices(bearer) }
    }
    func bearer(_ bearer: Bearer, didDeliverData data: Data, ofType type: PduType) {
        dataDelegate?.bearer(self, didDeliverData: data, ofType: type)
    }
}
