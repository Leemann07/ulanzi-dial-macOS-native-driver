import CoreBluetooth
import Foundation
import OSLog

@MainActor
final class D100HBluetooth: NSObject, D100HLink, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    @MainActor
    private enum GATT {
        static let vendor = CBUUID(string: "1971")
        static let write = CBUUID(string: "FD01")
        static let notify = CBUUID(string: "FD00")
        static let battery = CBUUID(string: "180F")
        static let batteryLevel = CBUUID(string: "2A19")
        static let deviceInformation = CBUUID(string: "180A")
    }

    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "DialOSS", category: "Bluetooth")
    private let clock = ContinuousClock()
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var heartbeatTimer: Timer?
    private var discovery = D100HDiscovery()
    private var sleeping = false
    private var discoveryTask: Task<Void, Never>?
    private var pendingReconnect: CBPeripheral?
    private let lastDialKey = "LastVerifiedBluetoothDial"
    private lazy var lastDialID = UserDefaults.standard.string(forKey: lastDialKey).flatMap(UUID.init(uuidString:))
    private var connectionDeadline: ContinuousClock.Instant?
    private var batteryLevel: CBCharacteristic?
    private var nextBatteryRead: ContinuousClock.Instant?
    private var writeChannel: CBCharacteristic?
    private var notifyChannel: CBCharacteristic?
    private var heartbeatSent = false

    var onConnection: ((D100HConnection, String?) -> Void)?
    var onMessage: ((D100HProtocol.Message) -> Void)?
    var onWritable: (() -> Void)?

    func start() {
        guard central == nil else { return }
        // CoreBluetooth callbacks and the timer run on the main queue / run loop.
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func stop() {
        stopDiscovery()
        if let central {
            cancelReconnect(using: central)
            releasePeripheral(using: central)
            central.delegate = nil
        }
        central = nil
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }

        let connection: D100HConnection
        switch central.state {
        case .poweredOn:
            guard peripheral == nil, discoveryTask == nil else { return }
            onConnection?(.searching, nil)
            resumeDiscovery()
            return
        case .unauthorized: connection = .unauthorized
        case .poweredOff: connection = .bluetoothOff
        case .unsupported: connection = .unsupported
        case .unknown, .resetting: connection = .waitingForBluetooth
        @unknown default: connection = .waitingForBluetooth
        }

        stopDiscovery()
        cancelReconnect(using: central)
        releasePeripheral(using: central)
        onConnection?(connection, nil)
    }

    /// A foreground request can expedite a replacement dial without interrupting
    /// a live session, a handshake, or Core Bluetooth's pending reconnection.
    func resumeDiscovery() {
        guard !sleeping, peripheral == nil, central?.state == .poweredOn else { return }
        stopDiscovery()
        discovery.restart()
        advanceDiscovery()
    }

    func setSleeping(_ value: Bool) {
        sleeping = value
        if value {
            stopDiscovery()
            if let central { cancelReconnect(using: central) }
        } else {
            resumeDiscovery()
        }
    }

    private func stopDiscovery() {
        discoveryTask?.cancel()
        discoveryTask = nil
        stopScan()
    }

    private func stopScan() {
        if let central, central.state == .poweredOn, central.isScanning { central.stopScan() }
    }

    private func advanceDiscovery() {
        guard !sleeping, let central, central.state == .poweredOn, peripheral == nil else { return }
        let deadline: ContinuousClock.Instant
        switch discovery.advance(at: clock.now) {
        case .wait(let until):
            deadline = until
        case .scan(let until):
            // A paired dial already in use by macOS may have stopped advertising.
            if let dial = pairedDial(using: central) {
                connect(to: dial, using: central, advertisedName: nil)
                return
            }
            if pendingReconnect == nil, let lastDialID,
               let dial = central.retrievePeripherals(withIdentifiers: [lastDialID]).first, canConnect(dial) {
                // Core Bluetooth can wait indefinitely for this dial. Start the
                // vendor handshake timeout only once the connection succeeds.
                pendingReconnect = dial
                central.connect(dial)
            }
            // Keep short fallback windows for replacements, stale identifiers
            // and dials that advertise a local name without the vendor UUID.
            central.scanForPeripherals(withServices: nil)
            deadline = until
        }
        discoveryTask = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard !Task.isCancelled, let self else { return }
            discoveryTask = nil
            stopScan()
            advanceDiscovery()
        }
    }

    private func pairedDial(using central: CBCentralManager) -> CBPeripheral? {
        let vendorDevices = central.retrieveConnectedPeripherals(withServices: [GATT.vendor])
        if let dial = vendorDevices.first(where: canConnect) { return dial }
        let devices = central.retrieveConnectedPeripherals(withServices: [GATT.deviceInformation, GATT.battery])
        return devices.first { D100HDiscovery.isDialName($0.name) && canConnect($0) }
    }

    private func cancelReconnect(using central: CBCentralManager) {
        if let pendingReconnect, central.state == .poweredOn {
            central.cancelPeripheralConnection(pendingReconnect)
        }
        pendingReconnect = nil
    }

    private func canConnect(_ peripheral: CBPeripheral) -> Bool {
        peripheral.state != .disconnecting &&
            discovery.canConnect(peripheral.identifier, pending: pendingReconnect?.identifier, at: clock.now)
    }

    private func tick() {
        guard central?.state == .poweredOn, let peripheral else { return }
        if let connectionDeadline, clock.now >= connectionDeadline {
            recover(from: peripheral, reason: "Timed out waiting for the dial's vendor service")
            return
        }
        sendHeartbeat()
        if let batteryLevel, let nextBatteryRead, clock.now >= nextBatteryRead, !batteryLevel.isNotifying {
            readBatteryLevel(batteryLevel, on: peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central, central.state == .poweredOn, central.isScanning, self.peripheral == nil else { return }
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard services.contains(GATT.vendor) || D100HDiscovery.isDialName(advertisedName)
                || D100HDiscovery.isDialName(peripheral.name), canConnect(peripheral) else { return }
        connect(to: peripheral, using: central, advertisedName: advertisedName)
    }

    private func connect(to peripheral: CBPeripheral, using central: CBCentralManager, advertisedName: String?) {
        cancelReconnect(using: central)
        beginHandshake(with: peripheral, advertisedName: advertisedName)
        // A system-connected peripheral still needs a local connection for this app.
        central.connect(peripheral)
    }

    private func beginHandshake(with peripheral: CBPeripheral, advertisedName: String?) {
        stopDiscovery()
        self.peripheral = peripheral
        connectionDeadline = clock.now.advanced(by: .seconds(12))
        onConnection?(.connecting, advertisedName ?? peripheral.name ?? "Ulanzi D100H")
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated { self.tick() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central, central.state == .poweredOn else { return }
        if peripheral === pendingReconnect {
            pendingReconnect = nil
            beginHandshake(with: peripheral, advertisedName: nil)
        }
        guard peripheral === self.peripheral else { return }
        peripheral.delegate = self
        peripheral.discoverServices([GATT.vendor, GATT.battery])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard central === self.central else { return }
        recover(from: peripheral, reason: error?.localizedDescription ?? "Failed to connect")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard central === self.central else { return }
        recover(from: peripheral, reason: error?.localizedDescription ?? "Dial disconnected")
    }

    private func recover(from peripheral: CBPeripheral, reason: String) {
        guard let central else { return }
        guard peripheral === self.peripheral || peripheral === pendingReconnect else { return }
        log.debug("\(reason, privacy: .public)")
        if peripheral === pendingReconnect {
            pendingReconnect = nil
            discovery.failed(peripheral.identifier, at: clock.now, interruptedScan: false)
            return  // Keep the existing fallback schedule.
        }
        if connectionDeadline == nil {
            // A verified dial disconnected. Try it again immediately.
            discovery.restart()
        } else {
            discovery.failed(peripheral.identifier, at: clock.now, interruptedScan: true)
        }
        releasePeripheral(using: central)
        if central.state == .poweredOn {
            onConnection?(.searching, nil)
            advanceDiscovery()
        }
    }

    private func releasePeripheral(using central: CBCentralManager) {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        if let peripheral {
            peripheral.delegate = nil
            if central.state == .poweredOn, peripheral.state == .connected || peripheral.state == .connecting {
                central.cancelPeripheralConnection(peripheral)
            }
        }
        peripheral = nil
        connectionDeadline = nil
        batteryLevel = nil
        nextBatteryRead = nil
        writeChannel = nil
        notifyChannel = nil
        heartbeatSent = false
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        guard error == nil, let vendor = peripheral.services?.first(where: { $0.uuid == GATT.vendor }) else {
            recover(from: peripheral, reason: error?.localizedDescription ?? "Dial vendor service is missing")
            return
        }
        peripheral.discoverCharacteristics([GATT.write, GATT.notify], for: vendor)
        if let battery = peripheral.services?.first(where: { $0.uuid == GATT.battery }) {
            peripheral.discoverCharacteristics([GATT.batteryLevel], for: battery)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === self.peripheral else { return }

        if service.uuid == GATT.battery {
            guard error == nil, let level = service.characteristics?.first(where: { $0.uuid == GATT.batteryLevel }) else { return }
            batteryLevel = level
            if level.properties.contains(.read) { readBatteryLevel(level, on: peripheral) }
            if level.properties.contains(.notify) { peripheral.setNotifyValue(true, for: level) }
            return
        }

        guard service.uuid == GATT.vendor else { return }
        guard error == nil,
              let write = service.characteristics?.first(where: { $0.uuid == GATT.write && $0.properties.contains(.writeWithoutResponse) }),
              let notify = service.characteristics?.first(where: { $0.uuid == GATT.notify && $0.properties.contains(.notify) }) else {
            recover(from: peripheral, reason: error?.localizedDescription ?? "Dial vendor characteristics are missing")
            return
        }

        writeChannel = write
        notifyChannel = notify
        peripheral.setNotifyValue(true, for: notify)
    }

    private func readBatteryLevel(_ level: CBCharacteristic, on peripheral: CBPeripheral) {
        nextBatteryRead = clock.now.advanced(by: .seconds(30))
        peripheral.readValue(for: level)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic === notifyChannel else { return }
        guard error == nil, characteristic.isNotifying else {
            recover(from: peripheral, reason: error?.localizedDescription ?? "Dial vendor notifications are unavailable")
            return
        }
        sendHeartbeat()
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard peripheral === self.peripheral else { return }
        if invalidatedServices.contains(where: { $0.uuid == GATT.vendor || $0.uuid == GATT.battery }) {
            recover(from: peripheral, reason: "Dial services changed")
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        if heartbeatSent {
            onWritable?()
        } else {
            sendHeartbeat()
        }
    }

    private func sendHeartbeat() {
        if send(.heartbeat) { heartbeatSent = true }
        if heartbeatSent { onWritable?() }
    }

    func send(_ command: D100HProtocol.Command) -> Bool {
        guard let peripheral, let writeChannel, notifyChannel?.isNotifying == true,
              peripheral.state == .connected, peripheral.canSendWriteWithoutResponse else { return false }
        peripheral.writeValue(command.packet, for: writeChannel, type: .withoutResponse)
        return true
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, error == nil, let value = characteristic.value else { return }
        if characteristic === batteryLevel, value.count == 1, let level = value.first, level <= 100 {
            onMessage?(.battery(level: Int(level), charging: nil))
            return
        }
        guard characteristic === notifyChannel, let message = D100HProtocol.decode(value) else { return }

        if heartbeatSent, connectionDeadline != nil {
            switch message {
            case .heartbeat, .event:
                connectionDeadline = nil
                if lastDialID != peripheral.identifier {
                    lastDialID = peripheral.identifier
                    UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: lastDialKey)
                }
                onConnection?(.connected, peripheral.name)
            default: break
            }
        }
        onMessage?(message)
    }
}
