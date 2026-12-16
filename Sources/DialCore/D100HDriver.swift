import Foundation

/// A link announces a connection only after the dial acknowledges its heartbeat or sends input.
@MainActor
protocol D100HLink: AnyObject {
    var onConnection: ((D100HConnection, String?) -> Void)? { get set }
    var onMessage: ((D100HProtocol.Message) -> Void)? { get set }
    var onWritable: (() -> Void)? { get set }

    func start()
    func stop()
    func send(_ command: D100HProtocol.Command) -> Bool
}

/// One active device session, shared by both transports. A USB probe can run alongside Bluetooth.
@MainActor
final class D100HDriver {
    private let bluetooth: any D100HLink
    private let usb: any D100HLink
    private let clock = ContinuousClock()
    private var running = false
    private var bluetoothStarted = false
    private var heartbeatActivity: NSObjectProtocol?
    private var infoRequests: [D100HProtocol.Command] = []
    private var deviceTimers: [D100HTimer: D100HTimerSync] = [:]
    private var expectsHapticsRead = false
    private var hapticsWrite: HapticsWrite?
    private var timedOutHaptics: Bool?

    private struct HapticsWrite {
        let enabled: Bool
        let deadline: ContinuousClock.Instant
        var sent = false
    }

    private(set) var status = D100HStatus(connection: .stopped) {
        didSet {
            if oldValue != status { onStatus?(status) }
        }
    }

    var onStatus: ((D100HStatus) -> Void)?
    var onEvent: ((D100HEvent) -> Void)?

    init(bluetooth: any D100HLink, usb: any D100HLink) {
        self.bluetooth = bluetooth
        self.usb = usb
        observe(bluetooth, transport: .bluetooth)
        observe(usb, transport: .usb)
    }

    private func observe(_ link: any D100HLink, transport: D100HTransport) {
        link.onConnection = { [weak self] state, name in
            self?.connectionChanged(transport, state: state, name: name)
        }
        link.onMessage = { [weak self] message in
            guard let self, running, status.transport == transport else { return }
            receive(message)
        }
        link.onWritable = { [weak self] in
            guard let self, running, status.transport == transport, status.connection == .connected else { return }
            flushPendingWrites()
        }
    }

    func start() {
        guard !running else { return }
        running = true
        // An already attached wired dial can work without asking for Bluetooth access.
        usb.start()
        if status.transport != .usb { startBluetooth() }
    }

    private func startBluetooth() {
        guard !bluetoothStarted else { return }
        bluetoothStarted = true
        status = D100HStatus(connection: .waitingForBluetooth)
        bluetooth.start()
    }

    func stop() {
        running = false
        usb.stop()
        if bluetoothStarted { bluetooth.stop() }
        bluetoothStarted = false
        clearSession()
        status = D100HStatus(connection: .stopped)
    }

    func retry() {
        stop()
        start()
    }

    private func clearSession() {
        if let heartbeatActivity { ProcessInfo.processInfo.endActivity(heartbeatActivity) }
        heartbeatActivity = nil
        infoRequests.removeAll()
        deviceTimers.removeAll()
        expectsHapticsRead = false
        hapticsWrite = nil
        timedOutHaptics = nil
    }

    private func connectionChanged(_ transport: D100HTransport, state: D100HConnection, name: String?) {
        guard running else { return }
        switch transport {
        case .bluetooth:
            guard bluetoothStarted else { return }
        case .usb:
            if state == .connecting {
                // Keep a working Bluetooth connection while checking the USB vendor interface.
                guard !bluetoothStarted else { return }
            } else if state == .connected {
                if bluetoothStarted {
                    bluetoothStarted = false
                    bluetooth.stop()
                }
            } else {
                guard status.transport == .usb else { return }
                clearSession()
                startBluetooth()
                return
            }
        }

        guard state == .connected else {
            guard state != status.connection || name != status.deviceName else { return }
            clearSession()
            status = D100HStatus(connection: state, deviceName: name, transport: state == .connecting ? transport : nil)
            return
        }
        if status.transport != transport || status.connection != .connecting {
            clearSession()
            // Release held inputs and stop any active output before handing over to the new link.
            status = D100HStatus(connection: .connecting, deviceName: name, transport: transport)
        }

        let options = ProcessInfo.ActivityOptions.userInitiatedAllowingIdleSystemSleep
            .subtracting([.suddenTerminationDisabled, .automaticTerminationDisabled])
        heartbeatActivity = ProcessInfo.processInfo.beginActivity(options: options, reason: "Maintain the connected Ulanzi D100H session")
        infoRequests = [.readFirmwareVersion, .readHaptics]
        if transport == .usb { infoRequests.append(.readBattery) }
        for timer in D100HTimer.allCases {
            deviceTimers[timer] = D100HTimerSync(timer, now: clock.now)
        }
        status.connection = .connected
        flushPendingWrites()
    }

