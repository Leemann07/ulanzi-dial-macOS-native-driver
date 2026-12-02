import Foundation

func testMacroCoding() throws {
    let macro = DialMacro(id: "sample", name: "Cycle", groups: [
        [MacroStep(action: .text("First"), delayMilliseconds: 16, repeatCount: 2, repeatIntervalMilliseconds: 12),
         MacroStep(delayMilliseconds: 14), MacroStep(action: .text("Last"))],
        [MacroStep(action: .text("Second Group"))],
    ])
    let restored = try JSONDecoder().decode(DialMacro.self, from: JSONEncoder().encode(macro))
    try expectEqual(restored, macro, "Macro coding preserves group membership, order and timings")
}

func testStepLimits() throws {
    let oversized = MacroStep(action: .text("Repeated"), delayMilliseconds: Int.max, repeatCount: Int.max,
                              repeatIntervalMilliseconds: Int.max)
    try expectEqual(oversized.delay, 60_000, "Limit an oversized start delay")
    try expectEqual(oversized.repeatInterval, 60_000, "Limit an oversized repeat delay")
    try expectEqual(oversized.repetitions, 100, "Limit the number of repeated actions")

    let negative = MacroStep(action: .text("Repeated"), delayMilliseconds: -1, repeatCount: -1,
                             repeatIntervalMilliseconds: -1)
    try expectEqual(negative.delay, 0, "Normalize a negative start delay")
    try expectEqual(negative.repeatInterval, 0, "Normalize a negative repeat delay")
    try expectEqual(negative.repetitions, 1, "Normalize a negative repeat count")
    try expectEqual(MacroStep(action: .switchProfile(.next), repeatCount: 5).repetitions, 1,
                    "A profile switch executes once")
    try expect(!MacroStep(action: .mouse(.leftLock)).isSupported, "A macro cannot leave mouse buttons locked")
    try expect(!MacroStep(action: .smoothScroll(.down, pixels: 16)).isSupported,
               "A macro cannot buffer asynchronous smooth scrolling")
}
