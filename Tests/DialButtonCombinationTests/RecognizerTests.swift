private typealias Recognizer = ButtonCombinationRecognizer

private func down(_ button: D100HControl) -> D100HEvent { .init(control: button, phase: .down) }
private func up(_ button: D100HControl) -> D100HEvent { .init(control: button, phase: .up) }
private func turn(_ control: D100HControl) -> D100HEvent { .init(control: control, phase: .step) }

func testExactButtonChord() throws {
    var recognizer = Recognizer()
    let time = ContinuousClock().now
    let combo = ButtonCombination(buttons: [.upperLeft, .topRight])
    for (first, second) in [(D100HControl.upperLeft, D100HControl.topRight), (.topRight, .upperLeft)] {
        try expectEqual(recognizer.receive(down(first), configured: [combo], at: time), [], "Buffer the first member")
        try expectEqual(recognizer.bufferedButtons, [first], "Expose only the deferred control to the legacy scheduler")
        try expectEqual(recognizer.receive(down(second), configured: [combo], at: time), [.combination(combo)],
                        "The exact set fires immediately in either order")
        try expectEqual(recognizer.receive(down(second), configured: [combo], at: time), [], "Ignore duplicate down reports")
        try expectEqual(recognizer.receive(up(first), configured: [combo], at: time), [], "Suppress the first member release")
        try expectEqual(recognizer.receive(up(second), configured: [combo], at: time), [], "Suppress the second member release")
        try expect(recognizer.nextDeadline == nil && recognizer.bufferedButtons.isEmpty)
    }
}

func testOverlappingButtonChordsPreferLargerMatch() throws {
    var recognizer = Recognizer()
    let start = ContinuousClock().now
    let short = ButtonCombination(buttons: [.topLeft, .topMiddle])
    let long = ButtonCombination(buttons: [.topLeft, .topMiddle, .topRight])
    let configured: Set = [short, long]
    _ = recognizer.receive(down(.topLeft), configured: configured, at: start)
    try expectEqual(recognizer.receive(down(.topMiddle), configured: configured, at: start), [],
                    "A configured strict superset postpones the smaller match")
    try expectEqual(recognizer.nextDeadline, start.advanced(by: Recognizer.overlapWindow), "Use the overlap window for this match")
    let withinWindow = start.advanced(by: Recognizer.overlapWindow - .milliseconds(1))
    try expectEqual(recognizer.receive(down(.topRight), configured: configured, at: withinWindow), [.combination(long)],
                    "The larger exact chord replaces the pending smaller chord")
    try expectEqual(recognizer.receive(up(.topRight), configured: configured, at: withinWindow), [],
                    "Releasing from a larger chord does not fire the smaller chord")
    try expectEqual(recognizer.advance(to: start.advanced(by: .seconds(1))), [], "The smaller chord no longer has a pending deadline")
}

func testCommittedChordDoesNotAlsoDispatchLargerChord() throws {
    var recognizer = Recognizer()
    let start = ContinuousClock().now
    let short = ButtonCombination(buttons: [.topLeft, .topMiddle])
    let long = ButtonCombination(buttons: [.topLeft, .topMiddle, .topRight])
    let configured: Set = [short, long]
    _ = recognizer.receive(down(.topLeft), configured: configured, at: start)
    _ = recognizer.receive(down(.topMiddle), configured: configured, at: start)
    let deadline = try unwrap(recognizer.nextDeadline, "The smaller chord has a deadline")
    try expectEqual(recognizer.advance(to: deadline), [.combination(short)], "Fire the shorter chord when the overlap window ends")
    try expectEqual(recognizer.receive(down(.topRight), configured: configured, at: deadline), [],
                    "A later third button does not fire the larger action in the same sequence")
    try expectEqual(recognizer.receive(up(.topRight), configured: configured, at: deadline),
                    [.input(down(.topRight), at: deadline), .input(up(.topRight), at: deadline)],
                    "The third button remains available to its ordinary action")
}

func testReleaseFinishesPendingChordAndAllowsReuseOfHeldMember() throws {
    var recognizer = Recognizer()
    let time = ContinuousClock().now
    let left = ButtonCombination(buttons: [.upperLeft, .topLeft])
    let right = ButtonCombination(buttons: [.upperLeft, .topRight])
    let both = ButtonCombination(buttons: [.upperLeft, .topLeft, .topRight])
    let configured: Set = [left, right, both]
    _ = recognizer.receive(down(.upperLeft), configured: configured, at: time)
    _ = recognizer.receive(down(.topLeft), configured: configured, at: time)
    try expectEqual(recognizer.receive(up(.topLeft), configured: configured, at: time), [.combination(left)],
                    "Commit the shorter chord if one of its members releases within the window")
    _ = recognizer.receive(down(.topRight), configured: configured, at: time)
    try expectEqual(recognizer.receive(up(.topRight), configured: configured, at: time), [.combination(right)],
                    "An already consumed modifier can be used again after its prior partner releases")
    try expectEqual(recognizer.receive(up(.upperLeft), configured: configured, at: time), [], "Do not replay the consumed modifier")
}

