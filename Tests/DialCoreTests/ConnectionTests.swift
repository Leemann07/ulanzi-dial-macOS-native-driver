import Foundation

@MainActor
private final class BluetoothStub: D100HLink {
    var onConnection: ((D100HConnection, String?) -> Void)?
    var onMessage: ((D100HProtocol.Message) -> Void)?
    var onWritable: (() -> Void)?
    var starts = 0
    var stops = 0
    var packets: [Data] = []
    var ready = true

    func start() { starts += 1 }
    func stop() { stops += 1 }
    func connect() {
        onConnection?(.connecting, "UlanziDial")
        onConnection?(.connected, "UlanziDial")
    }
    func send(_ command: D100HProtocol.Command) -> Bool {
        guard ready else { return false }
        packets.append(command.packet)
        return true
    }
}

@MainActor
private final class USBStub: D100HUSBInterface {
    var onAttach: (() -> Void)?
    var onDetach: (() -> Void)?
    var onReport: ((Data) -> Void)?
    var onWriteComplete: ((Bool) -> Void)?
    var attached = false
    var writing = false
    var reports: [Data] = []

    func start() { if attached { onAttach?() } }
    func stop() { writing = false }
    func write(_ report: Data) -> Bool {
        guard !writing else { return false }
        reports.append(report)
        writing = true
        return true
    }
    func complete(success: Bool = true) {
        writing = false
        onWriteComplete?(success)
    }
    func reply(_ firstBlock: String) throws {
        onReport?(try hex(firstBlock + usbPadding))
    }
}

@MainActor
private final class DeviceFixture {
    let bluetooth = BluetoothStub()
    let hid = USBStub()
    let usb: D100HUSB
    let driver: D100HDriver

    init(attached: Bool = false) {
        hid.attached = attached
        usb = D100HUSB(interface: hid)
        driver = D100HDriver(bluetooth: bluetooth, usb: usb)
        driver.start()
    }
}

@MainActor
func testWiredStartup() throws {
    let fixture = DeviceFixture(attached: true)
    let (driver, hid) = (fixture.driver, fixture.hid)
    defer { driver.stop() }
    try expectEqual(driver.status.connection, .connecting, "Wait for a response")
    try expectEqual(hid.reports, [D100HProtocol.Command.heartbeat.packet(for: .usb)], "Send heartbeat on attach")
    try expect(!driver.setHaptics(true), "Reject settings until connected")
    try hid.reply("21f45eb71c3587ab")
    try expectEqual(driver.status.transport, .usb, "Report the confirmed USB transport")
    try expectEqual(driver.status.connection, .connected, "Report a connection")
    // Input can arrive before the asynchronous HID write completes.
    try expectEqual(hid.reports.count, 1, "Respect the single HID write in flight")
    let reads: [D100HProtocol.Command] = [.readFirmwareVersion, .readHaptics, .readBattery, .readTimer(.standby), .readTimer(.sleep)]
    for command in reads {
        hid.complete()
        try expectEqual(hid.reports.last, command.packet(for: .usb), "USB discovery command \(command)")
    }
    hid.complete()
    try expectEqual(hid.reports.count, reads.count + 1, "Only discover settings once")
    try expectEqual(fixture.bluetooth.starts, 0, "Do not start Bluetooth for an already connected wired dial")
}

@MainActor
func testTransportHandoff() throws {
    let fixture = DeviceFixture()
    let (driver, hid, bluetooth) = (fixture.driver, fixture.hid, fixture.bluetooth)
    defer { driver.stop() }
    bluetooth.connect()
    bluetooth.onMessage?(.battery(level: 40, charging: true))
    bluetooth.onMessage?(.battery(level: 41, charging: nil))
    try expectEqual(driver.status.charging, true, "Keep charging state on a standard battery update")
    var connections: [D100HConnection] = []
    var events: [D100HEvent] = []
    driver.onStatus = { connections.append($0.connection) }
    driver.onEvent = { events.append($0) }
    hid.onAttach?()
    hid.onReport?(Data(repeating: 0, count: 64))
    try hid.reply("32291e772d1ff1a4")
    try expectEqual(driver.status.transport, .bluetooth, "Ignore an unconfirmed USB candidate")
    let press = D100HEvent(control: .topLeft, phase: .down)
    bluetooth.onMessage?(.event(press))
    try hid.reply("c975541f9fc19d9a")
    try expectEqual(connections, [.connecting, .connected], "Signal the runtime to release held outputs on handoff")
    try expectEqual(bluetooth.stops, 1, "Stop Bluetooth after USB confirmation")
    try expectEqual(driver.status.batteryLevel, nil, "Drop the previous dial's battery reading")
    bluetooth.onMessage?(.event(press))
    bluetooth.onConnection?(.searching, nil)
    try expectEqual(events, [press, .init(control: .clockwise, phase: .step)], "Preserve the first USB event and ignore late wireless events")
    try expectEqual(driver.status.transport, .usb, "Ignore stale disconnects")
    hid.onDetach?()
    try hid.reply("c975541f9fc19d9a")
    try expectEqual(bluetooth.starts, 2, "Resume Bluetooth on removal")
    try expectEqual(driver.status.connection, .waitingForBluetooth, "Do not display a stale USB connection")
    bluetooth.connect()
    try expectEqual(driver.status.transport, .bluetooth, "Allow Bluetooth to take over")
    try expectEqual(events.count, 2, "Drop input after USB removal")
}

