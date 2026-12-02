struct ButtonCombinationRecognizer {
    typealias Instant = ContinuousClock.Instant

    enum Output: Equatable {
        case input(D100HEvent, at: Instant)
        case combination(ButtonCombination)
    }

    static let overlapWindow: Duration = .milliseconds(120)

    private struct Press {
        enum State { case buffered, forwarded, forwardedForTurn, consumed }

        let time: Instant
        var state: State
    }

    private struct Match {
        let combination: ButtonCombination
        let deadline: Instant?
    }

    private var held: [D100HControl: Press] = [:]
    private var pressOrder: [D100HControl] = []
    private var pendingMatch: Match?
    private var committedButtons: Set<D100HControl>?
    private var suppressesDialRelease = false

    var nextDeadline: Instant? { pendingMatch?.deadline }

    var bufferedButtons: Set<D100HControl> {
        Set(held.compactMap { button, press in press.state == .buffered ? button : nil })
    }

    mutating func receive(_ event: D100HEvent, configured: Set<ButtonCombination>,
                          legacyTurnButtons: Set<D100HControl> = [], at time: Instant) -> [Output] {
        guard !configured.isEmpty else { return [.input(event, at: time)] }
        var outputs = advance(to: time)
        let control = event.control

        if control.supportsHold {
            switch event.phase {
            case .down:
                guard held[control] == nil else { return outputs }
                outputs += press(control, event: event, at: time, configured: configured)
                return outputs
            case .up:
                outputs += release(control, event: event, at: time)
                return outputs
            case .step: break
            }
        }

        if control == .dialPress, event.phase == .up, suppressesDialRelease {
            suppressesDialRelease = false
            return outputs
        }

        let dialClick = control == .dialPress && event.phase == .down
        if dialClick || (control.isRotation && event.phase == .step) {
            let combination = ButtonCombination(buttons: Set(held.keys), dial: control)
            if configured.contains(combination), held.values.allSatisfy({ $0.state != .forwarded }) {
                pendingMatch = nil
                consume(combination.buttons)
                if dialClick { suppressesDialRelease = true }
                outputs.append(.combination(combination))
                return outputs
            }

            if event.phase == .step, let button = pressOrder.reversed().first(where: {
                legacyTurnButtons.contains($0) && held[$0]?.state != .consumed
            }), let buffered = held[button], buffered.state == .buffered {
                // Give the existing Hold + Turn recognizer its original press before the detent.
                held[button]?.state = .forwardedForTurn
                outputs.append(.input(.init(control: button, phase: .down), at: buffered.time))
            }
        }

        outputs.append(.input(event, at: time))
        return outputs
    }

    mutating func advance(to time: Instant) -> [Output] {
        guard let match = pendingMatch, let deadline = match.deadline, deadline <= time else { return [] }
        return [commit(match.combination)]
    }

    private mutating func press(_ button: D100HControl, event: D100HEvent, at time: Instant,
                                configured: Set<ButtonCombination>) -> [Output] {
        let participates = configured.contains { $0.buttons.contains(button) }
        held[button] = Press(time: time, state: participates ? .buffered : .forwarded)
        pressOrder.append(button)
        let allButtons = Set(held.keys)

        func hasLargerMatch(than buttons: Set<D100HControl>) -> Bool {
            configured.contains { combination in
                combination.dial == nil && combination.buttons.count > buttons.count
                    && allButtons.isSubset(of: combination.buttons)
            }
        }

        var outputs: [Output] = []
        if let match = pendingMatch, match.deadline != nil, !hasLargerMatch(than: match.combination.buttons) {
            outputs.append(commit(match.combination))
        }

        if !participates { outputs.append(.input(event, at: time)) }
        let exact = ButtonCombination(buttons: allButtons)
        guard committedButtons == nil, configured.contains(exact) else { return outputs }

        if configured.contains(where: { $0.dial != nil && allButtons.isSubset(of: $0.buttons) }) {
            // Releasing a member resolves the button chord unless a matching dial action runs first.
            pendingMatch = Match(combination: exact, deadline: nil)
        } else if hasLargerMatch(than: allButtons) {
            pendingMatch = Match(combination: exact, deadline: time.advanced(by: Self.overlapWindow))
        } else {
            outputs.append(commit(exact))
        }
        return outputs
    }

    private mutating func release(_ button: D100HControl, event: D100HEvent, at time: Instant) -> [Output] {
        var outputs: [Output] = []
        if let match = pendingMatch, match.combination.buttons.contains(button) {
            outputs.append(commit(match.combination))
        }
        if committedButtons?.contains(button) == true { committedButtons = nil }
        pressOrder.removeAll { $0 == button }
        let press = held.removeValue(forKey: button)
        guard press?.state != .consumed else { return outputs }
        if let press, press.state == .buffered {
            // The press was never delivered to the legacy recognizer. Restore its original timing.
            outputs.append(.input(.init(control: button, phase: .down), at: press.time))
        }
        outputs.append(.input(event, at: time))
        return outputs
    }

    private mutating func commit(_ combination: ButtonCombination) -> Output {
        pendingMatch = nil
        committedButtons = combination.buttons
        consume(combination.buttons)
        return .combination(combination)
    }

    private mutating func consume(_ buttons: Set<D100HControl>) {
        for button in buttons where held[button]?.state == .buffered { held[button]?.state = .consumed }
    }
}
