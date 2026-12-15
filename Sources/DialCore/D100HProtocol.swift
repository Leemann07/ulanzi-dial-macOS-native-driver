import Foundation

enum D100HControl: UInt8, CaseIterable, Codable, Sendable {
    case topLeft = 0x01
    case topMiddle = 0x02
    case topRight = 0x03
    case upperLeft = 0x04
    case upperRight = 0x05
    case lowerLeft = 0x06
    case dialPress = 0x07
    case lowerRight = 0x08
    case counterclockwise = 0x09
    case clockwise = 0x0a
    case heldCounterclockwise = 0x0b
    case heldClockwise = 0x0c

    var isRotation: Bool {
        rawValue >= D100HControl.counterclockwise.rawValue
    }

    var supportsHold: Bool {
        !isRotation && self != .dialPress
    }

    var displayName: String {
        switch self {
        case .topLeft: String(localized: "Top Left", comment: "D100H top-face button at the left.")
        case .topMiddle: String(localized: "Top Middle", comment: "D100H top-face button in the middle.")
        case .topRight: String(localized: "Top Right", comment: "D100H top-face button at the right.")
        case .upperLeft: String(localized: "Upper Left", comment: "D100H upper button on the left side.")
        case .upperRight: String(localized: "Upper Right", comment: "D100H upper button on the right side.")
        case .lowerLeft: String(localized: "Lower Left", comment: "D100H lower button on the left side.")
        case .lowerRight: String(localized: "Lower Right", comment: "D100H lower button on the right side.")
        case .dialPress: String(localized: "Dial Click")
        case .counterclockwise: String(localized: "Turn Counterclockwise")
        case .clockwise: String(localized: "Turn Clockwise")
        case .heldCounterclockwise: String(localized: "Press and Turn Counterclockwise")
        case .heldClockwise: String(localized: "Press and Turn Clockwise")
        }
    }
}

enum D100HPhase: Equatable, Sendable {
    case down
    case up
    case step
}

struct D100HEvent: Equatable, Sendable {
    let control: D100HControl
    let phase: D100HPhase
}

enum D100HTransport: String, Codable, Sendable {
    case bluetooth, usb

    // The wired vendor interface uses 64-byte HID reports without a report ID byte.
    var packetSize: Int {
        switch self {
        case .bluetooth: 20
        case .usb: 64
        }
    }
}

// Timer properties on settings page 1. Both use signed 32-bit seconds, with zero disabling the timer.
enum D100HTimer: UInt8, CaseIterable, Codable, Hashable, Sendable {
    case standby = 0x2c
    case sleep = 0x42
}

// Bluetooth captures from kriomant/ulanzi-d100h, wired framing from rGnng/UlanziD100HProtocol.
// The dial sends a synthetic down/up pair when a knob click is released.
enum D100HProtocol {
    enum Command {
        case heartbeat
        case readBattery
        case readFirmwareVersion
        case readHaptics
        case setHaptics(Bool)
        case readTimer(D100HTimer)
        case setTimer(D100HTimer, seconds: UInt32)

        var packet: Data { packet(for: .bluetooth) }

        func packet(for transport: D100HTransport) -> Data {
            var prefix: [UInt8]
            switch self {
            case .heartbeat: prefix = [0x06, 0x01, 0x23, 0x00, 0x01]
            case .readBattery: prefix = [0x01, 0x01, 0x02, 0x01]
            case .readFirmwareVersion: prefix = [0x01, 0x04, 0x04, 0x01]
            case .readHaptics: prefix = [0x01, 0x06, 0x40, 0x01]
            case .setHaptics(let enabled): prefix = [0x01, 0x06, 0x40, 0x04, enabled ? 0xff : 0x00]
            case .readTimer(let timer): prefix = [0x01, 0x01, timer.rawValue, 0x01]
            case .setTimer(let timer, let seconds):
                prefix = [0x01, 0x01, timer.rawValue, 0x02, 0, 0, 0, 0]
                write(seconds, to: &prefix, at: 4)
            }
            var packet = [UInt8](repeating: 0, count: transport.packetSize)
            packet.replaceSubrange(prefix.indices, with: prefix)
            transform(&packet, encrypting: true)
            return Data(packet)
        }
    }

    enum Message: Equatable {
        case event(D100HEvent)
        case heartbeat
        case battery(level: Int, charging: Bool?)
        case firmwareVersion(String)
        case haptics(Bool)
        case hapticsAcknowledged(Bool)
        case timer(D100HTimer, seconds: UInt32)
        case timerAcknowledged(D100HTimer, seconds: UInt32)
    }

    private static let delta: UInt32 = 0x9e3779b9
    private static let key: (UInt32, UInt32, UInt32, UInt32) = (0xcaa5baca, 0xbc2a8a6d, 0xca5a9eba, 0x9bb88bca)

