struct ButtonGestureRecognizer {
    struct Trigger: Equatable {
        let control: D100HControl
        var gesture: ButtonGesture? = nil
    }

    struct Result {
        var handled = false
        var triggers: [Trigger]
    }

    typealias Instant = ContinuousClock.Instant
    static let doublePressWindow: Duration = .milliseconds(300)
    static let longPressThreshold: Duration = .milliseconds(500)

    private struct Press {
        enum State { case unresolved, turned, completed }

        let start: Instant
        let gestures: Set<ButtonGesture>
        var state = State.unresolved

        var longPressDeadline: Instant? {
            guard state == .unresolved, gestures.contains(.longPress),
                  !gestures.contains(.clockwise), !gestures.contains(.counterclockwise) else { return nil }
            return start.advanced(by: ButtonGestureRecognizer.longPressThreshold)
        }
    }

    private var presses: [D100HControl: Press] = [:]
    private var order: [D100HControl] = []
    private var deferredClicks: [D100HControl: Instant] = [:]

    var nextDeadline: Instant? {
        nextDeadline(excluding: [])
    }

    func nextDeadline(excluding excluded: Set<D100HControl>) -> Instant? {
        let clicks = deferredClicks.compactMap { excluded.contains($0.key) ? nil : $0.value }
        let holds = presses.compactMap { excluded.contains($0.key) ? nil : $0.value.longPressDeadline }
        return (clicks + holds).min()
    }

    mutating func receive(_ event: D100HEvent, enabled: Set<ButtonGesture>, at time: Instant,
                          excluding excluded: Set<D100HControl> = []) -> Result {
        var result = Result(triggers: advance(to: time, excluding: excluded))
        let control = event.control
        switch event.phase {
        case .down:
            guard control.supportsHold, !enabled.isEmpty else { return result }
            result.handled = true
            guard presses[control] == nil else { return result }

            var press = Press(start: time, gestures: enabled)
            if deferredClicks.removeValue(forKey: control) != nil {
                press.state = .completed
                result.triggers.append(Trigger(control: control, gesture: .doublePress))
            }
            presses[control] = press
            // Combination fallback can replay a press that started before another held button.
            let index = order.firstIndex { (presses[$0]?.start ?? time) > time } ?? order.endIndex
            order.insert(control, at: index)
        case .up:
            guard let press = presses.removeValue(forKey: control) else { return result }
            result.handled = true
            order.removeAll { $0 == control }
            guard press.state == .unresolved else { return result }

            // Defer long presses on chord buttons until release so a late turn can still win.
            if press.gestures.contains(.longPress), press.start.duration(to: time) >= Self.longPressThreshold {
                result.triggers.append(Trigger(control: control, gesture: .longPress))
            } else if press.gestures.contains(.doublePress) {
                deferredClicks[control] = time.advanced(by: Self.doublePressWindow)
            } else {
                result.triggers.append(Trigger(control: control))
            }
        case .step:
            let gesture: ButtonGesture
            switch control {
            case .clockwise: gesture = .clockwise
            case .counterclockwise: gesture = .counterclockwise
            default: return result
            }
            guard let button = order.reversed().first(where: { button in
                guard let press = presses[button] else { return false }
                return press.state != .completed && press.gestures.contains(gesture)
            }) else { return result }
            presses[button]?.state = .turned
            result.handled = true
            result.triggers.append(Trigger(control: button, gesture: gesture))
        }
        return result
    }

    mutating func advance(to time: Instant, excluding excluded: Set<D100HControl> = []) -> [Trigger] {
        var due: [(deadline: Instant, trigger: Trigger)] = []
        for (control, deadline) in deferredClicks where deadline <= time && !excluded.contains(control) {
            deferredClicks.removeValue(forKey: control)
            due.append((deadline, Trigger(control: control)))
        }
        for (control, press) in presses {
            guard !excluded.contains(control), let deadline = press.longPressDeadline, deadline <= time else { continue }
            presses[control]?.state = .completed
            due.append((deadline, Trigger(control: control, gesture: .longPress)))
        }
        return due.sorted {
            if $0.deadline != $1.deadline { return $0.deadline < $1.deadline }
            return $0.trigger.control.rawValue < $1.trigger.control.rawValue
        }.map(\.trigger)
    }
}
