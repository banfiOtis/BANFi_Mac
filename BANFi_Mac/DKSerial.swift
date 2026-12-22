import Foundation
import Combine
import Darwin

/// Controls the nRF5340 DK beacon broadcaster over USB serial.
/// Protocol: "P" -> PONG, "B <uuid32hex> <major> <minor>" -> OK, "S" -> OK
@MainActor
final class DKSerial: ObservableObject {
    @Published var log: [String] = []
    @Published var connectedPort: String?
    @Published var isBroadcasting = false

    private var fd: Int32 = -1

    func appendLog(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        log.append("[\(f.string(from: Date()))] \(s)")
    }

    func connect() {
        disconnect()
        let ports = ((try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? [])
            .filter { $0.hasPrefix("cu.usbmodem") }
            .sorted()
            .map { "/dev/\($0)" }
        appendLog("Serial ports: \(ports.isEmpty ? "none" : ports.joined(separator: ", "))")
        for port in ports {
            if openPort(port) {
                if let reply = sendAndWait("P", timeout: 1.5), reply.contains("PONG") {
                    connectedPort = port
                    appendLog("DK connected on \(port), reply: \(reply)")
                    return
                }
                appendLog("\(port): no PONG, trying next")
                close(fd); fd = -1
            } else {
                appendLog("\(port): open failed errno \(errno)")
            }
        }
        appendLog("DK not found on any serial port")
    }

    func broadcast(uuidHex: String, major: UInt16, minor: UInt16) {
        guard fd >= 0 else { appendLog("Not connected"); return }
        let cmd = "B \(uuidHex) \(major) \(minor)"
        if let reply = sendAndWait(cmd, timeout: 2.0) {
            appendLog("\(cmd) -> \(reply)")
            isBroadcasting = reply.contains("OK")
        } else {
            appendLog("\(cmd) -> no reply")
        }
    }

    /// iOS OEM flow: enable beacon, then target beacon, then stop.
    /// Most commands use 1s each; product self test uses 2s each.
    func sendBeaconCommand(_ command: BanfiBeaconCommand, target: UUID?, seconds: Double = 1) {
        guard fd >= 0 else { appendLog("Not connected"); return }
        stopWorkItem?.cancel()
        let enable = BanfiBeacon.enable(target: target)
        Task { @MainActor in
            self.broadcast(uuidHex: enable.uuidHex, major: enable.major, minor: enable.minor)
            self.appendLog("\(enable.label) \(seconds)s")
            try? await Task.sleep(for: .seconds(seconds))
            self.broadcast(uuidHex: command.uuidHex, major: command.major, minor: command.minor)
            self.appendLog("\(command.label) \(seconds)s")
            try? await Task.sleep(for: .seconds(seconds))
            self.stopBroadcast()
            self.appendLog("\(command.label) done")
        }
    }

    private var stopWorkItem: DispatchWorkItem?

    /// Slider/boundary flow: broadcast immediately, stop 1s after last change.
    func sendBoundaryCommand(_ command: BanfiBeaconCommand) {
        guard fd >= 0 else { return }
        broadcast(uuidHex: command.uuidHex, major: command.major, minor: command.minor)
        appendLog(command.label)
        stopWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.stopBroadcast() }
        }
        stopWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: item)
    }

    func broadcastTest() {
        guard fd >= 0 else { appendLog("Not connected"); return }
        if let reply = sendAndWait("T", timeout: 2.0) {
            appendLog("T (test packet) -> \(reply)")
            isBroadcasting = reply.contains("OK")
        } else {
            appendLog("T -> no reply")
        }
    }

    func stopBroadcast() {
        guard fd >= 0 else { return }
        if let reply = sendAndWait("S", timeout: 2.0) {
            appendLog("S -> \(reply)")
            if reply.contains("OK") { isBroadcasting = false }
        }
    }

    func disconnect() {
        if fd >= 0 { close(fd); fd = -1 }
        connectedPort = nil
        isBroadcasting = false
    }

    private func openPort(_ path: String) -> Bool {
        fd = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { return false }
        var tio = termios()
        tcgetattr(fd, &tio)
        cfsetispeed(&tio, speed_t(B115200))
        cfsetospeed(&tio, speed_t(B115200))
        tio.c_cflag |= tcflag_t(CS8 | CREAD | CLOCAL)
        tio.c_cflag &= ~tcflag_t(PARENB | CSTOPB | CRTSCTS)
        tio.c_lflag &= ~tcflag_t(ICANON | ECHO | ECHOE | ISIG)
        tio.c_iflag &= ~tcflag_t(IXON | IXOFF | IXANY | ICRNL)
        tio.c_oflag &= ~tcflag_t(OPOST)
        tio.c_cc.16 = 0
        tio.c_cc.17 = 10
        tcsetattr(fd, TCSANOW, &tio)
        tcflush(fd, TCIOFLUSH)
        return true
    }

    private func sendAndWait(_ command: String, timeout: TimeInterval) -> String? {
        let bytes = Array((command + "\n").utf8)
        let written = bytes.withUnsafeBufferPointer { write(fd, $0.baseAddress, bytes.count) }
        guard written == bytes.count else { return nil }
        var buffer = Data()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            var readSet = fd_set()
            fdSet(fd, &readSet)
            var tv = timeval(tv_sec: 0, tv_usec: 200_000)
            let ready = select(fd + 1, &readSet, nil, nil, &tv)
            if ready > 0 {
                var chunk = [UInt8](repeating: 0, count: 256)
                let n = read(fd, &chunk, chunk.count)
                if n > 0 {
                    buffer.append(contentsOf: chunk[0..<n])
                    if let s = String(data: buffer, encoding: .utf8), s.contains("\n") {
                        return s.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            }
        }
        if let s = String(data: buffer, encoding: .utf8), !s.isEmpty {
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private func fdSet(_ fd: Int32, _ set: inout fd_set) {
        let intOffset = Int(fd) / 32
        let bitOffset = Int(fd) % 32
        withUnsafeMutablePointer(to: &set.fds_bits) { ptr in
            ptr.withMemoryRebound(to: Int32.self, capacity: 32) { ints in
                ints[intOffset] |= Int32(1) << Int32(bitOffset)
            }
        }
    }
}
