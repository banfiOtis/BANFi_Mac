import SwiftUI

struct PowerOutputView: View {
    @ObservedObject var dk: DKSerial
    @StateObject private var scanner = DeviceScanner()
    @State private var selected: ScannedDevice?
    @State private var cvdOn = false
    @State private var watts = ["50", "", "", "", ""]
    @State private var showEveryoneConfirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Power Output").font(.title2).bold()

            HStack {
                Text("Target:")
                if let selected {
                    Text("\(selected.name)")
                    Text(selected.id.uuidString)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button("Everyone") { self.selected = nil }
                } else {
                    Text("Everyone")
                }
                Spacer()
                Button(scanner.isScanning ? "Stop Scan" : "Scan") {
                    scanner.isScanning ? scanner.stop() : scanner.start()
                }
            }

            if scanner.isScanning || !scanner.devices.isEmpty {
                List(scanner.devices) { device in
                    Button {
                        selected = device
                        scanner.stop()
                    } label: {
                        HStack {
                            Text(device.name)
                            Spacer()
                            Text("\(device.rssi) dBm").foregroundStyle(.secondary)
                            Text(device.id.uuidString.prefix(8))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .frame(minHeight: 100, maxHeight: 160)
            }

            Toggle("CVD", isOn: $cvdOn)

            HStack(spacing: 10) {
                ForEach(0..<(cvdOn ? 5 : 1), id: \.self) { i in
                    HStack(spacing: 4) {
                        TextField("W", text: $watts[i]).frame(width: 60)
                        Text("W").foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("SET") {
                    if selected == nil {
                        showEveryoneConfirm = true
                    } else {
                        send()
                    }
                }
                .disabled(dk.connectedPort == nil)
                .keyboardShortcut(.defaultAction)
            }

            if dk.connectedPort == nil {
                Text("先在 DK 控制頁連接 DK").foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .confirmationDialog("Broadcast Power Output Beacon", isPresented: $showEveryoneConfirm) {
            Button("Sure") { send() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("沒有選裝置，會廣播給 Everyone。")
        }
    }

    private func send() {
        let target = selected?.id
        if cvdOn {
            let values = watts.map { Int($0) ?? 0 }
            dk.sendBeaconCommand(BanfiBeacon.powerOutputCVD(watts: values, target: target), target: target)
        } else if let watt = Int(watts[0]) {
            dk.sendBeaconCommand(BanfiBeacon.powerOutput(watt: watt, target: target), target: target)
        }
    }
}
