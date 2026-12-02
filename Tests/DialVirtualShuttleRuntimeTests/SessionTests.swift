func testDisabled() throws {
    var session = VirtualShuttleSession()
    let time = ContinuousClock().now
    for event in [D100HEvent(control: .heldClockwise, phase: .step), D100HEvent(control: .upperLeft, phase: .down)] {
        try expect(!session.receive(event, trigger: .off, idleMilliseconds: 650, at: time).consumed,
                   "Disabled mode leaves the legacy mapping in charge")
    }
    try expect(session.position == nil && session.deadline == nil)
}

func testSideClutches() throws {
    let start = ContinuousClock().now
    for trigger in [VirtualShuttleTrigger.upperLeft, .lowerLeft, .upperRight, .lowerRight] {
        var session = VirtualShuttleSession()
        let button = try unwrap(trigger.button, "Select a physical trigger")
        let down = D100HEvent(control: button, phase: .down)
        let up = D100HEvent(control: button, phase: .up)
        let unrelated = D100HEvent(control: .topLeft, phase: .down)
        let right = D100HEvent(control: .clockwise, phase: .step)
        let left = D100HEvent(control: .heldCounterclockwise, phase: .step)
        try expect(!session.receive(right, trigger: trigger, idleMilliseconds: 650, at: start).consumed)
        try expect(session.receive(down, trigger: trigger, idleMilliseconds: 650, at: start).consumed)
        try expect(session.position == 0, "A side press activates the overlay at center")
        try expect(!session.receive(unrelated, trigger: trigger, idleMilliseconds: 650, at: start).consumed)
        try expectEqual(session.receive(right, trigger: trigger, idleMilliseconds: 650, at: start).movement,
                        .init(from: 0, to: 1), "A regular dial step advances the shuttle while holding the button")
        try expectEqual(session.receive(left, trigger: trigger, idleMilliseconds: 650, at: start).movement,
                        .init(from: 1, to: 0), "Knob-held turns also advance the active side clutch")
        _ = session.receive(right, trigger: trigger, idleMilliseconds: 650, at: start)
        let release = session.receive(up, trigger: trigger, idleMilliseconds: 650, at: start)
        try expect(release.consumed && release.movement == .init(from: 1, to: 0))
        try expect(session.position == nil && session.deadline == nil, "A real up event ends the session immediately")
        try expect(!session.receive(right, trigger: trigger, idleMilliseconds: 650, at: start).consumed)
    }
}

func testZoneBounds() throws {
    var session = VirtualShuttleSession()
    let time = ContinuousClock().now
    let trigger = VirtualShuttleTrigger.lowerLeft
    _ = session.receive(.init(control: .lowerLeft, phase: .down), trigger: trigger, idleMilliseconds: 650, at: time)
    for count in 0..<10 {
        let result = session.receive(.init(control: .clockwise, phase: .step), trigger: trigger, idleMilliseconds: 650, at: time)
        try expect(result.consumed, "The physical dial remains reserved at the bound")
        try expectEqual(result.movement?.to, count < 7 ? count + 1 : nil, "No fake transition at the positive limit")
    }
    for _ in 0..<14 {
        try expect(session.receive(.init(control: .counterclockwise, phase: .step), trigger: trigger,
                                   idleMilliseconds: 650, at: time).movement != nil)
    }
    try expectEqual(session.position, -7, "Reverse back across center to the negative limit")
    let limit = session.receive(.init(control: .counterclockwise, phase: .step), trigger: trigger, idleMilliseconds: 650, at: time)
    try expect(limit.consumed && limit.movement == nil)
}