    static func decode(_ wire: Data, transport: D100HTransport = .bluetooth) -> Message? {
        guard wire.count == transport.packetSize else { return nil }
        var packet = Array(wire)
        transform(&packet, encrypting: false)
        // The D100H messages below fit in 20 bytes. Firmware can leave the USB tail uncleared.
        if transport == .usb { packet.removeSubrange(20...) }

        switch (packet[0], packet[1], packet[2], packet[3]) {
        case (let kind, 0x10, let id, let state) where kind == 0x8b || (transport == .usb && kind == 0x0b):
            // Wired dial clicks can carry unrelated data after the first event block.
            let end = transport == .usb ? 8 : packet.count
            guard let control = D100HControl(rawValue: id), packet[4..<end].allSatisfy({ $0 == 0 }) else { return nil }
            if control.isRotation {
                guard state == 0x01 else { return nil }
                return .event(D100HEvent(control: control, phase: .step))
            }
            guard state == 0 || state == 0x01 else { return nil }
            return .event(D100HEvent(control: control, phase: state == 0x01 ? .down : .up))
        case (0x06, 0x01, 0x23, 0x10):
            guard packet[4] <= 1, packet[5...].allSatisfy({ $0 == 0 }) else { return nil }
            return .heartbeat
        case (0x0b, 0x7b, _, _):
            guard packet[4] & 0xe0 == 0, packet[5] <= 100, packet[6...].allSatisfy({ $0 == 0 }) else { return nil }
            return .battery(level: Int(packet[5]), charging: packet[4] & 0x08 != 0)
        case (0x01, 0x01, 0x02, 0x11):
            // The query reply carries two 16-bit fields (voltage, percentage) and a charging byte.
            let level = Int(packet[6]) | (Int(packet[7]) << 8)
            guard level <= 100, packet[8] == 0, packet[9] == 0, packet[10] <= 1,
                  packet[11] & 0xf0 == 0, packet[12...].allSatisfy({ $0 == 0 }) else { return nil }
            return .battery(level: level, charging: packet[10] == 1)
        case (0x01, 0x04, 0x04, 0x11):
            var components = [packet[10], packet[11], packet[12]]
            if packet[18] != 0 { components.append(packet[18]) }
            return .firmwareVersion(components.map(String.init).joined(separator: "."))
        case (0x01, 0x06, 0x40, let response) where response == 0x11 || response == 0x14:
            guard packet[4] == 0 || packet[4] == 0xff, packet[5...].allSatisfy({ $0 == 0 }) else { return nil }
            let enabled = packet[4] == 0xff
            return response == 0x11 ? .haptics(enabled) : .hapticsAcknowledged(enabled)
        case (0x01, 0x01, let property, let response) where response == 0x11 || response == 0x12:
            guard let timer = D100HTimer(rawValue: property), packet[8...].allSatisfy({ $0 == 0 }) else { return nil }
            let seconds = word(packet, at: 4)
            guard seconds <= Int32.max else { return nil }
            return response == 0x11 ? .timer(timer, seconds: seconds) : .timerAcknowledged(timer, seconds: seconds)
        default:
            return nil
        }
    }

    private static func transform(_ packet: inout [UInt8], encrypting: Bool) {
        // Encrypt every full TEA block. Only Bluetooth has a four-byte plaintext tail.
        for offset in stride(from: 0, through: packet.count - 8, by: 8) {
            var left = word(packet, at: offset)
            var right = word(packet, at: offset + 4)
            if encrypting {
                var sum: UInt32 = 0
                for _ in 0..<32 {
                    sum = sum &+ delta
                    left = left &+ mix(right, sum: sum, first: key.0, second: key.1)
                    right = right &+ mix(left, sum: sum, first: key.2, second: key.3)
                }
            } else {
                var sum = delta &* 32
                for _ in 0..<32 {
                    right = right &- mix(left, sum: sum, first: key.2, second: key.3)
                    left = left &- mix(right, sum: sum, first: key.0, second: key.1)
                    sum = sum &- delta
                }
            }
            write(left, to: &packet, at: offset)
            write(right, to: &packet, at: offset + 4)
        }
    }

    private static func mix(_ word: UInt32, sum: UInt32, first: UInt32, second: UInt32) -> UInt32 {
        ((word << 4) &+ first) ^ (word &+ sum) ^ ((word >> 5) &+ second)
    }

    private static func word(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }

    private static func write(_ word: UInt32, to bytes: inout [UInt8], at offset: Int) {
        for byte in 0..<4 {
            bytes[offset + byte] = UInt8(truncatingIfNeeded: word >> (8 * byte))
        }
    }
}