func testExactMatchWithUnrelatedButtonHeld() throws {
    var recognizer = Recognizer()
    let start = ContinuousClock().now
    let later = start.advanced(by: .seconds(1))
    let combo = ButtonCombination(buttons: [.lowerLeft, .topLeft])
    let other = down(.lowerRight)
    try expectEqual(recognizer.receive(other, configured: [combo], at: start), [.input(other, at: start)],
                    "A button outside configured chords keeps its normal timing")
    _ = recognizer.receive(down(.lowerLeft), configured: [combo], at: start)
    try expectEqual(recognizer.receive(down(.topLeft), configured: [combo], at: start), [],
                    "An extra held button prevents an exact match")
    try expectEqual(recognizer.receive(up(.lowerRight), configured: [combo], at: later), [.input(up(.lowerRight), at: later)],
                    "Lifting an unrelated button does not activate a new chord")
    try expectEqual(recognizer.receive(up(.topLeft), configured: [combo], at: later),
                    [.input(down(.topLeft), at: start), .input(up(.topLeft), at: later)], "Preserve the real press duration when replaying a solo button")
}

func testAllDialInputsCombineWithHeldButtons() throws {
    var recognizer = Recognizer()
    let start = ContinuousClock().now
    let later = start.advanced(by: .seconds(4))
    let buttons: Set<D100HControl> = [.upperRight, .lowerLeft]
    let dialControls: [D100HControl] = [.clockwise, .counterclockwise, .heldClockwise, .heldCounterclockwise, .dialPress]
    let configured = Set(dialControls.map { ButtonCombination(buttons: buttons, dial: $0) })
    _ = recognizer.receive(down(.upperRight), configured: configured, at: start)
    _ = recognizer.receive(down(.lowerLeft), configured: configured, at: start)
    try expect(recognizer.nextDeadline == nil, "A dial modifier can wait indefinitely for an input")
    for control in dialControls {
        let input = control == .dialPress ? down(control) : turn(control)
        let expected = Recognizer.Output.combination(ButtonCombination(buttons: buttons, dial: control))
        try expectEqual(recognizer.receive(input, configured: configured, at: later), [expected], "Each dial event works with already consumed held members")
        if control == .dialPress {
            try expectEqual(recognizer.receive(up(control), configured: configured, at: later), [], "Swallow the synthetic release for an assigned click")
        } else {
            try expectEqual(recognizer.receive(input, configured: configured, at: later), [expected], "Every detent fires while the modifiers stay held")
        }
    }
    _ = recognizer.receive(up(.upperRight), configured: configured, at: later)
    let unassigned = turn(.clockwise)
    try expectEqual(recognizer.receive(unassigned, configured: configured, at: later), [.input(unassigned, at: later)],
                    "A partial held set preserves an unassigned turn")
    try expectEqual(recognizer.receive(up(.lowerLeft), configured: configured, at: later), [], "No single button action after matched turns")
}

func testDialCombinationWinsOverSameHeldButtonChord() throws {
    var recognizer = Recognizer()
    let start = ContinuousClock().now
    let later = start.advanced(by: .seconds(3))
    let buttons: Set<D100HControl> = [.lowerLeft, .upperRight]
    let short = ButtonCombination(buttons: buttons)
    let withDial = ButtonCombination(buttons: buttons, dial: .clockwise)
    let larger = ButtonCombination(buttons: buttons.union([.topRight]))
    let configured: Set = [short, withDial, larger]
    _ = recognizer.receive(down(.lowerLeft), configured: configured, at: start)
    try expectEqual(recognizer.receive(down(.upperRight), configured: configured, at: start), [],
                    "An exact dial chord defers the button-only action until release")
    try expectEqual(recognizer.advance(to: later), [], "A held combination can pause before turning")
    try expectEqual(recognizer.receive(turn(.clockwise), configured: configured, at: later), [.combination(withDial)],
                    "A mapped dial step replaces the button-only action")
    try expectEqual(recognizer.receive(up(.upperRight), configured: configured, at: later), [], "No duplicate button-only action on release")
    _ = recognizer.receive(down(.upperRight), configured: configured, at: later)
    try expectEqual(recognizer.receive(up(.upperRight), configured: configured, at: later), [.combination(short)],
                    "When no dial input arrives, release still dispatches the button-only action")

    _ = recognizer.receive(down(.upperRight), configured: configured, at: later)
    try expectEqual(recognizer.receive(down(.topRight), configured: configured, at: later), [.combination(larger)],
                    "A larger button chord can still win before the first release")
}

