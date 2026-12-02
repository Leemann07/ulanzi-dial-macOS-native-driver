import Foundation

@MainActor
private func waitForActions(_ description: String, until condition: () -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(3))
    while !condition() {
        if clock.now >= deadline { try fail("Timed out waiting for \(description)") }
        try await Task.sleep(for: .milliseconds(2))
    }
}

@MainActor
func testMacroTiming() async throws {
    let runner = MacroRunner()
    let macro = DialMacro(name: "Timed", groups: [[
        MacroStep(action: .text("First"), delayMilliseconds: 16, repeatCount: 2, repeatIntervalMilliseconds: 12),
        MacroStep(delayMilliseconds: 14),
        MacroStep(action: .text("Last")),
    ]])
    let clock = ContinuousClock()
    var actions: [DialAction] = []
    var times: [ContinuousClock.Instant] = []
    let began = clock.now
    runner.run(macro, canContinue: { true }) {
        actions.append($0)
        times.append(clock.now)
    }

    try await waitForActions("both repeats and the last step") { actions.count >= 3 }
    try expectEqual(actions, [.text("First"), .text("First"), .text("Last")], "Execute repeat and wait steps in order")
    try expect(began.duration(to: times[0]) >= .milliseconds(16), "Delay before the first step")
    try expect(times[0].duration(to: times[1]) >= .milliseconds(12), "Delay between repeats")
    try expect(times[1].duration(to: times[2]) >= .milliseconds(14), "Wait-only step")
}

@MainActor
func testMacroGroupCycling() async throws {
    let runner = MacroRunner()
    let macro = DialMacro(name: "Cycle", groups: [
        [MacroStep(action: .text("First"))], [MacroStep(action: .text("Second"))],
    ])
    var actions: [DialAction] = []
    for expectedCount in 1...3 {
        runner.run(macro, canContinue: { true }) { actions.append($0) }
        try await waitForActions("group \(expectedCount)") { actions.count >= expectedCount }
    }
    try expectEqual(actions, [.text("First"), .text("Second"), .text("First")], "Each activation advances the group and wraps")

    runner.cancel(resetGroups: true)
    runner.run(macro, canContinue: { true }) { actions.append($0) }
    try await waitForActions("the first group after reset") { actions.count >= 4 }
    try expectEqual(actions.last, .text("First"), "Reset returns to the first group")
}

@MainActor
func testReplacingMacro() async throws {
    let runner = MacroRunner()
    let delayed = DialMacro(name: "Delayed", groups: [[MacroStep(action: .text("Do not send"), delayMilliseconds: 35)]])
    let immediate = DialMacro(name: "Immediate", groups: [[MacroStep(action: .text("Replacement"))]])
    var actions: [DialAction] = []
    runner.run(delayed, canContinue: { true }) { actions.append($0) }
    runner.run(immediate, canContinue: { true }) { actions.append($0) }

    try await waitForActions("the replacement action") { !actions.isEmpty }
    // A canceled step must still be absent after its original deadline.
    try await Task.sleep(for: .milliseconds(60))
    try expectEqual(actions, [.text("Replacement")], "A replacement suppresses the original delayed step")
}

@MainActor
func testCancellingMacro() async throws {
    let runner = MacroRunner()
    let macro = DialMacro(name: "Delayed", groups: [[MacroStep(action: .text("Do not send"), delayMilliseconds: 35)]])
    var actions: [DialAction] = []
    runner.run(macro, canContinue: { true }) { actions.append($0) }
    runner.cancel()

    try await Task.sleep(for: .milliseconds(60))
    try expect(actions.isEmpty, "Cancellation clears pending output")
}

@MainActor
func testMacroFocusLoss() async throws {
    let runner = MacroRunner()
    let macro = DialMacro(name: "Focus", groups: [[
        MacroStep(action: .text("Expected")),
        MacroStep(action: .text("Wrong App"), delayMilliseconds: 20),
    ]])
    var foregroundMatches = true
    var checks = 0
    var actions: [DialAction] = []
    runner.run(macro, canContinue: {
        checks += 1
        return foregroundMatches
    }) {
        actions.append($0)
        foregroundMatches = false
    }

    try await waitForActions("the target checks before and between steps") { checks >= 3 }
    try expectEqual(actions, [.text("Expected")], "Only the initial application receives output")
}

@MainActor
func testInvalidMacroGroup() async throws {
    let runner = MacroRunner()
    let macro = DialMacro(name: "Nested", groups: [[
        MacroStep(action: .text("Do not send")),
        MacroStep(action: .macro("nested")),
    ]])
    var actions: [DialAction] = []
    runner.run(macro, canContinue: { true }) { actions.append($0) }

    try await Task.sleep(for: .milliseconds(20))
    try expect(actions.isEmpty, "An invalid group cannot emit partial output")
}
