import Foundation

private func hex(_ string: String) throws -> Data {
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
        try expectEqual(D100HProtocol.decode(try hex(ciphertext + padding)), .event(D100HEvent(control: control, phase: phase)), "\(control) \(phase)")
    }
}

func testDeviceInformation() throws {
    let deviceInfo: [(String, D100HProtocol.Message)] = [
        ("a43641a6892b9ec6" + padding, .heartbeat),
        ("05fb56be2b067f16" + padding, .battery(level: 85, charging: true)),
        ("91649c55391fb826ebd2a29e0bbc190a18000100", .firmwareVersion("1.3.8.1")),
        ("91649c55391fb826ebd2a29e0bbc190a18000000", .firmwareVersion("1.3.8")),
        ("32291e772d1ff1a4" + padding, .haptics(true)),
        ("74d83163037ea0f1" + padding, .haptics(false)),
        ("8b5a183e2a6db69a" + padding, .sleepTimer(7200)),
    ]
    for (ciphertext, message) in deviceInfo {
        try expectEqual(D100HProtocol.decode(try hex(ciphertext)), message, "Device information \(message)")
    }

    try expectEqual(D100HProtocol.Command.readFirmwareVersion.packet, try hex("64a41cdb714dd2db" + padding), "Firmware query")
    try expectEqual(D100HProtocol.Command.readHaptics.packet, try hex("eb5624ed9b6a0643" + padding), "Haptics query")
    try expectEqual(D100HProtocol.Command.readSleepTimer.packet, try hex("8fc69ef022280c7f" + padding), "Sleep timer query")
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
    ]
    for ciphertext in malformed {
        try expectEqual(D100HProtocol.decode(try hex(ciphertext)), nil, "Malformed packet \(ciphertext)")
    }
}

func testHoldSupport() throws {
    try expectEqual(D100HControl.allCases.filter(\.supportsHold).count, 7, "Physical buttons with hold support")
    try expectEqual(D100HControl.dialPress.supportsHold, false, "Dial press is a release-time click")
}
