/// Tracks one timer for one connection. Only a read reply establishes the device value.
struct D100HTimerSync {
    private enum Phase { case needsRead, reading, idle, needsWrite, writing }

    let timer: D100HTimer
    private(set) var seconds: UInt32?
    private(set) var update: D100HTimerUpdate?
    private var phase = Phase.needsRead
    var needsService: Bool { phase != .idle }
    private var deadline: ContinuousClock.Instant
    private var retriedRead = false

    init(_ timer: D100HTimer, now: ContinuousClock.Instant) {
        self.timer = timer
        deadline = now.advanced(by: .seconds(3))
    }

    mutating func set(_ value: UInt32, now: ContinuousClock.Instant) -> Bool {
        guard let seconds, timer.presets.contains(value) else { return false }
        guard phase == .idle else { return update == .pending(value) }
        if seconds == value && update == nil { return true }
        update = .pending(value)
        phase = .needsWrite
        deadline = now.advanced(by: .seconds(3))
        return true
    }

    mutating func receive(_ message: D100HProtocol.Message, now: ContinuousClock.Instant) {
        switch message {
        case .timerAcknowledged(timer, let value) where phase == .writing && update == .pending(value):
            requestRead(now: now)
        case .timer(timer, let value) where phase == .reading:
            seconds = value
            if case .pending(let target) = update {
                update = value == target ? nil : .failed
            }
            phase = .idle
        default: break
        }
    }

    private mutating func requestRead(now: ContinuousClock.Instant) {
        phase = .needsRead
        deadline = now.advanced(by: .seconds(3))
        retriedRead = false
    }

    mutating func flush(now: ContinuousClock.Instant, send: (D100HProtocol.Command) -> Bool) {
        guard phase != .idle else { return }
        if now >= deadline {
            switch phase {
            case .writing:
                // A lost acknowledgement can still mean the write succeeded. Never replay a write.
                requestRead(now: now)
            case .reading where !retriedRead:
                requestRead(now: now)
                retriedRead = true
            default:
                update = .failed
                phase = .idle
                return
            }
        }

        switch phase {
        case .needsRead:
            if send(.readTimer(timer)) {
                phase = .reading
                deadline = now.advanced(by: .seconds(3))
            }
        case .needsWrite:
            if case .pending(let target) = update, send(.setTimer(timer, seconds: target)) {
                phase = .writing
                deadline = now.advanced(by: .seconds(3))
            }
        default: break
        }
    }
}
