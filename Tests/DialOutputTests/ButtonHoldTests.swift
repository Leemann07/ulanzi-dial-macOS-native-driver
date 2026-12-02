@MainActor
func testOneShotPresses() throws {
    let hold = ButtonHold()
    defer { hold.cancel() }
    var fired: [D100HControl] = []
    var releases = 0
    for (control, mode) in [(D100HControl.topLeft, ButtonRepeatMode.once), (.topLeft, .once),
                            (.dialPress, .hold), (.clockwise, .interval(milliseconds: 50))] {
        hold.begin(control, mode: mode, canContinue: { true }, perform: { fired.append(control) }, release: { releases += 1 })
    }
    hold.begin(.topMiddle, mode: .hold, canContinue: { false }, perform: { fired.append(.topMiddle) })
    hold.cancel()
    try expect(fired == [.topLeft, .topLeft, .dialPress, .clockwise], "Deliver one-shot actions only to an available target")
    try expect(releases == 0, "A one-shot action has no held output to release")
}

@MainActor
func testHeldButtons() throws {
    let hold = ButtonHold()
    defer { hold.cancel() }
    var pressed: [D100HControl] = []
    var released: [D100HControl] = []
    func begin(_ control: D100HControl) {
        hold.begin(control, mode: .hold, canContinue: { true }, perform: { pressed.append(control) }, release: { released.append(control) })
    }
    begin(.upperLeft)
    begin(.upperLeft)
    begin(.upperRight)
    try expect(pressed == [.upperLeft, .upperRight], "Ignore duplicate downs for a held button")
    hold.end(.topLeft)
    hold.end(.upperLeft)
    hold.end(.upperLeft)
    try expect(released == [.upperLeft], "Only the control that came up is released")
    hold.cancel()
    hold.cancel()
    try expect(released == [.upperLeft, .upperRight], "Cancel releases each remaining control once")
    begin(.upperRight)
    hold.end(.upperRight)
    try expect(pressed == [.upperLeft, .upperRight, .upperRight] && released == [.upperLeft, .upperRight, .upperRight],
               "The same control can be pressed again after cancellation")
}

@MainActor
func testIntervalPress() async throws {
    let hold = ButtonHold()
    defer { hold.cancel() }
    var fired = 0
    var releases = 0
    hold.begin(.topMiddle, mode: .interval(milliseconds: 20), canContinue: { true }, perform: {
        fired += 1
        if fired == 3 { hold.end(.topMiddle) }
    }, release: { releases += 1 })
    try expect(fired == 1, "A repeat press sends its first action immediately")
    try await waitForOutput("The repeat run reaches its third action") { fired >= 3 }
    // Let a separate repeat run make progress before checking the cancelled one.
    var independent = 0
    hold.begin(.topRight, mode: .interval(milliseconds: 20), canContinue: { true }, perform: {
        independent += 1
        if independent == 3 { hold.end(.topRight) }
    })
    try await waitForOutput("The independent repeat run reaches its third action") { independent >= 3 }
    try expect(fired == 3 && releases == 0, "A repeat run stops on release without generating a held-key release")
}

@MainActor
func testHoldLosesTarget() async throws {
    let hold = ButtonHold()
    defer { hold.cancel() }
    var canContinue = true
    var presses = 0
    var releases = 0
    hold.begin(.lowerRight, mode: .hold, canContinue: { canContinue }, perform: { presses += 1 }, release: { releases += 1 })
    canContinue = false
    try await waitForOutput("A held output is released when the target disappears") { releases > 0 }
    hold.end(.lowerRight)
    try expect(presses == 1 && releases == 1, "Losing the target releases held output once")
}