@MainActor
func testUSBRecovery() throws {
    let fixture = DeviceFixture(attached: true)
    let (driver, hid, usb) = (fixture.driver, fixture.hid, fixture.usb)
    defer { driver.stop() }
    for _ in 0..<3 { hid.complete(); usb.heartbeat() }
    try expectEqual(fixture.bluetooth.starts, 1, "Start Bluetooth if a USB device never answers")
    fixture.bluetooth.onConnection?(.unauthorized, nil)
    try hid.reply("21f45eb71c3587ab")
    try expectEqual(driver.status.transport, .usb, "USB works without Bluetooth authorization")
    for _ in 0..<7 { hid.complete(); usb.heartbeat() }
    try expectEqual(driver.status.connection, .waitingForBluetooth, "Release the session if only host writes succeed")
    try hid.reply("21f45eb71c3587ab")
    try expectEqual(driver.status.connection, .connected, "Resume on a valid reply")
    for _ in 0..<3 { usb.heartbeat(); hid.complete(success: false) }
    try expectEqual(driver.status.connection, .waitingForBluetooth, "Recover after persistent HID output failure")
    driver.stop()
    try hid.reply("21f45eb71c3587ab")
    try expectEqual(driver.status.connection, .stopped, "Ignore callbacks after driver shutdown")
}

@MainActor
func testInterruptedSettings() throws {
    let fixture = DeviceFixture()
    let (driver, hid, bluetooth) = (fixture.driver, fixture.hid, fixture.bluetooth)
    defer { driver.stop() }
    bluetooth.connect()
    bluetooth.onMessage?(.timer(.sleep, seconds: 7200))
    bluetooth.onMessage?(.haptics(true))
    bluetooth.ready = false
    try expect(driver.setTimer(.sleep, seconds: 0), "Queue a Bluetooth timer change")
    try expect(driver.setHaptics(false), "Queue a haptics change")
    hid.onAttach?()
    try hid.reply("21f45eb71c3587ab")
    for _ in 0..<6 { hid.complete() }
    try expectEqual(driver.status.pendingHaptics, nil, "Clear pending haptics")
    try expectEqual(driver.status.sleepUpdate, nil, "Clear pending timer changes")
    try expect(!hid.reports.contains(D100HProtocol.Command.setHaptics(false).packet(for: .usb)), "Do not replay haptics")
    try expect(!hid.reports.contains(D100HProtocol.Command.setTimer(.sleep, seconds: 0).packet(for: .usb)), "Do not replay timers")
    try expect(!driver.setTimer(.sleep, seconds: 0), "Require fresh timer reads for the new session")
}

@MainActor
func testUSBSettings() throws {
    let fixture = DeviceFixture(attached: true)
    let (driver, hid) = (fixture.driver, fixture.hid)
    defer { driver.stop() }
    try hid.reply("21f45eb71c3587ab")
    for _ in 0..<6 { hid.complete() }
    try hid.reply("32291e772d1ff1a4")
    try hid.reply("29f86c6525248861")
    try hid.reply("8b5a183e2a6db69a")
    try expect(driver.setTimer(.standby, seconds: 180), "Change USB standby")
    try expectEqual(hid.reports.last, D100HProtocol.Command.setTimer(.standby, seconds: 180).packet(for: .usb), "Use USB framing")
    hid.complete()
    try hid.reply("a7518bcce92a2144")
    try expectEqual(driver.status.standbySeconds, 3600, "Wait for readback")
    try expectEqual(hid.reports.last, D100HProtocol.Command.readTimer(.standby).packet(for: .usb), "Read back after USB write")
    hid.complete()
    try hid.reply("64a88166e0626334")
    try expectEqual(driver.status.standbySeconds, 180, "Confirm verified standby")
    try expectEqual(driver.status.sleepSeconds, 7200, "Do not alter sleep")
    try expect(driver.setHaptics(false), "Change haptics over USB")
    try expectEqual(hid.reports.last, D100HProtocol.Command.setHaptics(false).packet(for: .usb), "Frame a USB haptics change")
    try hid.reply("99bf42ca2354b0af")
    try expectEqual(driver.status.haptics, false, "Apply USB haptics acknowledgement")
}
