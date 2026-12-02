import Foundation

extension D100HStatus {
    var connectionTitle: String {
        switch connection {
        case .stopped: String(localized: "Driver stopped")
        case .waitingForBluetooth: String(localized: "Starting Bluetooth")
        case .unauthorized: String(localized: "Bluetooth access required")
        case .bluetoothOff: String(localized: "Bluetooth is off")
        case .unsupported: String(localized: "Bluetooth unavailable")
        case .searching: String(localized: "Searching for D100H")
        case .connecting: String(localized: "Connecting to D100H")
        case .connected: String(localized: "Connected")
        }
    }
}

struct MenuBarBattery {
    let level: Int
    let charging: Bool

    init?(status: D100HStatus) {
        guard status.connection == .connected, let level = status.batteryLevel,
              (0...100).contains(level) else { return nil }
        self.level = level
        charging = status.charging == true
    }

    var percentage: String { (Double(level) / 100).formatted(.percent) }

    var summary: String {
        charging ? String(localized: "\(percentage) battery (Charging)") : String(localized: "\(percentage) battery")
    }
}
