import Foundation

func hex(_ string: String) throws -> Data {
    try expect(string.count.isMultiple(of: 2), "The fixture needs complete bytes")
    var bytes = Data()
    var start = string.startIndex
    while start < string.endIndex {
        let end = string.index(start, offsetBy: 2)
        bytes.append(try unwrap(UInt8(string[start..<end], radix: 16), "Invalid hexadecimal fixture"))
        start = end
    }
    return bytes
}

// The captured command and response share an encrypted tail.
private let padding = "3890c499a360aaad00000000"
// Independent TEA fixtures follow the unnumbered FFFE descriptor recorded in
// rGnng/UlanziD100HProtocol. Each zero block in a wired report is encrypted.
private let encryptedZeroBlock = "3890c499a360aaad"
let usbPadding = String(repeating: encryptedZeroBlock, count: 7)

func testHeartbeat() throws {
    try expectEqual(D100HProtocol.Command.heartbeat.packet, try hex("24569ef228e145a1" + padding), "Heartbeat command")
    try expectEqual(D100HProtocol.decode(try hex("21f45eb71c3587ab" + padding)), .heartbeat, "Heartbeat response")
    try expectEqual(
        D100HProtocol.decode(try hex("028db3660224d0c7" + padding)),
        .event(D100HEvent(control: .topLeft, phase: .up)),
        "Top left release"
    )
}

func testControlReports() throws {
    // Additional fixtures generated independently using the documented TEA key and packet formats.
    let controls: [(String, D100HControl, D100HPhase)] = [
        ("8e8f5e16ec67281e", .topLeft, .down),
        ("22d73cfa751ffbc7", .topMiddle, .down),
        ("983ae16d833a42a4", .topRight, .down),
        ("3d2e482ac73d9006", .upperLeft, .down),
        ("e6ae57c883933971", .upperRight, .down),
        ("2e426bb625bb36dd", .lowerLeft, .down),
        ("ff79b4421864a3f1", .lowerRight, .down),
        ("838cc9ca145c72ed", .dialPress, .down),
        ("85138e54a3497900", .dialPress, .up),
        ("b06be536dbe92e9d", .counterclockwise, .step),
        ("3edd5f9e876af42c", .clockwise, .step),
        ("014b14c8d0069800", .heldCounterclockwise, .step),
        ("719b15f1c58517fe", .heldClockwise, .step),
    ]
    for (ciphertext, control, phase) in controls {
        let expected = D100HProtocol.Message.event(D100HEvent(control: control, phase: phase))
        try expectEqual(D100HProtocol.decode(try hex(ciphertext + padding)), expected, "Bluetooth \(control) \(phase)")
        try expectEqual(D100HProtocol.decode(try hex(ciphertext + usbPadding), transport: .usb),
                        expected, "USB \(control) \(phase)")
    }
}

func testUSBCommands() throws {
    let commands: [(D100HProtocol.Command, String)] = [
        (.heartbeat, "24569ef228e145a1"),
        (.readBattery, "189309dbea8fc528"),
        (.readFirmwareVersion, "64a41cdb714dd2db"),
        (.readHaptics, "eb5624ed9b6a0643"),
        (.setHaptics(true), "39b056afd36f9abf"),
        (.readTimer(.standby), "2654d8042d6eab04"),
        (.readTimer(.sleep), "8fc69ef022280c7f"),
        (.setTimer(.standby, seconds: 180), "120570e83a6db2cd"),
        (.setTimer(.sleep, seconds: 0), "68c38de3dfd18843"),
    ]
    for (command, firstBlock) in commands {
        let report = command.packet(for: .usb)
        try expectEqual(report, try hex(firstBlock + usbPadding), "Unnumbered 64-byte USB \(command)")
        try expectEqual(D100HProtocol.decode(report, transport: .usb), nil, "Reject an echoed USB \(command)")
        try expectEqual(command.packet(for: .bluetooth), command.packet, "Keep the default Bluetooth \(command)")
    }
}

