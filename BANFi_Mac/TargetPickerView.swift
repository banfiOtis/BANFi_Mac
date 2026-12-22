import SwiftUI

struct TargetPickerView: View {
    @Binding var selected: ScannedDevice?
    @StateObject private var scanner = DeviceScanner()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Send Beacon to")
                if let selected {
                    Text(selected.name).bold()
                    Text(selected.id.uuidString)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button("Everyone") { self.selected = nil }
                } else {
                    Text("Everyone").bold()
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
                            Text(String(device.id.uuidString.prefix(8)))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .frame(minHeight: 80, maxHeight: 140)
            }
        }
    }
}