    private func send(_ command: D100HProtocol.Command) -> Bool {
        guard status.connection == .connected, let transport = status.transport else { return false }
        return (transport == .usb ? usb : bluetooth).send(command)
    }

    func setHaptics(_ enabled: Bool) -> Bool {
        guard status.connection == .connected else { return false }
        if let hapticsWrite { return hapticsWrite.enabled == enabled }
        if status.haptics == enabled, status.hapticsUpdateFailed != true { return true }

        timedOutHaptics = nil
        hapticsWrite = HapticsWrite(enabled: enabled, deadline: clock.now.advanced(by: .seconds(3)))
        var updated = status
        updated.pendingHaptics = enabled
        updated.hapticsUpdateFailed = nil
        status = updated
        flushPendingWrites()
        return true
    }

    func setTimer(_ timer: D100HTimer, seconds: UInt32) -> Bool {
        guard status.connection == .connected,
              deviceTimers[timer]?.set(seconds, now: clock.now) == true else { return false }
        flushTimers()
        return true
    }

    private func flushPendingWrites() {
        if let write = hapticsWrite {
            if clock.now >= write.deadline {
                hapticsWrite = nil
                if write.sent {
                    timedOutHaptics = write.enabled
                    infoRequests.append(.readHaptics)
                }
                var updated = status
                updated.pendingHaptics = nil
                updated.hapticsUpdateFailed = true
                status = updated
            } else if !write.sent, send(.setHaptics(write.enabled)) {
                hapticsWrite?.sent = true
                // A read issued before this write can describe the previous setting.
                expectsHapticsRead = false
                infoRequests.removeAll { request in
                    if case .readHaptics = request { return true }
                    return false
                }
            }
        }
        while let request = infoRequests.first, send(request) {
            infoRequests.removeFirst()
            if case .readHaptics = request { expectsHapticsRead = true }
        }
        if deviceTimers.values.contains(where: \.needsService) { flushTimers() }
    }

    private func flushTimers() {
        var updated = status
        for timer in D100HTimer.allCases {
            guard var sync = deviceTimers[timer] else { continue }
            sync.flush(now: clock.now) { send($0) }
            deviceTimers[timer] = sync
            updated.setTimer(timer, seconds: sync.seconds, update: sync.update)
        }
        if updated != status { status = updated }
    }

    private func receive(_ message: D100HProtocol.Message) {
        switch message {
        case .heartbeat: break
        case .event(let event):
            if status.connection == .connected { onEvent?(event) }
        case .battery(let level, let charging):
            var updated = status
            updated.batteryLevel = level
            if let charging { updated.charging = charging }
            status = updated
        case .firmwareVersion(let version): status.firmwareVersion = version
        case .haptics(let enabled):
            guard expectsHapticsRead else { return }
            expectsHapticsRead = false
            var updated = status
            updated.haptics = enabled
            if timedOutHaptics == enabled { updated.hapticsUpdateFailed = nil }
            timedOutHaptics = nil
            status = updated
        case .hapticsAcknowledged(let enabled):
            guard let write = hapticsWrite, write.sent, write.enabled == enabled else { return }
            hapticsWrite = nil
            var updated = status
            updated.haptics = enabled
            updated.pendingHaptics = nil
            status = updated
        case .timer(let timer, _), .timerAcknowledged(let timer, _):
            deviceTimers[timer]?.receive(message, now: clock.now)
            flushTimers()
        }
    }
}
