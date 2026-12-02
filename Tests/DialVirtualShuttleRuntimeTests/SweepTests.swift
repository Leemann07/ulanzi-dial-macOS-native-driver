func testSweepPrefersLongestAssignedTransition() throws {
    var shuttle = SteppedShuttle(trigger: .upperLeft)
    let adjacentStart = VirtualShuttleControl.transition(from: 0, to: 1)
    let longest = VirtualShuttleControl.transition(from: 0, to: 3)
    let shorter = VirtualShuttleControl.transition(from: 1, to: 3)
    let adjacent = VirtualShuttleControl.transition(from: 2, to: 3)

    let first = try unwrap(shuttle.turn(1, at: 0), "The initial detent must move the shuttle")
    try expectEqual(first.transitions { $0 == adjacentStart }, [adjacentStart], "Each detent is dispatched as it arrives")
    _ = shuttle.turn(1, at: 80)
    let arrival = try unwrap(shuttle.turn(1, at: 160), "A third detent must reach Right 3")
    try expectEqual(arrival.from, 2, "Observed movement still starts at the previous detent")
    try expectEqual(arrival.to, 3, "The zone action still follows the actual detent")
    try expectEqual(arrival.crossedTransitions, [adjacent], "Show the observed arrow alongside the assigned inference")
    try expectEqual(arrival.transitions { [longest, shorter, adjacent].contains($0) }, [longest],
                    "Only the longest assigned transition at this destination fires")
    try expectEqual(arrival.transitions { [shorter, adjacent].contains($0) }, [shorter],
                    "An origin inside the sweep can start the longest available mapping")
    try expectEqual(arrival.transitions { $0 == adjacent }, [adjacent], "Preserve existing adjacent mappings")
}

func testSweepResetsOnPauseAndReversal() throws {
    var shuttle = SteppedShuttle(trigger: .upperLeft)
    _ = shuttle.turn(1, at: 0)
    let beforePause = try unwrap(shuttle.turn(1, at: 500), "The turn at the sweep boundary must move")
    try expectEqual(beforePause.sweepStart, 0, "Detents exactly 500 milliseconds apart stay in the same sweep")
    let afterPause = try unwrap(shuttle.turn(1, at: 1_001), "The turn after a pause must move")
    try expect(afterPause.sweepStart == nil, "A pause of more than 500 milliseconds starts a new sweep")
    let afterNextTurn = try unwrap(shuttle.turn(1, at: 1_010), "The next clockwise turn must move")
    try expectEqual(afterNextTurn.sweepStart, 2, "The new sweep starts at the last settled position")
    let reversal = try unwrap(shuttle.turn(-1, at: 1_020), "The first reversed detent must move")
    try expect(reversal.sweepStart == nil, "A reversal immediately clears the previous sweep")
    let destination = try unwrap(shuttle.turn(-1, at: 1_030), "The second reversed detent must move")
    let reversed = VirtualShuttleControl.transition(from: 4, to: 2)
    try expectEqual(destination.transitions { $0 == reversed }, [reversed], "Transitions can start at a reversal")
}

func testShuttleReturnDoesNotInheritSweepOrigins() throws {
    for trigger in [VirtualShuttleTrigger.upperLeft, .dial, .dialToggle] {
        var shuttle = SteppedShuttle(trigger: trigger)
        for step in 0..<3 { _ = shuttle.turn(1, at: step * 80) }
        let returned = try unwrap(shuttle.returnToCenter(at: 180), "Returning to center must produce its own movement")
        let direct = VirtualShuttleControl.transition(from: 3, to: 0)
        let earlier = VirtualShuttleControl.transition(from: 2, to: 0)
        try expect(returned.sweepStart == nil, "Returning to center never joins the preceding detents")
        try expectEqual(returned.transitions { $0 == direct || $0 == earlier }, [direct],
                        "The return's exact binding still wins")
        try expectEqual(returned.transitions { $0 == earlier }, [], "Do not infer an earlier starting point across a return")
        try expectEqual(returned.transitions { returned.crossedTransitions.contains($0) }, returned.crossedTransitions,
                        "Absent an exact binding, dispatch each assigned crossed adjacent edge in order")
        shuttle.activate(at: 200)
        let first = try unwrap(shuttle.turn(-1, at: 200), "The first detent in a fresh activation must move")
        try expect(first.from == 0 && first.sweepStart == nil, "A new activation starts from center")
    }
}

func testEveryDirectedTransitionCanBeInferred() throws {
    for trigger in [VirtualShuttleTrigger.upperLeft, .dial, .dialToggle] {
        for from in VirtualShuttleControl.zoneRange {
            for to in VirtualShuttleControl.zoneRange where from != to {
                var shuttle = SteppedShuttle(trigger: trigger)
                for _ in 0..<abs(from) { _ = shuttle.turn(from.signum(), at: 0) }
                let direction = (to - from).signum()
                var observed: [VirtualShuttleControl] = []
                let assigned = VirtualShuttleControl.transition(from: from, to: to)
                for step in 0..<abs(to - from) {
                    let movement = try unwrap(shuttle.turn(direction, at: 510 + step * 25), "Each planned detent must move")
                    observed += movement.transitions { $0 == assigned }
                }
                try expectEqual(observed, [assigned], "Reach \(assigned.title) once with \(trigger.title)")
            }
        }
    }
}

private struct SteppedShuttle {
    let trigger: VirtualShuttleTrigger
    private let origin = ContinuousClock().now
    private var session = VirtualShuttleSession()

    init(trigger: VirtualShuttleTrigger) {
        self.trigger = trigger
        activate(at: 0)
    }

    mutating func activate(at milliseconds: Int) {
        if let button = trigger.button {
            _ = send(.init(control: button, phase: .down), at: milliseconds)
        } else if trigger == .dialToggle {
            _ = click(at: milliseconds)
        }
    }

    mutating func turn(_ direction: Int, at milliseconds: Int) -> VirtualShuttleSession.Movement? {
        let control: D100HControl = direction < 0 ? .heldCounterclockwise : .heldClockwise
        return send(.init(control: control, phase: .step), at: milliseconds)
    }

    mutating func returnToCenter(at milliseconds: Int) -> VirtualShuttleSession.Movement? {
        if trigger == .dialToggle { return click(at: milliseconds) }
        let event = trigger.button.map { D100HEvent(control: $0, phase: .up) } ?? .init(control: .clockwise, phase: .step)
        return send(event, at: milliseconds)
    }

    private mutating func click(at milliseconds: Int) -> VirtualShuttleSession.Movement? {
        let movement = send(.init(control: .dialPress, phase: .down), at: milliseconds)
        _ = send(.init(control: .dialPress, phase: .up), at: milliseconds)
        return movement
    }

    private mutating func send(_ event: D100HEvent, at milliseconds: Int) -> VirtualShuttleSession.Movement? {
        let time = origin.advanced(by: .milliseconds(milliseconds))
        return session.receive(event, trigger: trigger, idleMilliseconds: 650, at: time).movement
    }
}