func testUSBReplies() throws {
    let replies: [(String, D100HProtocol.Message)] = [
        ("21f45eb71c3587ab", .heartbeat),
        ("933ae6fd342ed35b", .event(.init(control: .dialPress, phase: .down))),
        ("17d093bc0746fa16", .event(.init(control: .dialPress, phase: .up))),
        ("c975541f9fc19d9a", .event(.init(control: .clockwise, phase: .step))),
        ("05fb56be2b067f16", .battery(level: 85, charging: true)),
        ("6930a478601957d8", .battery(level: 100, charging: false)),
        ("e93bab12a2c8cdfa", .battery(level: 0, charging: false)),
        ("32291e772d1ff1a4", .haptics(true)),
        ("99bf42ca2354b0af", .hapticsAcknowledged(false)),
        ("29f86c6525248861", .timer(.standby, seconds: 3600)),
        ("a7518bcce92a2144", .timerAcknowledged(.standby, seconds: 180)),
        ("8b5a183e2a6db69a", .timer(.sleep, seconds: 7200)),
        ("2fdbc7669a1aa715", .timerAcknowledged(.sleep, seconds: 0)),
    ]
    for (firstBlock, expected) in replies {
        try expectEqual(D100HProtocol.decode(try hex(firstBlock + usbPadding), transport: .usb), expected,
                        "USB reply \(expected)")
    }
    let version = try hex("91649c55391fb82688f4b5ec145f0417342dcf75b9af351c" + String(repeating: encryptedZeroBlock, count: 5))
    try expectEqual(D100HProtocol.decode(version, transport: .usb), .firmwareVersion("1.4.4"),
                    "A wired firmware reply encrypts the version's third block too")

    // Wired clicks may leave data in subsequent blocks. Do not interpret the tail as another event.
    let click = try hex("838cc9ca145c72ed85138e54a3497900" + String(repeating: encryptedZeroBlock, count: 6))
    try expectEqual(D100HProtocol.decode(click, transport: .usb), .event(.init(control: .dialPress, phase: .down)),
                    "Only the first wired event block is significant")
    let bluetooth = try hex("838cc9ca145c72ed85138e54a349790000000000")
    try expectEqual(D100HProtocol.decode(bluetooth), nil, "Bluetooth event tails must remain zero")
    try expectEqual(D100HProtocol.decode(try hex("933ae6fd342ed35b" + padding)), nil,
                    "The 0B 10 event prefix is specific to USB")

    let tail = try hex("21f45eb71c3587ab" + String(repeating: encryptedZeroBlock, count: 6) + "54a781f63a4f5ac8")
    try expectEqual(D100HProtocol.decode(tail, transport: .usb), .heartbeat,
                    "The D100H can leave the final byte of the USB report uncleared")
    let badHeader = try hex("21f45eb71c3587ab" + encryptedZeroBlock + "86e4a0b53fc4720f"
                            + String(repeating: encryptedZeroBlock, count: 5))
    try expectEqual(D100HProtocol.decode(badHeader, transport: .usb), nil,
                    "Validate all 20 message bytes even when later USB data is ignored")
}

func testUSBBatteryQuery() throws {
    // On 1.4.4 the charging byte precedes the low-battery, power-off and full flags.
    let first = "e65a889df7f0ff51" // 01 01 02 11 8B 10 47 00
    let tail = String(repeating: encryptedZeroBlock, count: 6)
    let charging = try hex(first + "7d191e3f09c59f63" + tail)
    let full = try hex("6930a478601957d8" + "cd12934f938f26be" + tail)
    try expectEqual(D100HProtocol.decode(charging, transport: .usb), .battery(level: 71, charging: true),
                    "Decode charging in a query reply separately from a compact status notice")
    try expectEqual(D100HProtocol.decode(full, transport: .usb), .battery(level: 100, charging: false),
                    "The full flag in a query reply does not mean charging")
    for fields in [
        "c6d9327b09b325f1", // Reserved byte before charging.
        "481138098664abd9", // Charging value 2.
        "1c19bd960b8c1bdb", // Unknown upper flag bits.
        "99e6deb177680009", // Nonzero reserved byte after flags.
    ] {
        try expectEqual(D100HProtocol.decode(try hex(first + fields + tail), transport: .usb), nil,
                        "Reject invalid battery query fields \(fields)")
    }
}

