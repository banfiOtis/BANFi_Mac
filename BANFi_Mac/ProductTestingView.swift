import SwiftUI

struct ProductTestingView: View {
    @ObservedObject var dk: DKSerial
    @State private var selected: ScannedDevice?
    @State private var outputs = [Double](repeating: 0, count: 5)

    private var target: UUID? { selected?.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("產品測試").font(.title2).bold()
            TargetPickerView(selected: $selected)

            ForEach(0..<5, id: \.self) { ch in
                HStack {
                    Text("通道\(ch + 1) level").frame(width: 110, alignment: .leading)
                    Slider(value: $outputs[ch], in: 0...100, step: 1)
                        .onChange(of: outputs[ch]) { _, v in
                            dk.sendBoundaryCommand(BanfiBeacon.dimmer(opcode: 0x0B, value: Int(v * 100),
                                                                      idx: ch, type: 0, target: target,
                                                                      label: "Dimmer CH\(ch + 1) Output \(v)%"))
                        }
                    Text("\(Int(outputs[ch]))%")
                        .frame(width: 50, alignment: .trailing)
                        .monospacedDigit()
                }
            }

            HStack {
                Spacer()
                Button("Start Self Test") {
                    dk.sendBeaconCommand(BanfiBeacon.lightingDimmerSelfTest(mode: 1, target: target),
                                         target: target, seconds: 2)
                }
                .controlSize(.large)
                Spacer()
            }

            if dk.connectedPort == nil {
                Text("先在 DK 控制頁連接 DK").foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
    }
}
