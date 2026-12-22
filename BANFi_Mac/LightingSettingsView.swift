import SwiftUI

struct LightingProduct: Identifiable, Hashable {
    var name: String
    var pid: UInt16
    var id: UInt16 { pid }
}

/// Same product list/order as OEMLightingViewController.products.
let lightingProducts: [LightingProduct] = [
    .init(name: "BANFi Lighting LPWR", pid: 0x0C31),
    .init(name: "BANFi Lighting LPWR CTL", pid: 0x0C32),
    .init(name: "BANFi Lighting Street", pid: 0x0C41),
    .init(name: "BANFi Lighting Street CTL", pid: 0x0C42),
    .init(name: "BANFi Lighting Street Bridge", pid: 0x0C43),
    .init(name: "BANFi Lighting Street Bridge CTL", pid: 0x0C44),
    .init(name: "BANFi Light CCD CTL", pid: 0x0C51),
    .init(name: "BANFi Light CCD 1", pid: 0x0C55),
    .init(name: "BANFi Light CCD 2", pid: 0x0C57),
    .init(name: "BANFi Light CVD CTL", pid: 0x0C71),
    .init(name: "BANFi Light CVD CTL dual", pid: 0x0C73),
    .init(name: "BANFi Light CVD CTL+", pid: 0x0C75),
    .init(name: "BANFi Light CVD CTL dual+", pid: 0x0C77),
    .init(name: "BANFi Light CVD 1ch", pid: 0x0C81),
    .init(name: "BANFi Light CVD 2ch", pid: 0x0C83),
    .init(name: "BANFi Light CVD 3ch", pid: 0x0C87),
    .init(name: "BANFi Light CVD 4ch", pid: 0x0C8F),
    .init(name: "BANFi Light CVD 5ch", pid: 0x0C9F),
    .init(name: "BANFi Light CVD 5ch 0-10V", pid: 0x0CDF),
    .init(name: "BANFi Light CVD HSL 5", pid: 0x0C61),
    .init(name: "BANFi Light CCD 4OS", pid: 0x0CAF),
    .init(name: "BANFi Light CVD HSL 4+", pid: 0x0C65),
    .init(name: "BANFi Light CCD CTL dual", pid: 0x0CA3),
]

struct LightingSettingsView: View {
    @ObservedObject var dk: DKSerial
    @State private var selected: ScannedDevice?
    @State private var productIndex = 3
    @State private var showPinOrder = false
    @State private var mins = [Double](repeating: 0, count: 5)
    @State private var maxs = [Double](repeating: 100, count: 5)
    @State private var outputs = [Double](repeating: 0, count: 5)
    @State private var types = [Int](repeating: 0, count: 5)
    @State private var ctMin = 0.0
    @State private var ctMax = 100.0

