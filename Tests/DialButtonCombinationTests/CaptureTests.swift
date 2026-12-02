func testCaptureUsesHeldSetOnRelease() throws {
    var capture = ButtonCombinationCapture()
    let buttons: Set<D100HControl> = [.topLeft, .lowerLeft, .upperRight]
    for button in buttons { capture.receive(.init(control: button, phase: .down)) }
    try expect(capture.combination == nil, "Wait until release so recording can include every pressed button")
    capture.receive(.init(control: .lowerLeft, phase: .up))
    try expectEqual(capture.combination, ButtonCombination(buttons: buttons), "Record the complete held set")
    capture.receive(.init(control: .clockwise, phase: .step))
    try expectEqual(capture.combination, ButtonCombination(buttons: buttons), "Freeze the first complete recording")
}

func testCaptureRecordsDialAndIgnoresStaleReleases() throws {
    for control in D100HControl.allCases where control == .dialPress || control.isRotation {
        var capture = ButtonCombinationCapture()
        capture.receive(.init(control: .topLeft, phase: .down))
        capture.clearPressedButtons()
        capture.receive(.init(control: .topLeft, phase: .up))
        capture.receive(.init(control: control, phase: control == .dialPress ? .down : .step))
        try expect(capture.combination == nil, "A standalone knob event after a focus change cannot form a chord")
        capture.receive(.init(control: .lowerRight, phase: .down))
        capture.receive(.init(control: .dialPress, phase: .up))
        try expect(capture.combination == nil, "The knob's synthetic up does not record a second click")
        capture.receive(.init(control: control, phase: control == .dialPress ? .down : .step))
        try expectEqual(capture.combination, ButtonCombination(buttons: [.lowerRight], dial: control),
                        "Record the dial input with the currently held button")
    }
}

func testCaptureContinuesAfterPreviewReadsACombination() throws {
    var capture = ButtonCombinationCapture()
    capture.receive(.init(control: .topLeft, phase: .down))
    capture.receive(.init(control: .clockwise, phase: .step))
    try expectEqual(capture.takeCombination(), ButtonCombination(buttons: [.topLeft], dial: .clockwise),
                    "Return the current dial combination")
    try expect(capture.takeCombination() == nil, "Consume the pending combination exactly once")
    capture.receive(.init(control: .counterclockwise, phase: .step))
    try expectEqual(capture.takeCombination(), ButtonCombination(buttons: [.topLeft], dial: .counterclockwise),
                    "Keep a held button across repeated movements in Preview")
    capture.receive(.init(control: .topLeft, phase: .up))
    capture.receive(.init(control: .clockwise, phase: .step))
    try expect(capture.takeCombination() == nil, "Do not reuse a released button")
}