func testTransitionOrder() throws {
    let movement = VirtualShuttleSession.Movement(from: 3, to: 0)
    let direct = VirtualShuttleControl.transition(from: 3, to: 0)
    let edges: [VirtualShuttleControl] = [.transition(from: 3, to: 2), .transition(from: 2, to: 1), .transition(from: 1, to: 0)]
    try expectEqual(movement.transitions(isAssigned: { _ in true }), [direct], "Explicit jump replaces all crossed edges")
    try expectEqual(movement.transitions(isAssigned: { edges.contains($0) }), edges, "Otherwise fire crossed edges toward center")
    let reverse = VirtualShuttleSession.Movement(from: -2, to: 0)
    try expectEqual(reverse.transitions(isAssigned: { $0 != .transition(from: -2, to: 0) }),
                    [.transition(from: -2, to: -1), .transition(from: -1, to: 0)], "Traverse negative zones in reverse order")
}

func testManualCenter() throws {
    var session = VirtualShuttleSession()
    let time = ContinuousClock().now
    let trigger = VirtualShuttleTrigger.upperRight
    for event in [D100HEvent(control: .upperRight, phase: .down), D100HEvent(control: .clockwise, phase: .step)] {
        _ = session.receive(event, trigger: trigger, idleMilliseconds: 650, at: time)
    }
    let center = session.receive(.init(control: .counterclockwise, phase: .step), trigger: trigger, idleMilliseconds: 650, at: time)
    try expect(center.movement == .init(from: 1, to: 0) && session.position == 0)
    let release = session.receive(.init(control: .upperRight, phase: .up), trigger: trigger, idleMilliseconds: 650, at: time)
    try expect(release.consumed && release.movement == nil && session.position == nil,
               "The release at center must not fire a second center event")
}

func testKnobTimeout() throws {
    var session = VirtualShuttleSession()
    let start = ContinuousClock().now
    let held = D100HEvent(control: .heldCounterclockwise, phase: .step)
    let ordinary = D100HEvent(control: .clockwise, phase: .step)
    let tap = D100HEvent(control: .dialPress, phase: .down)
    try expect(!session.receive(tap, trigger: .dial, idleMilliseconds: 650, at: start).consumed,
               "The virtual dial trigger does not replace a normal click")
    try expectEqual(session.receive(held, trigger: .dial, idleMilliseconds: 650, at: start).movement,
                    .init(from: 0, to: -1), "A held rotation activates without an independent knob-down report")
    let next = start.advanced(by: .milliseconds(600))
    _ = session.receive(held, trigger: .dial, idleMilliseconds: 650, at: next)
    try expect(session.expire(at: start.advanced(by: .milliseconds(650))) == nil, "Each held step refreshes the timeout")
    let finish = session.receive(ordinary, trigger: .dial, idleMilliseconds: 650, at: next)
    try expect(!finish.consumed && finish.movement == .init(from: -2, to: 0),
               "Free rotation resets the shuttle and still reaches the normal dial mapping")
    _ = session.receive(held, trigger: .dial, idleMilliseconds: -1, at: start)
    let minimum = VirtualShuttleSettings.idleRange.lowerBound
    try expect(session.expire(at: start.advanced(by: .milliseconds(minimum - 1))) == nil)
    try expectEqual(session.expire(at: start.advanced(by: .milliseconds(minimum))),
                    .init(from: -1, to: 0), "An idle session returns exactly once at the clamped deadline")
    try expect(session.expire(at: start.advanced(by: .seconds(1))) == nil)
}

