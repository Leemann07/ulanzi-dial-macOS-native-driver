import Foundation

private let start = ContinuousClock().now
private func at(_ milliseconds: Int) -> ContinuousClock.Instant { start.advanced(by: .milliseconds(milliseconds)) }

private func send(_ recognizer: inout ButtonGestureRecognizer, _ control: D100HControl, _ phase: D100HPhase,
          _ milliseconds: Int, enabled: Set<ButtonGesture> = []) -> ButtonGestureRecognizer.Result {
    recognizer.receive(D100HEvent(control: control, phase: phase), enabled: enabled, at: at(milliseconds))
}

private let press = ButtonGestureRecognizer.Trigger(control: .topLeft)
private let double = ButtonGestureRecognizer.Trigger(control: .topLeft, gesture: .doublePress)
private let long = ButtonGestureRecognizer.Trigger(control: .topLeft, gesture: .longPress)
private let clockwise = ButtonGestureRecognizer.Trigger(control: .topLeft, gesture: .clockwise)

func testLegacyGestureBehavior() throws {
    var recognizer = ButtonGestureRecognizer()
    try expectEqual(send(&recognizer, .topLeft, .down, 0).handled, false, "Legacy Press passes through immediately")
    try expectEqual(send(&recognizer, .topLeft, .up, 1).handled, false, "Legacy release passes through")
    try expectEqual(send(&recognizer, .dialPress, .down, 2, enabled: [.longPress]).handled, false, "Dial click passes through")
    try expectEqual(recognizer.nextDeadline, nil, "Legacy inputs schedule no work")
}

func testDeferredSinglePress() throws {
    var recognizer = ButtonGestureRecognizer()
    try expectEqual(send(&recognizer, .topLeft, .down, 0, enabled: [.doublePress]).triggers, [], "First down defers Press")
    try expectEqual(send(&recognizer, .topLeft, .down, 10, enabled: [.doublePress]).triggers, [], "Duplicate down is ignored")
    try expectEqual(send(&recognizer, .topLeft, .up, 30).triggers, [], "First release starts the double-press window")
    try expectEqual(recognizer.nextDeadline, at(330), "Double-press deadline follows release")
    try expectEqual(recognizer.advance(to: at(329)), [], "Single is deferred through the window")
    try expectEqual(recognizer.advance(to: at(330)), [press], "Single dispatches once when the window expires")
    try expectEqual(recognizer.advance(to: at(380)), [], "Single was removed from the queue")
}

func testDoublePress() throws {
    var recognizer = ButtonGestureRecognizer()
    _ = send(&recognizer, .topLeft, .down, 400, enabled: [.doublePress, .longPress])
    _ = send(&recognizer, .topLeft, .up, 440)
    try expectEqual(send(&recognizer, .topLeft, .down, 650, enabled: [.doublePress, .longPress]).triggers, [double], "Second down recognizes Double Press")
    try expectEqual(recognizer.advance(to: at(1200)), [], "Double Press suppresses Long Press")
    try expectEqual(send(&recognizer, .topLeft, .up, 1250).triggers, [], "Double Press suppresses both singles")
}

func testLongPress() throws {
    var recognizer = ButtonGestureRecognizer()
    _ = send(&recognizer, .topLeft, .down, 1300, enabled: [.longPress])
    try expectEqual(recognizer.advance(to: at(1799)), [], "Long Press waits through its threshold")
    try expectEqual(recognizer.advance(to: at(1800)), [long], "Long Press fires while held")
    try expectEqual(send(&recognizer, .topLeft, .up, 1850).triggers, [], "Long Press suppresses the release action")
    _ = send(&recognizer, .topLeft, .down, 1900, enabled: [.longPress])
    try expectEqual(send(&recognizer, .topLeft, .up, 1940).triggers, [press], "A short press fires once upon release")
}

