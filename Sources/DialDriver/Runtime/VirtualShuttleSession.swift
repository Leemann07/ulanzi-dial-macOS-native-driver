struct VirtualShuttleSession {
    typealias Instant = ContinuousClock.Instant

    struct Movement: Equatable {
        let from: Int
        let to: Int
        let sweepStart: Int?

        init(from: Int, to: Int, sweepStart: Int? = nil) {
            self.from = from
            self.to = to
            self.sweepStart = sweepStart
        }

        var direction: Int { (to - from).signum() }
        var directTransition: VirtualShuttleControl { .transition(from: from, to: to) }

        var crossedTransitions: [VirtualShuttleControl] {
            guard from != to else { return [] }
            return stride(from: from, to: to, by: direction).map { .transition(from: $0, to: $0 + direction) }
        }

        func transitions(isAssigned: (VirtualShuttleControl) -> Bool) -> [VirtualShuttleControl] {
            guard from != to else { return [] }
            if let sweepStart {
                // Earlier origins make longer transitions. Test them before the final adjacent step.
                for origin in stride(from: sweepStart, to: to, by: direction) {
                    let candidate = VirtualShuttleControl.transition(from: origin, to: to)
                    if isAssigned(candidate) { return [candidate] }
                }
                return []
            }
            if isAssigned(directTransition) { return [directTransition] }
            return crossedTransitions.filter(isAssigned)
        }
    }

    struct Result: Equatable {
        var consumed = false
        var movement: Movement?
    }

    private struct Sweep {
        let start: Int
        let direction: Int
        let lastStep: Instant
    }

    static let sweepGap: Duration = .milliseconds(500)
    private var activation: VirtualShuttleTrigger?
    private var sweep: Sweep?
    private(set) var position: Int?
    private(set) var deadline: Instant?

    mutating func receive(_ event: D100HEvent, trigger: VirtualShuttleTrigger,
                          idleMilliseconds: Int, at time: Instant) -> Result {
        if let activation, activation != trigger { cancel() }
        let button = trigger.button
        if let button, event.control == button {
            switch event.phase {
            case .down:
                if position == nil { begin(using: trigger) }
                return Result(consumed: true)
            case .up:
                return Result(consumed: true, movement: returnToCenter())
            case .step: return Result()
            }
        }
        if trigger == .dialToggle, event.control == .dialPress {
            // The dial reports a synthetic down/up pair on release. Handle it once, on down.
            guard event.phase == .down else { return Result(consumed: true) }
            if position != nil { return Result(consumed: true, movement: returnToCenter()) }
            begin(using: trigger)
            return Result(consumed: true)
        }

        guard let step = rotationStep(event) else { return Result() }
        if button != nil || trigger == .dialToggle {
            guard position != nil else { return Result() }
            return Result(consumed: true, movement: move(by: step, at: time))
        }

        guard trigger == .dial else { return Result() }
        let held = event.control == .heldClockwise || event.control == .heldCounterclockwise
        guard held else { return Result(movement: returnToCenter()) }
        if position == nil { begin(using: trigger) }
        let range = VirtualShuttleSettings.idleRange
        deadline = time.advanced(by: .milliseconds(min(max(idleMilliseconds, range.lowerBound), range.upperBound)))
        return Result(consumed: true, movement: move(by: step, at: time))
    }

    mutating func expire(at time: Instant) -> Movement? {
        guard let deadline, time >= deadline else { return nil }
        return returnToCenter()
    }

    mutating func cancel() {
        activation = nil
        sweep = nil
        position = nil
        deadline = nil
    }

    private mutating func begin(using trigger: VirtualShuttleTrigger) {
        activation = trigger
        position = 0
    }

    private mutating func move(by step: Int, at time: Instant) -> Movement? {
        guard let position else { return nil }
        let range = VirtualShuttleControl.zoneRange
        let destination = min(max(position + step, range.lowerBound), range.upperBound)
        guard destination != position else { return nil }
        let start: Int
        if let sweep, sweep.direction == step, sweep.lastStep.duration(to: time) <= Self.sweepGap {
            start = sweep.start
        } else {
            start = position
        }
        sweep = Sweep(start: start, direction: step, lastStep: time)
        self.position = destination
        return Movement(from: position, to: destination, sweepStart: start == position ? nil : start)
    }

    private mutating func returnToCenter() -> Movement? {
        let previous = position
        cancel()
        guard let previous, previous != 0 else { return nil }
        return Movement(from: previous, to: 0)
    }

    private func rotationStep(_ event: D100HEvent) -> Int? {
        guard event.phase == .step else { return nil }
        switch event.control {
        case .counterclockwise, .heldCounterclockwise: return -1
        case .clockwise, .heldClockwise: return 1
        default: return nil
        }
    }
}
