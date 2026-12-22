import SwiftUI

struct ContentView: View {
    @StateObject private var dk = DKSerial()

    var body: some View {
        TabView {
            PowerOutputView(dk: dk)
                .tabItem { Label("Power Output", systemImage: "bolt") }
            LightingSettingsView(dk: dk)
                .tabItem { Label("Lighting Settings", systemImage: "lightbulb") }
            ProductTestingView(dk: dk)
                .tabItem { Label("產品測試", systemImage: "checkmark.seal") }
            MeshDebuggerView()
                .tabItem { Label("Mesh Debugger", systemImage: "ant") }
            DKControlView(dk: dk)
                .tabItem { Label("DK 控制", systemImage: "cable.connector") }
        }
        .frame(minWidth: 680, minHeight: 640)
    }
}

struct DKControlView: View {
    @ObservedObject var dk: DKSerial
    @StateObject private var spike = BeaconSpike()
    @StateObject private var ranging = BeaconRanging()
    @State private var uuidText = "62616E66-69FF-FFFF-FFFF-FFFFFF030032"
    @State private var majorText = "0"
    @State private var minorText = "0"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("DK Beacon 控制")
                .font(.title2).bold()
            Text("透過 USB serial 控制 nRF5340 DK 廣播 iBeacon 指令。預設值是 Power Output 廣播 50W。")
                .foregroundStyle(.secondary)

            HStack {
                Text("UUID").frame(width: 50, alignment: .leading)
                TextField("UUID", text: $uuidText)
                    .font(.system(.body, design: .monospaced))
            }
            HStack {
                Text("Major").frame(width: 50, alignment: .leading)
                TextField("Major", text: $majorText).frame(width: 80)
                Text("Minor")
                TextField("Minor", text: $minorText).frame(width: 80)
                Spacer()
                if let port = dk.connectedPort {
                    Label(port, systemImage: "cable.connector")
                        .foregroundStyle(.green)
                } else {
                    Text("DK 未連接").foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                Button("連接 DK") { dk.connect() }
                Button("DK 廣播") {
                    let hex = uuidText.replacingOccurrences(of: "-", with: "")
                    dk.broadcast(uuidHex: hex,
                                 major: UInt16(majorText) ?? 0,
                                 minor: UInt16(minorText) ?? 0)
                }
                .disabled(dk.connectedPort == nil)
                Button("測試封包") { dk.broadcastTest() }
                    .disabled(dk.connectedPort == nil)
                Button("DK 停止") { dk.stopBroadcast() }
                    .disabled(!dk.isBroadcasting)
                if dk.isBroadcasting {
                    Label("Broadcasting", systemImage: "dot.radiowaves.left.and.right")
                        .foregroundStyle(.green)
                }
                Spacer()
                Button(ranging.isRanging ? "停止驗證" : "驗證廣播 (Ranging)") {
                    if ranging.isRanging {
                        ranging.stop()
                    } else if let uuid = UUID(uuidString: uuidText) {
                        ranging.start(uuid: uuid)
                    }
                }
            }

            List(dk.log, id: \.self) { line in
                Text(line)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
            .frame(minHeight: 100)

            List(ranging.log, id: \.self) { line in
                Text(line)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
            .frame(minHeight: 80)

            Divider()

            Text("macOS 廣播 Spike（已確認不可行，保留參考）")
                .font(.headline)
            HStack(spacing: 10) {
                Button("Path A") { start(path: 0) }
                Button("Path B") { start(path: 1) }
                Button("Path C") { start(path: 2) }
                Button("Scan") { spike.startScan() }
                Button("Stop Scan") { spike.stopScan() }
                Button("Stop") { spike.stop() }
                    .disabled(!spike.isAdvertising)
                Text("Bluetooth: \(spike.stateText)")
                    .foregroundStyle(.secondary)
            }
            List(spike.log, id: \.self) { line in
                Text(line)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
        .padding()
        .frame(minWidth: 680, minHeight: 640)
    }

    private func start(path: Int) {
        guard let uuid = UUID(uuidString: uuidText.trimmingCharacters(in: .whitespaces)) else {
            spike.appendLog("Invalid UUID: \(uuidText)")
            return
        }
        let major = UInt16(majorText) ?? 0
        let minor = UInt16(minorText) ?? 0
        switch path {
        case 0: spike.startViaBeaconRegion(uuid: uuid, major: major, minor: minor)
        case 1: spike.startViaManufacturerData(uuid: uuid, major: major, minor: minor)
        default: spike.startViaAppleBeaconKey(uuid: uuid, major: major, minor: minor)
        }
    }
}

#Preview {
    ContentView()
}