func testLargerDialCombinationWinsOverButtonChord() throws {
    var recognizer = Recognizer()
    let start = ContinuousClock().now
    let later = start.advanced(by: .seconds(3))
    let short = ButtonCombination(buttons: [.lowerLeft, .upperRight])
    let larger = ButtonCombination(buttons: [.lowerLeft, .upperRight, .topRight], dial: .clockwise)
    let configured: Set = [short, larger]

    _ = recognizer.receive(down(.lowerLeft), configured: configured, at: start)
    try expectEqual(recognizer.receive(down(.upperRight), configured: configured, at: start), [],
                    "Keep the shorter button chord pending while the larger dial combination is possible")
    try expectEqual(recognizer.receive(down(.topRight), configured: configured, at: later), [],
                    "The user can add the final button before turning")
    try expectEqual(recognizer.receive(turn(.clockwise), configured: configured, at: later), [.combination(larger)],
                    "Run the exact three-button dial combination")
    try expectEqual(recognizer.receive(up(.upperRight), configured: configured, at: later), [],
                    "Do not fire the shorter button chord on release")
}

func testUnassignedTurnCanUseExistingGesture() throws {
    var recognizer = Recognizer()
    let start = ContinuousClock().now
    let later = start.advanced(by: .seconds(1))
    let button = D100HControl.lowerLeft
    let combo = ButtonCombination(buttons: [button], dial: .clockwise)
    _ = recognizer.receive(down(button), configured: [combo], at: start)
    try expectEqual(recognizer.receive(turn(.counterclockwise), configured: [combo], legacyTurnButtons: [button], at: later),
                    [.input(down(button), at: start), .input(turn(.counterclockwise), at: later)],
                    "Send the buffered button and the unassigned turn through the existing gesture recognizer")
    try expectEqual(recognizer.receive(turn(.clockwise), configured: [combo], at: later), [.combination(combo)],
                    "A forwarded Hold + Turn button can still modify subsequent exact combinations")
    try expectEqual(recognizer.receive(up(button), configured: [combo], at: later), [.input(up(button), at: later)],
                    "The existing gesture recognizer receives the corresponding release")
}

func testBufferedReleasePreservesDoubleAndLongPressTiming() throws {
    let button = D100HControl.topLeft
    let configured: Set = [ButtonCombination(buttons: [button, .topRight])]
    let start = ContinuousClock().now
    var recognizer = Recognizer()
    var gestures = ButtonGestureRecognizer()

    func send(_ event: D100HEvent, at time: Recognizer.Instant) -> [ButtonGestureRecognizer.Trigger] {
        recognizer.receive(event, configured: configured, at: time).flatMap { output -> [ButtonGestureRecognizer.Trigger] in
            guard case .input(let input, let timestamp) = output else { return [] }
            let enabled: Set<ButtonGesture> = input.phase == .down ? [.doublePress, .longPress] : []
            return gestures.receive(input, enabled: enabled, at: timestamp).triggers
        }
    }

    try expectEqual(send(down(button), at: start), [], "Delay the start until chord intent can be resolved")
    let firstRelease = start.advanced(by: .milliseconds(60))
    try expectEqual(send(up(button), at: firstRelease), [], "The first short press is pending for a double press")
    let nextPress = firstRelease.advanced(by: .milliseconds(250))
    _ = send(down(button), at: nextPress)
    try expectEqual(send(up(button), at: nextPress.advanced(by: .milliseconds(150))), [.init(control: button, gesture: .doublePress)],
                    "Use the captured second down time, even if the second release arrives after the double-press deadline")
    let longPress = start.advanced(by: .seconds(2))
    _ = send(down(button), at: longPress)
    try expectEqual(send(up(button), at: longPress.advanced(by: .seconds(1))), [.init(control: button, gesture: .longPress)],
                    "Replay the first down before release so the existing gesture measures the true long press")
}

func testReplayedButtonRetainsItsOriginalHoldOrder() throws {
    var gestures = ButtonGestureRecognizer()
    let start = ContinuousClock().now
    let later = start.advanced(by: .milliseconds(120))
    _ = gestures.receive(down(.upperRight), enabled: [.clockwise], at: later)
    _ = gestures.receive(down(.lowerLeft), enabled: [.clockwise], at: start)
    let action = gestures.receive(turn(.clockwise), enabled: [], at: later)
    try expectEqual(action.triggers, [.init(control: .upperRight, gesture: .clockwise)],
                    "Prefer the most recently pressed eligible button even after an older event was replayed")
}
