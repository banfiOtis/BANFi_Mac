import Foundation

/// Banfi beacon command encoding, ported from IOS-BANFi-Mesh BanfiBeacon.swift.
/// UUID bytes: "banfi" (5) + target (8) + opcode (1) + payload (2).
/// No target = FF...FF (Everyone). Extra data goes in major/minor.
struct BanfiBeaconCommand {
    var uuidHex: String   // 32 hex chars, no dashes
    var major: UInt16
    var minor: UInt16
    var label: String
}

enum BanfiBeacon {
    static func uuidHex(target: UUID?, opcode: UInt8, payload: [UInt8]) -> String {
        var bytes: [UInt8] = Array("banfi".utf8)
        if let target {
            let hex = target.uuidString.replacingOccurrences(of: "-", with: "")
            var idx = hex.startIndex
            for _ in 0..<8 {
                let next = hex.index(idx, offsetBy: 2)
                bytes.append(UInt8(hex[idx..<next], radix: 16) ?? 0)
                idx = next
            }
        } else {
            bytes.append(contentsOf: [UInt8](repeating: 0xFF, count: 8))
        }
        bytes.append(opcode)
        bytes.append(contentsOf: (payload + [0, 0]).prefix(2))
        return bytes.map { String(format: "%02X", $0) }.joined()
    }

    /// OP_ENABLE 00, payload "ON" (4F 4E). Sent for 1s before the real command,
    /// matching OEMPowerOutViewController.broadcastingBeacon flow.
    static func enable(target: UUID?) -> BanfiBeaconCommand {
        BanfiBeaconCommand(uuidHex: uuidHex(target: target, opcode: 0x00, payload: [0x4F, 0x4E]),
                           major: 0, minor: 0, label: "Enable")
    }

    /// OP_POWER_OUTPUT 03, payload = watt UInt16 big-endian.
    static func powerOutput(watt: Int, target: UUID?) -> BanfiBeaconCommand {
        let w = UInt16(clamping: watt)
        return BanfiBeaconCommand(uuidHex: uuidHex(target: target, opcode: 0x03,
                                                   payload: [UInt8(w >> 8), UInt8(w & 0xFF)]),
                                  major: 0, minor: 0, label: "Power Output \(w)W")
    }

    private static func u16(_ v: Int) -> [UInt8] {
        let x = UInt16(clamping: v)
        return [UInt8(x >> 8), UInt8(x & 0xFF)]
    }

    /// OP_LIGHTING_CHANGE 02, payload = productIdentifier.
    static func lightingChange(pid: UInt16, target: UUID?) -> BanfiBeaconCommand {
        BanfiBeaconCommand(uuidHex: uuidHex(target: target, opcode: 0x02, payload: u16(Int(pid))),
                           major: 0, minor: 0, label: "Lighting Change pid=\(String(format: "%04X", pid))")
    }

    /// Dimmer min 0C / max 0D / output 0B: payload = idx + type, major = value (percent x100).
    static func dimmer(opcode: UInt8, value: Int, idx: Int, type: Int, target: UUID?, label: String) -> BanfiBeaconCommand {
        BanfiBeaconCommand(uuidHex: uuidHex(target: target, opcode: opcode,
                                            payload: [UInt8(clamping: idx), UInt8(clamping: type)]),
                           major: UInt16(clamping: value), minor: 0, label: label)
    }

    /// OP_DIMMER_STORE_BOUNDARY 0E: payload = idx + type, major = min, minor = max.
    static func dimmerStoreBoundary(idx: Int, type: Int, min: Int, max: Int, target: UUID?) -> BanfiBeaconCommand {
        BanfiBeaconCommand(uuidHex: uuidHex(target: target, opcode: 0x0E,
                                            payload: [UInt8(clamping: idx), UInt8(clamping: type)]),
                           major: UInt16(clamping: min), minor: UInt16(clamping: max),
                           label: "Dimmer CH\(idx + 1) Store Boundary")
    }

    /// OP_DIMMER_PIN_ORDER 0F: payload = p0,p1; major = p2<<8|p3; minor = p4<<8.
    static func dimmerPinOrder(_ order: [Int], target: UUID?) -> BanfiBeaconCommand {
        let p = (order + [0, 0, 0, 0, 0]).prefix(5).map { UInt8(clamping: $0) }
        return BanfiBeaconCommand(uuidHex: uuidHex(target: target, opcode: 0x0F, payload: [p[0], p[1]]),
                                  major: UInt16(p[2]) << 8 | UInt16(p[3]),
                                  minor: UInt16(p[4]) << 8,
                                  label: "Pin Order \(Array(p))")
    }

    /// CT min 06 / max 07: payload = value (percent x100). Recall uses fixed 8888.
    static func ct(opcode: UInt8, value: Int, target: UUID?, label: String) -> BanfiBeaconCommand {
        BanfiBeaconCommand(uuidHex: uuidHex(target: target, opcode: opcode, payload: u16(value)),
                           major: 0, minor: 0, label: label)
    }

    static func ctRecall(opcode: UInt8, target: UUID?, label: String) -> BanfiBeaconCommand {
        BanfiBeaconCommand(uuidHex: uuidHex(target: target, opcode: opcode, payload: [0x88, 0x88]),
                           major: 0, minor: 0, label: label)
    }

    /// OP_STORE_BOUNDARY 0A: payload = index, major = min, minor = max.
    static func storeBoundary(index: Int, min: Int, max: Int, target: UUID?) -> BanfiBeaconCommand {
        BanfiBeaconCommand(uuidHex: uuidHex(target: target, opcode: 0x0A, payload: u16(index)),
                           major: UInt16(clamping: min), minor: UInt16(clamping: max),
                           label: "Store Boundary index=\(index)")
    }

    /// OP_SELF_TEST 08: payload = function + 00.
    /// START=0 ADC=1 VIN=2 50W=3 20W=4 50W_SERIES=5 20W_SERIES=6
    static func selfTest(function: Int, target: UUID?, label: String) -> BanfiBeaconCommand {
        BanfiBeaconCommand(uuidHex: uuidHex(target: target, opcode: 0x08,
                                            payload: [UInt8(clamping: function), 0]),
                           major: 0, minor: 0, label: label)
    }

    /// OP_LIGHTING_DIMMER_SELF_TEST 11: payload = mode + 00. 0=ALL, 1=CVD.
    static func lightingDimmerSelfTest(mode: Int, target: UUID?) -> BanfiBeaconCommand {
        BanfiBeaconCommand(uuidHex: uuidHex(target: target, opcode: 0x11,
                                            payload: [UInt8(clamping: mode), 0]),
                           major: 0, minor: 0, label: "Lighting Dimmer Self Test mode=\(mode)")
    }

    /// OP_CVD_POWER_OUTPUT 10, five watt values 1 byte each:
    /// w0,w1 in payload, major = w2<<8|w3, minor = w4<<8.
    static func powerOutputCVD(watts: [Int], target: UUID?) -> BanfiBeaconCommand {
        let w = (watts + [0, 0, 0, 0, 0]).prefix(5).map { UInt8(clamping: $0) }
        return BanfiBeaconCommand(uuidHex: uuidHex(target: target, opcode: 0x10, payload: [w[0], w[1]]),
                                  major: UInt16(w[2]) << 8 | UInt16(w[3]),
                                  minor: UInt16(w[4]) << 8,
                                  label: "Power Output CVD \(Array(w))")
    }
}
