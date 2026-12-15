import Foundation

@MainActor
protocol D100HUSBInterface: AnyObject {
    var onAttach: (() -> Void)? { get set }
    var onDetach: (() -> Void)? { get set }
    var onReport: ((Data) -> Void)? { get set }
    var onWriteComplete: ((Bool) -> Void)? { get set }
    func start()
    func stop()
    func write(_ report: Data) -> Bool
}

/// Keep the vendor channel alive independently of CoreBluetooth, including when Bluetooth is off.
@MainActor
final class D100HUSB: D100HLink {
    private enum State { case detached, probing, connected, waiting }
    private let interface: any D100HUSBInterface
    private var state = State.detached
    private var timer: Timer?
    private var unansweredProbes = 0
    private var writeFailures = 0

    var onConnection: ((D100HConnection, String?) -> Void)?
    var onMessage: ((D100HProtocol.Message) -> Void)?
    var onWritable: (() -> Void)?

    init(interface: any D100HUSBInterface) {
        self.interface = interface
        interface.onAttach = { [weak self] in self?.attach() }
        interface.onDetach = { [weak self] in self?.detach() }
        interface.onReport = { [weak self] data in self?.receive(data) }
        interface.onWriteComplete = { [weak self] success in self?.writeCompleted(success) }
    }

    func start() { interface.start() }

    func stop() {
        detach()
        interface.stop()
    }

    private func attach() {
        guard state == .detached else { return }
        state = .probing
        unansweredProbes = 0
        writeFailures = 0
        onConnection?(.connecting, "Ulanzi D100H")
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated { self.heartbeat() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        heartbeat()
    }

    private func detach() {
        guard state != .detached else { return }
        timer?.invalidate()
        timer = nil
        state = .detached
        onConnection?(.searching, nil)
    }

    func heartbeat() {
        guard state != .detached else { return }
        // The OS can accept writes even when the dial stops replying. Keep probing after fallback.
        if state == .probing || state == .connected {
            let limit = state == .probing ? 3 : 6
            if unansweredProbes >= limit {
                fallBack()
            } else {
                unansweredProbes += 1
            }
        }
        _ = interface.write(D100HProtocol.Command.heartbeat.packet(for: .usb))
        if state == .connected { onWritable?() }
    }

    private func fallBack() {
        state = .waiting
        onConnection?(.searching, nil)
    }

    func send(_ command: D100HProtocol.Command) -> Bool {
        state == .connected && interface.write(command.packet(for: .usb))
    }

    private func writeCompleted(_ success: Bool) {
        guard state != .detached else { return }
        if success {
            writeFailures = 0
            if state == .connected { onWritable?() }
        } else if state == .connected {
            writeFailures += 1
            if writeFailures >= 3 { fallBack() }
        }
    }

    private func receive(_ data: Data) {
        guard state != .detached, let message = D100HProtocol.decode(data, transport: .usb) else { return }
        if state != .connected {
            switch message {
            case .heartbeat, .event:
                state = .connected
                writeFailures = 0
                onConnection?(.connected, "Ulanzi D100H")
            default: return
            }
        }
        unansweredProbes = 0
        onMessage?(message)
    }
}