func testChords() throws {
    var recognizer = ButtonGestureRecognizer()
    _ = send(&recognizer, .topLeft, .down, 2000, enabled: [.clockwise, .longPress])
    try expectEqual(recognizer.nextDeadline, nil, "A chord keeps Long Press eligible at release")
    try expectEqual(send(&recognizer, .heldClockwise, .step, 2400).handled, false, "Knob press and turn retains its own mapping")
    try expectEqual(send(&recognizer, .counterclockwise, .step, 2500).handled, false, "An unassigned direction falls through")
    try expectEqual(send(&recognizer, .clockwise, .step, 2600).triggers, [clockwise], "Late turn selects the button chord")
    try expectEqual(send(&recognizer, .clockwise, .step, 2610).triggers, [clockwise], "Every detent dispatches its chord action")
    try expectEqual(send(&recognizer, .topLeft, .up, 2700).triggers, [], "Chord suppresses both Press and Long Press")
    try expectEqual(send(&recognizer, .clockwise, .step, 2800).handled, false, "Ordinary dial resumes after release")
    _ = send(&recognizer, .topLeft, .down, 3000, enabled: [.clockwise, .longPress])
    try expectEqual(send(&recognizer, .topLeft, .up, 3600).triggers, [long], "Long Press without a chord fires upon release")
}

func testMultipleHeldButtons() throws {
    var recognizer = ButtonGestureRecognizer()
    _ = send(&recognizer, .topLeft, .down, 3800, enabled: [.clockwise])
    _ = send(&recognizer, .lowerRight, .down, 3801, enabled: [.clockwise, .counterclockwise])
    try expectEqual(send(&recognizer, .clockwise, .step, 3802).triggers,
           [ButtonGestureRecognizer.Trigger(control: .lowerRight, gesture: .clockwise)], "Latest eligible button wins a chord")
    try expectEqual(send(&recognizer, .counterclockwise, .step, 3803).triggers,
           [ButtonGestureRecognizer.Trigger(control: .lowerRight, gesture: .counterclockwise)], "Opposite chord stays independent")
    _ = send(&recognizer, .lowerRight, .up, 3804)
    try expectEqual(send(&recognizer, .clockwise, .step, 3805).triggers, [clockwise], "Earlier held button remains available")
    recognizer = ButtonGestureRecognizer()
    try expectEqual(send(&recognizer, .clockwise, .step, 3806).handled, false, "Context reset clears held buttons")
}

func testConcurrentDeadlines() throws {
    var recognizer = ButtonGestureRecognizer()
    _ = send(&recognizer, .lowerRight, .down, 0, enabled: [.doublePress])
    _ = send(&recognizer, .topLeft, .down, 1, enabled: [.doublePress])
    _ = send(&recognizer, .topRight, .down, 2, enabled: [.longPress])
    _ = send(&recognizer, .lowerRight, .up, 10)
    _ = send(&recognizer, .topLeft, .up, 10)

    try expectEqual(recognizer.nextDeadline, at(310), "Expose the earliest deadline across controls")
    try expectEqual(recognizer.advance(to: at(520)), [
        press, ButtonGestureRecognizer.Trigger(control: .lowerRight),
        ButtonGestureRecognizer.Trigger(control: .topRight, gesture: .longPress),
    ], "Dispatch in deadline order and break ties by physical control")
    try expectEqual(recognizer.nextDeadline, nil, "All due actions leave the timer queue")
}

func testDoublePressDeadlineBoundary() throws {
    var recognizer = ButtonGestureRecognizer()
    _ = send(&recognizer, .topLeft, .down, 0, enabled: [.doublePress])
    _ = send(&recognizer, .topLeft, .up, 30)
    let next = send(&recognizer, .topLeft, .down, 330, enabled: [.doublePress])
    try expectEqual(next.triggers, [press], "An input on the deadline expires the first single before processing the next press")
    _ = send(&recognizer, .topLeft, .up, 350)
    try expectEqual(recognizer.advance(to: at(650)), [press], "The second press opens its own single-press window")
}