func testUSBInvalidReports() throws {
    let valid = try hex("21f45eb71c3587ab" + usbPadding)
    let bluetooth = try hex("21f45eb71c3587ab" + padding)
    try expectEqual(D100HProtocol.decode(valid), nil, "Reject a USB report on the Bluetooth channel")
    for wire in [bluetooth, valid.dropLast(), Data([0]) + valid, bluetooth + Data(repeating: 0, count: 44)] {
        try expectEqual(D100HProtocol.decode(wire, transport: .usb), nil,
                        "Reject Bluetooth, truncated, numbered and incorrectly padded reports")
    }
    for firstBlock in [
        "dceea96c898f6e8f", // Unknown control.
        "906209c9901acbac", // Nonzero byte inside the first event block.
        "851fd1d9d7c6e020", // Rotation carrying a release state.
        "1866b0c1f4346b2a", // Release on a 0B 10 rotation.
        "ff095840db53782d", // Battery query value 101.
        "ad03683acfbd28e0", // Battery query value 256 with a zero low byte.
        "88b74b2b3b68af6b", // Negative sleep time.
    ] {
        try expectEqual(D100HProtocol.decode(try hex(firstBlock + usbPadding), transport: .usb), nil,
                        "Reject invalid USB report \(firstBlock)")
    }
}

func testDeviceInformation() throws {
    let deviceInfo: [(String, D100HProtocol.Message)] = [
        ("a43641a6892b9ec6" + padding, .heartbeat),
        ("05fb56be2b067f16" + padding, .battery(level: 85, charging: true)),
        ("91649c55391fb826ebd2a29e0bbc190a18000100", .firmwareVersion("1.3.8.1")),
        ("91649c55391fb826ebd2a29e0bbc190a18000000", .firmwareVersion("1.3.8")),
        ("91649c55391fb82688f4b5ec145f041716000000", .firmwareVersion("1.4.4")),
        ("32291e772d1ff1a4" + padding, .haptics(true)),
        ("74d83163037ea0f1" + padding, .haptics(false)),
    ]
    for (ciphertext, message) in deviceInfo {
        try expectEqual(D100HProtocol.decode(try hex(ciphertext)), message, "Device information \(message)")
    }

    try expectEqual(D100HProtocol.Command.readFirmwareVersion.packet, try hex("64a41cdb714dd2db" + padding), "Firmware query")
    try expectEqual(D100HProtocol.Command.readHaptics.packet, try hex("eb5624ed9b6a0643" + padding), "Haptics query")
}

func testHapticsWrites() throws {
    // Fixed fixtures from independent TEA encryption of the documented write and reply prefixes.
    let writes = [(false, "5f4e1d1371b29a76", "99bf42ca2354b0af"),
                  (true, "39b056afd36f9abf", "a1f76adb93f65a78")]
    for (enabled, request, reply) in writes {
        let wire = try hex(request + padding)
        try expectEqual(D100HProtocol.Command.setHaptics(enabled).packet, wire, "Haptics write \(enabled)")
        try expectEqual(D100HProtocol.decode(wire), nil, "Haptics writes are not incoming reports")
        try expectEqual(D100HProtocol.decode(try hex(reply + padding)), .hapticsAcknowledged(enabled),
                        "Haptics write acknowledgement \(enabled) is distinct from a read reply")
    }
}

