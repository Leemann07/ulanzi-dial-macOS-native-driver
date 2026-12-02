import Foundation

func testButtonCombinationControls() throws {
    let buttons = Set(D100HControl.allCases.filter(\.supportsHold))
    let dialInputs = D100HControl.allCases.filter { $0 == .dialPress || $0.isRotation }
    try expectEqual(buttons.count, 7, "All seven physical buttons can participate in a chord")
    for dial in dialInputs {
        try expect(ButtonCombination(buttons: buttons, dial: dial).isValid, "All dial events can trigger a held combination")
        try expect(!ButtonCombination(buttons: [], dial: dial).isValid, "A dial event alone is an ordinary mapping")
    }
    try expect(!ButtonCombination(buttons: [.topLeft]).isValid, "A single button is an ordinary mapping")
    try expect(!ButtonCombination(buttons: [.topLeft, .dialPress]).isValid, "A knob click cannot be held")
    try expect(!ButtonCombination(buttons: [.topLeft], dial: .topRight).isValid, "Physical buttons belong in the held set")

    let first = ButtonCombination(buttons: [.lowerLeft, .topRight], dial: .heldCounterclockwise)
    let second = ButtonCombination(buttons: [.topRight, .lowerLeft], dial: .heldCounterclockwise)
    try expectEqual(first, second, "Button order does not change the combination")
    try expectEqual(first.title, "Top Right + Lower Left + Press and Turn Counterclockwise", "Use the same control labels as Settings")
    let encoded = try JSONEncoder().encode(first)
    try expectEqual(try JSONDecoder().decode(ButtonCombination.self, from: encoded), second, "Round trip a recorded combination")
}

func testButtonCombinationInheritance() throws {
    let inherited = ButtonCombination(buttons: [.topLeft, .topRight])
    let extra = ButtonCombination(buttons: [.lowerRight], dial: .heldClockwise)
    let profile = DialProfile(application: nil, name: "Editor", identifier: "editor")
    var mappings = DialMappings(profiles: [profile])
    try expect(mappings.combinationSnapshot(profileID: profile.id) == nil, "Profiles without configured combinations need no snapshot")

    mappings.setCombinationAction(.media(.volumeUp), for: inherited, profileID: nil)
    mappings.setCombinationAction(.text("Resize"), for: extra, profileID: profile.id)
    try expectEqual(mappings.effectiveCombinations(profileID: profile.id), [inherited: .media(.volumeUp), extra: .text("Resize")],
                    "An application can add a combination alongside inherited bindings")

    mappings.setCombinationAction(DialAction.none, for: inherited, profileID: profile.id)
    try expectEqual(mappings.effectiveCombinations(profileID: profile.id)[inherited], DialAction.none,
                    "An explicit unassigned override disables the inherited action")
    mappings.setCombinationAction(nil, for: inherited, profileID: profile.id)
    try expectEqual(mappings.effectiveCombinations(profileID: profile.id)[inherited], .media(.volumeUp),
                    "Reset restores the inherited action")

    mappings.profiles[0].combinations = mappings.combinationSnapshot(profileID: profile.id)
    mappings.profiles[0].inheritsCombinations = false
    mappings.setCombinationAction(nil, for: extra, profileID: profile.id)
    mappings.setCombinationAction(.media(.volumeDown), for: inherited, profileID: nil)
    try expectEqual(mappings.effectiveCombinations(profileID: profile.id), [inherited: .media(.volumeUp)],
                    "A standalone copy keeps only its own actions")
    mappings.setCombinationAction(nil, for: inherited, profileID: profile.id)
    mappings.setCombinationAction(DialAction.none, for: inherited, profileID: nil)
    try expectEqual(mappings.combinationSnapshot(profileID: profile.id), [:], "An explicitly isolated empty profile stays isolated")
    try expect(mappings.fallbackCombinations == nil, "Removing the last default clears its optional settings")
}