func testDialToggleClickAndRotation() throws {
    var session = VirtualShuttleSession()
    let start = ContinuousClock().now
    let pressed = D100HEvent(control: .dialPress, phase: .down)
    let released = D100HEvent(control: .dialPress, phase: .up)
    let turn = D100HEvent(control: .clockwise, phase: .step)
    let heldTurn = D100HEvent(control: .heldClockwise, phase: .step)
    func receive(_ event: D100HEvent, at time: VirtualShuttleSession.Instant) -> VirtualShuttleSession.Result {
        session.receive(event, trigger: .dialToggle, idleMilliseconds: 250, at: time)
    }

    try expect(!receive(turn, at: start).consumed && !receive(heldTurn, at: start).consumed,
               "Both turn inputs are available to ordinary mappings before toggling on")
    try expect(receive(released, at: start).consumed && session.position == nil,
               "An unmatched synthetic release cannot enter the shuttle")
    let activation = receive(pressed, at: start)
    try expect(activation.consumed && activation.movement == nil && session.position == 0,
               "The first event of a click enters Center without firing a transition")
    try expect(receive(released, at: start).consumed && session.position == 0,
               "The second event of the same click leaves the shuttle active")
    try expect(!receive(.init(control: .topLeft, phase: .down), at: start).consumed,
               "Physical buttons remain available while the shuttle is active")
    try expectEqual(receive(turn, at: start).movement, .init(from: 0, to: 1), "Regular turns move the active shuttle")
    try expectEqual(receive(heldTurn, at: start).movement, .init(from: 1, to: 2, sweepStart: 0),
                    "Press-and-turn uses the same detent sweep while toggled on")

    let later = start.advanced(by: .seconds(30))
    try expect(session.deadline == nil && session.expire(at: later) == nil && session.position == 2,
               "An idle toggle remains active at its current position")
    let deactivation = receive(pressed, at: later)
    try expect(deactivation.consumed && deactivation.movement == .init(from: 2, to: 0) && session.position == nil,
               "One more click returns to Center once and ends the session")
    let release = receive(released, at: later)
    try expect(release.consumed && release.movement == nil && session.position == nil,
               "The synthetic release cannot re-enable the shuttle")
    try expect(!receive(turn, at: later).consumed && !receive(heldTurn, at: later).consumed,
               "Ordinary dial mappings resume immediately after toggling off")

    _ = receive(pressed, at: later)
    _ = receive(released, at: later)
    let centered = receive(pressed, at: later)
    _ = receive(released, at: later)
    try expect(centered.consumed && centered.movement == nil && session.position == nil,
               "Toggling off at Center does not fire another Center action")
}

func testDialToggleContextReset() throws {
    var session = VirtualShuttleSession()
    let time = ContinuousClock().now
    let pressed = D100HEvent(control: .dialPress, phase: .down)
    let released = D100HEvent(control: .dialPress, phase: .up)
    let turn = D100HEvent(control: .counterclockwise, phase: .step)
    func receive(_ event: D100HEvent, trigger: VirtualShuttleTrigger = .dialToggle) -> VirtualShuttleSession.Result {
        session.receive(event, trigger: trigger, idleMilliseconds: 650, at: time)
    }

    _ = receive(pressed)
    _ = receive(released)
    _ = receive(turn)
    session.cancel()
    try expect(receive(released).consumed && session.position == nil, "A late release cannot toggle after cancellation")
    try expect(!receive(turn).consumed && session.position == nil, "Cancelling clears the latched state in the next app")

    _ = receive(pressed)
    _ = receive(released)
    _ = receive(turn)
    let changed = receive(turn, trigger: .off)
    try expect(!changed.consumed && changed.movement == nil && session.position == nil,
               "Changing the trigger discards the latched position without dispatching a return")
}

func testSilentCancellation() throws {
    var session = VirtualShuttleSession()
    let time = ContinuousClock().now
    let activation = D100HEvent(control: .lowerRight, phase: .down)
    let turn = D100HEvent(control: .clockwise, phase: .step)
    let release = D100HEvent(control: .lowerRight, phase: .up)
    _ = session.receive(activation, trigger: .lowerRight, idleMilliseconds: 250, at: time)
    _ = session.receive(turn, trigger: .lowerRight, idleMilliseconds: 250, at: time)
    try expect(session.expire(at: time.advanced(by: .seconds(60))) == nil && session.position == 1,
               "A stationary physical clutch stays active until release or cancellation")
    session.cancel()
    try expect(session.position == nil && session.deadline == nil)
    try expect(session.receive(release, trigger: .lowerRight, idleMilliseconds: 250, at: time).movement == nil,
               "A late release after a context reset cannot dispatch into the new app or profile")
}