func testTimerSettings() throws {
    try expectEqual(D100HProtocol.Command.readTimer(.standby).packet, try hex("2654d8042d6eab04" + padding), "Standby query")
    try expectEqual(D100HProtocol.Command.readTimer(.sleep).packet, try hex("8fc69ef022280c7f" + padding), "Sleep query")

    // Independent TEA fixtures include Off, both firmware defaults and a synthetic four-byte value.
    let fixtures: [(D100HTimer, UInt32, String, String, String)] = [
        (.standby, 0, "a690b60dbe918918", "3ecf4ac2bf8ff2ed", "0fcf9fc13f138b8d"),
        (.standby, 180, "120570e83a6db2cd", "64a88166e0626334", "a7518bcce92a2144"),
        (.standby, 3600, "752d54f58c1f3760", "29f86c6525248861", "ab32ef6d12e8f214"),
        (.sleep, 0, "68c38de3dfd18843", "d1ebabf3a08d599c", "2fdbc7669a1aa715"),
        (.sleep, 3600, "b418797f158ed836", "dfcea31a130e6bb3", "967a7acf8644fefa"),
        (.sleep, 7200, "3d0f011bd02081ba", "8b5a183e2a6db69a", "bf676284d02bacc8"),
        (.standby, 0x01020304, "17a1041761aed8f2", "3617c4fb7f663fe0", "d72f7f8449ebb850"),
    ]
    for (timer, seconds, request, read, acknowledgement) in fixtures {
        let wire = try hex(request + padding)
        try expectEqual(D100HProtocol.Command.setTimer(timer, seconds: seconds).packet, wire, "\(timer) write \(seconds)")
        try expectEqual(D100HProtocol.decode(wire), nil, "Reject echoed \(timer) command")
        try expectEqual(D100HProtocol.decode(try hex(read + padding)), .timer(timer, seconds: seconds),
                        "\(timer) read reply \(seconds)")
        try expectEqual(D100HProtocol.decode(try hex(acknowledgement + padding)), .timerAcknowledged(timer, seconds: seconds),
                        "\(timer) acknowledgement \(seconds)")
    }
}

func testInvalidReports() throws {
    let malformed = [
        "8e8f5e16ec67281e",                       // Truncated packet.
        "8e8f5e16ec67281e" + padding + "00",      // Oversized packet.
        "8e8f5e16ec67281e3890c499a360aaad01000000", // Nonzero reserved event byte.
        "dceea96c898f6e8f" + padding,             // Unknown control.
        "08014212d6623f33" + padding,             // Unknown button phase.
        "851fd1d9d7c6e020" + padding,             // Rotation with release state.
        "7c723a4dd42256a2" + padding,             // Unknown heartbeat payload.
        "5d220c564a9976b8" + padding,             // Battery level over 100%.
        "01f9612f8a2c2225" + padding,             // Unknown haptics value.
        "a026be68c5687a89" + padding,             // Unknown haptics acknowledgement value.
        "b9bb84022f307786" + padding,             // Nonzero reserved haptics acknowledgement byte.
        "45f1b6dfd6521a55" + padding,             // Negative standby time.
        "88b74b2b3b68af6b" + padding,             // Negative sleep acknowledgement.
        "fc46163b4d7d75a1" + padding,             // Unexpected timer response opcode.
        "a032302988cf2096" + padding,             // Unknown timer property.
        "64a88166e0626334c6d9327b09b325f100000000", // Nonzero reserved byte after timer seconds.
    ]
    for ciphertext in malformed {
        try expectEqual(D100HProtocol.decode(try hex(ciphertext)), nil, "Malformed packet \(ciphertext)")
    }
}

func testHoldSupport() throws {
    try expectEqual(D100HControl.allCases.filter(\.supportsHold).count, 7, "Physical buttons with hold support")
    try expectEqual(D100HControl.dialPress.supportsHold, false, "Dial press is a release-time click")
}
