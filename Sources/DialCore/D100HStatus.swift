enum D100HConnection: String, Codable, Sendable {
    case stopped
    case waitingForBluetooth
    case unauthorized
    case bluetoothOff
    case unsupported
    case searching
    case connecting
    case connected
}

struct D100HStatus: Equatable, Codable, Sendable {
    var connection: D100HConnection
    var deviceName: String? = nil
    var batteryLevel: Int? = nil
    var charging: Bool? = nil
    var haptics: Bool? = nil
    var sleepSeconds: UInt16? = nil
    var firmwareVersion: String? = nil
    var pendingHaptics: Bool? = nil
    var hapticsUpdateFailed: Bool? = nil
}
