import CoreGraphics

@MainActor
func testSmoothScrollCombinesDetents() async throws {
    let scroller = SmoothScroller()
    defer { scroller.cancel() }
    var directions: [ScrollDirection] = []
    var total = 0
    var secondSinkCalls = 0
    scroller.trigger(direction: .down, pixels: 31, modifiers: .control, canContinue: { true }) { direction, pixels, _ in
        directions.append(direction)
        total += pixels
    }
    scroller.trigger(direction: .down, pixels: 20, modifiers: .control, canContinue: { true }) { _, _, _ in
        secondSinkCalls += 1
    }
    try await waitForOutput("Both detents are delivered through the existing run") { total >= 51 }
    try expect(total == 51 && directions.allSatisfy { $0 == .down } && secondSinkCalls == 0,
               "Combining detents neither duplicates output nor changes the original destination")
}

@MainActor
func testSmoothScrollReplacesRun() async throws {
    let scroller = SmoothScroller()
    defer { scroller.cancel() }
    var oldCalls = 0
    var middleCalls = 0
    var total = 0
    var correctModifiers = true
    scroller.trigger(direction: .up, pixels: 120, modifiers: .control, canContinue: { true }) { _, _, _ in oldCalls += 1 }
    scroller.trigger(direction: .right, pixels: 81, modifiers: .control, canContinue: { true }) { _, _, _ in middleCalls += 1 }
    let flags = KeyboardModifiers(rawValue: KeyboardModifiers.shift.rawValue | CGEventFlags.maskAlphaShift.rawValue)
    scroller.trigger(direction: .right, pixels: 32, modifiers: flags, canContinue: { true }) { direction, pixels, modifiers in
        correctModifiers = correctModifiers && direction == .right && modifiers == .shift
        total += pixels
    }
    try await waitForOutput("The replacement run is delivered") { total >= 32 }
    try expect(total == 32 && oldCalls == 0 && middleCalls == 0 && correctModifiers,
               "A direction or modifier change replaces stale output and strips unrelated modifier bits")
}

@MainActor
func testSmoothScrollLosesTarget() async throws {
    let scroller = SmoothScroller()
    defer { scroller.cancel() }
    var targetAvailable = true
    var targetChecks = 0
    var staleCalls = 0
    scroller.trigger(direction: .up, pixels: 100, modifiers: [], canContinue: {
        targetChecks += 1
        return targetAvailable
    }) { _, _, _ in staleCalls += 1 }
    targetAvailable = false
    try await waitForOutput("The timer checks whether the original target still accepts input") { targetChecks > 1 }
    var total = 0
    scroller.trigger(direction: .up, pixels: 29, modifiers: [], canContinue: { true }) { _, pixels, _ in total += pixels }
    try await waitForOutput("The new target receives its independent scroll") { total >= 29 }
    try expect(total == 29 && staleCalls == 0, "Losing a target stops its pending output")
}
