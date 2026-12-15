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
    private var timer: Timer?
    private var nextPairedLookup: ContinuousClock.Instant?
    private var scanUntil: ContinuousClock.Instant?
    private var nextScan: ContinuousClock.Instant?
    private var retryAfter: [UUID: ContinuousClock.Instant] = [:]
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
        suspendDiscovery()
        if let central {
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
            if timer == nil {
                let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
                    guard let self else {
                        timer.invalidate()
                        return
                    }
                    MainActor.assumeIsolated { self.tick() }
                }
                timer.tolerance = 0.1
                RunLoop.main.add(timer, forMode: .common)
                self.timer = timer
            }
            tick()
            return
        case .unauthorized: connection = .unauthorized
        case .poweredOff: connection = .bluetoothOff
        case .unsupported: connection = .unsupported
        case .unknown, .resetting: connection = .waitingForBluetooth
        @unknown default: connection = .waitingForBluetooth
        }

        suspendDiscovery()
        releasePeripheral(using: central)
        onConnection?(connection, nil)
    }

    private func suspendDiscovery() {
        timer?.invalidate()
        timer = nil
        stopScan()
        nextPairedLookup = nil
        nextScan = nil
        retryAfter.removeAll()
    }

    private func tick() {
        guard let central, central.state == .poweredOn else { return }
        guard let peripheral else {
            search(using: central)
            return
        }
        if let connectionDeadline, clock.now >= connectionDeadline {
            recover(from: peripheral, reason: "Timed out waiting for the dial's vendor service")
            return
        }
        sendHeartbeat()
        if let batteryLevel, let nextBatteryRead, clock.now >= nextBatteryRead, !batteryLevel.isNotifying {
            readBatteryLevel(batteryLevel, on: peripheral)
        }
    }

    private func search(using central: CBCentralManager) {
        onConnection?(.searching, nil)
        let now = clock.now

        if nextPairedLookup.map({ now >= $0 }) ?? true {
            nextPairedLookup = now.advanced(by: .seconds(2))
            retryAfter = retryAfter.filter { $0.value > now }
            // The system connection to an already-paired dial may stop it advertising.
            let vendorDevices = central.retrieveConnectedPeripherals(withServices: [GATT.vendor])
            if let dial = vendorDevices.first(where: canConnect) {
                connect(to: dial, using: central, advertisedName: nil)
                return
            }
            let devices = central.retrieveConnectedPeripherals(withServices: [GATT.deviceInformation, GATT.battery])
            if let dial = devices.first(where: { isDialName($0.name) && canConnect($0) }) {
                connect(to: dial, using: central, advertisedName: nil)
                return
            }
        }

        if let scanUntil, now >= scanUntil { stopScan() }
        if scanUntil == nil, nextScan.map({ now >= $0 }) ?? true {
            // The local name can be advertised without the vendor service UUID.
            central.scanForPeripherals(withServices: nil)
            scanUntil = now.advanced(by: .seconds(5))
            nextScan = now.advanced(by: .seconds(8))
        }
    }

    private func stopScan() {
        if let central, central.state == .poweredOn, central.isScanning { central.stopScan() }
        scanUntil = nil
    }

    private func canConnect(_ peripheral: CBPeripheral) -> Bool {
        peripheral.state != .disconnecting && retryAfter[peripheral.identifier] == nil
    }

    private func isDialName(_ name: String?) -> Bool {
        guard let name else { return false }
        let normalized = name.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return ["ulanzidial", "ulanzid100h", "ulanzid100hdial", "d100h", "diallite", "kehwindiallite"].contains(normalized)
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central, central.state == .poweredOn, self.peripheral == nil, canConnect(peripheral) else { return }
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard services.contains(GATT.vendor) || isDialName(advertisedName) || isDialName(peripheral.name) else { return }
        connect(to: peripheral, using: central, advertisedName: advertisedName)
    }

    private func connect(to peripheral: CBPeripheral, using central: CBCentralManager, advertisedName: String?) {
        stopScan()
        self.peripheral = peripheral
        connectionDeadline = clock.now.advanced(by: .seconds(12))
        onConnection?(.connecting, advertisedName ?? peripheral.name ?? "Ulanzi D100H")
        // A system-connected peripheral still needs a local connection for this app.
        central.connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central, peripheral === self.peripheral else { return }
        discoverServices(on: peripheral)
    }

    private func discoverServices(on peripheral: CBPeripheral) {
        peripheral.delegate = self
        peripheral.discoverServices([GATT.vendor, GATT.battery])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard central === self.central, peripheral === self.peripheral else { return }
        recover(from: peripheral, reason: error?.localizedDescription ?? "Failed to connect")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard central === self.central, peripheral === self.peripheral else { return }
        recover(from: peripheral, reason: error?.localizedDescription ?? "Dial disconnected")
    }

    private func recover(from peripheral: CBPeripheral, reason: String) {
        guard let central else { return }
        log.debug("\(reason, privacy: .public)")
        retryAfter[peripheral.identifier] = clock.now.advanced(by: .seconds(3))
        releasePeripheral(using: central)
        nextPairedLookup = nil
        nextScan = nil
        if central.state == .poweredOn { search(using: central) }
    }

    private func releasePeripheral(using central: CBCentralManager) {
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
                onConnection?(.connected, peripheral.name)
            default: break
            }
        }
        onMessage?(message)
    }
}