    private var target: UUID? { selected?.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Lighting Settings").font(.title2).bold()
                TargetPickerView(selected: $selected)

                HStack {
                    Picker("Product", selection: $productIndex) {
                        ForEach(lightingProducts.indices, id: \.self) { i in
                            Text(lightingProducts[i].name).tag(i)
                        }
                    }
                    .frame(maxWidth: 360)
                    Button("SET") {
                        let p = lightingProducts[productIndex]
                        dk.sendBeaconCommand(BanfiBeacon.lightingChange(pid: p.pid, target: target), target: target)
                    }
                    Button("Pin order of light dimmer") { showPinOrder = true }
                }

                ForEach(0..<5, id: \.self) { ch in
                    channelSection(ch)
                }

                GroupBox("Color Temperature") {
                    VStack(alignment: .leading, spacing: 8) {
                        sliderRow(label: "Warm", value: $ctMin, step: 0.1) { v in
                            dk.sendBoundaryCommand(BanfiBeacon.ct(opcode: 0x06, value: Int(v * 100), target: target,
                                                                  label: "CT Min \(v)%"))
                        }
                        sliderRow(label: "Cold", value: $ctMax, step: 1) { v in
                            dk.sendBoundaryCommand(BanfiBeacon.ct(opcode: 0x07, value: Int(v * 100), target: target,
                                                                  label: "CT Max \(v)%"))
                        }
                        HStack {
                            Button("Broadcast Warm Color") {
                                dk.sendBoundaryCommand(BanfiBeacon.ctRecall(opcode: 0x06, target: target, label: "CT Min Recall"))
                            }
                            Button("Broadcast Cold Color") {
                                dk.sendBoundaryCommand(BanfiBeacon.ctRecall(opcode: 0x07, target: target, label: "CT Max Recall"))
                            }
                            Spacer()
                            Button("Save") {
                                dk.sendBeaconCommand(BanfiBeacon.storeBoundary(index: 1, min: Int(ctMin * 100),
                                                                               max: Int(ctMax * 100), target: target),
                                                     target: target)
                            }
                        }
                    }
                    .padding(4)
                }

                GroupBox("Self Test") {
                    HStack(spacing: 10) {
                        selfTestButton("Start", function: 0)
                        selfTestButton("ADC", function: 1)
                        selfTestButton("Vin", function: 2)
                        selfTestButton("50W", function: 3)
                        selfTestButton("20W", function: 4)
                        selfTestButton("Test 50W Series", function: 5)
                        selfTestButton("Test 25W Series", function: 6)
                    }
                    .padding(4)
                }

                if dk.connectedPort == nil {
                    Text("先在 DK 控制頁連接 DK").foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .sheet(isPresented: $showPinOrder) {
            PinOrderView { order in
                dk.sendBeaconCommand(BanfiBeacon.dimmerPinOrder(order, target: target), target: target)
            }
        }
    }

    private func channelSection(_ ch: Int) -> some View {
        GroupBox("Dimmer CH \(ch + 1)") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Type")
                    Picker("", selection: $types[ch]) {
                        Text("Exponential").tag(0)
                        Text("Linear").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                    Spacer()
                    Button("Save") {
                        dk.sendBeaconCommand(BanfiBeacon.dimmerStoreBoundary(idx: ch, type: types[ch],
                                                                             min: Int(mins[ch] * 100),
                                                                             max: Int(maxs[ch] * 100), target: target),
                                             target: target)
                    }
                }
                sliderRow(label: "Min", value: $mins[ch], step: 0.1) { v in
                    dk.sendBoundaryCommand(BanfiBeacon.dimmer(opcode: 0x0C, value: Int(v * 100), idx: ch,
                                                              type: types[ch], target: target,
                                                              label: "Dimmer CH\(ch + 1) Min \(v)%"))
                }
                sliderRow(label: "Max", value: $maxs[ch], step: 1) { v in
                    dk.sendBoundaryCommand(BanfiBeacon.dimmer(opcode: 0x0D, value: Int(v * 100), idx: ch,
                                                              type: types[ch], target: target,
                                                              label: "Dimmer CH\(ch + 1) Max \(v)%"))
                }
                sliderRow(label: "Output level", value: $outputs[ch], step: 1) { v in
                    dk.sendBoundaryCommand(BanfiBeacon.dimmer(opcode: 0x0B, value: Int(v * 100), idx: ch,
                                                              type: types[ch], target: target,
                                                              label: "Dimmer CH\(ch + 1) Output \(v)%"))
                }
            }
            .padding(4)
        }
    }

    private func selfTestButton(_ title: String, function: Int) -> some View {
        Button(title) {
            dk.sendBeaconCommand(BanfiBeacon.selfTest(function: function, target: target, label: "Self Test \(title)"),
                                 target: target)
        }
    }

    private func sliderRow(label: String, value: Binding<Double>, step: Double,
                           onSend: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(label).frame(width: 90, alignment: .leading)
            Slider(value: value, in: 0...100, step: step) { editing in
                if !editing { onSend(value.wrappedValue) }
            }
            .onChange(of: value.wrappedValue) { _, v in onSend(v) }
            Text("\(value.wrappedValue, specifier: "%.1f")%")
                .frame(width: 60, alignment: .trailing)
                .monospacedDigit()
        }
    }
}

/// Pin order dialog: drag channels to reorder, choose channel count 1-5.
/// Result mapping matches OptionDialogViewController.handleDone.
struct PinOrderView: View {
    var onDone: ([Int]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var options = [1, 2, 3, 4, 5]
    @State private var channelCount = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Pin order of light dimmer").font(.headline)
            List {
                ForEach(options.indices, id: \.self) { i in
                    Text(options[i] <= channelCount ? "Channel \(options[i])" : "none")
                }
                .onMove { options.move(fromOffsets: $0, toOffset: $1) }
            }
            .frame(height: 220)
            HStack {
                Stepper("Channels: \(channelCount)", value: $channelCount, in: 1...5)
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Done") {
                    var result = [Int](repeating: 0, count: 5)
                    for (index, channel) in options.enumerated() where channel <= channelCount {
                        result[channel - 1] = index + 1
                    }
                    onDone(result)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 340)
    }
}
