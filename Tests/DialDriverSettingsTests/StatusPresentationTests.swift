import Foundation

func testConnectionTitles() throws {
    let states: [(D100HConnection, String)] = [
        (.stopped, "Driver stopped"),
        (.waitingForBluetooth, "Starting Bluetooth"),
        (.unauthorized, "Bluetooth access required"),
        (.bluetoothOff, "Bluetooth is off"),
        (.unsupported, "Bluetooth unavailable"),
        (.searching, "Searching for D100H"),
        (.connecting, "Connecting to D100H"),
        (.connected, "Connected"),
    ]
    for (connection, label) in states {
        try expect(D100HStatus(connection: connection).connectionTitle == label, "Show the correct status for \(connection)")
    }
    let wired = D100HStatus(connection: .connected, transport: .usb)
    try expectEqual(wired.connectionDetail, "Connected · USB", "Identify the active wired connection")
    let wireless = D100HStatus(connection: .connected, transport: .bluetooth)
    try expectEqual(wireless.connectionDetail, "Connected · Bluetooth", "Identify Bluetooth in Driver Settings")
}

func testMenuBarBattery() throws {
    for status in [D100HStatus(connection: .searching, batteryLevel: 80, charging: true),
                   .init(connection: .connected), .init(connection: .connected, batteryLevel: -1),
                   .init(connection: .connected, batteryLevel: 101)] {
        try expect(MenuBarBattery(status: status) == nil, "Omit missing, stale, or invalid battery values")
    }
    let empty = try unwrap(MenuBarBattery(status: .init(connection: .connected, batteryLevel: 0)), "Show 0%")
    try expect(empty.level == 0 && !empty.charging && empty.summary == "0% battery",
               "Show an empty battery without assuming it is charging")
    let charged = try unwrap(MenuBarBattery(status: .init(connection: .connected, batteryLevel: 100, charging: true)), "Show 100%")
    try expect(charged.level == 100 && charged.charging && charged.summary == "100% battery (Charging)",
               "Keep the charging indicator at 100%")
}
