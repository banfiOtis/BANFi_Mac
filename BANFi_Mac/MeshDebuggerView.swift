import SwiftUI
import NordicMesh

struct MeshDebuggerView: View {
    @StateObject private var debugger = MeshDebugger()
    @State private var address = ""
    @State private var opcode = ""
    @State private var payload = ""
    @State private var ttl = "5"
    @State private var isConfig = false
    @State private var filter = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Mesh Debugger").font(.title2).bold()
                Spacer()
                Text(debugger.status).foregroundStyle(.secondary)
            }

            HStack {
                Button(debugger.isScanning ? "Stop Scan" : "Scan Unprovisioned") {
                    debugger.isScanning ? debugger.stopScan() : debugger.startScan()
                }
                Button("Node Reset") { debugger.nodeReset() }
                    .disabled(debugger.nodeAddress == nil)
                Button("重建 Network") { debugger.resetNetwork() }
            }

            if !debugger.devices.isEmpty {
                List(debugger.devices) { item in
                    HStack {
                        Text(item.device.name ?? "(no name)")
                        Text(String(item.device.uuid.uuidString.prefix(8)))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(item.rssi) dBm").foregroundStyle(.secondary)
                        Button("Provision") { debugger.provision(item) }
                    }
                }
                .frame(minHeight: 60, maxHeight: 120)
            }

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Address")
                    TextField("hex, e.g. 0002", text: $address).frame(width: 160)
                    Text("OP Code")
                    TextField("hex, e.g. 8201", text: $opcode).frame(width: 160)
                }
                GridRow {
                    Text("Payload")
                    TextField("hex, may be empty", text: $payload).frame(width: 160)
                    Text("TTL")
                    TextField("5", text: $ttl).frame(width: 60)
                }
            }

            HStack {
                Toggle("Config Message", isOn: $isConfig)
                Spacer()
                Button("Send") {
                    debugger.send(addressHex: address, opcodeHex: opcode,
                                  payloadHex: payload, ttlText: ttl, isConfig: isConfig)
                }
                .keyboardShortcut(.defaultAction)
            }

            HStack {
                TextField("Filter", text: $filter)
                Button("Clear") { debugger.clearLog() }
            }

            List(filteredLog, id: \.self) { line in
                Text(line).font(.system(.caption, design: .monospaced))
            }
            .frame(minHeight: 160)
        }
        .padding()
        .onAppear { debugger.setup() }
        .onChange(of: debugger.nodeAddress) { _, addr in
            if let addr { address = String(addr.dropFirst(2)) }
        }
    }

    private var filteredLog: [String] {
        filter.isEmpty ? debugger.log : debugger.log.filter { $0.contains(filter) }
    }
}
