import Foundation

func testCopyPhysicalBindingPreservesOptions() throws {
    var saved = DialMappings()
    let action = DialAction.shortcut(.defaultShortcut)
    let options = MappingOptions(note: "Preview playback", repeatMode: .interval(milliseconds: 245))
    saved.setAction(action, for: .topLeft, profileID: nil)
    saved.setOptions(options, for: .topLeft, profileID: nil)

    let edit = try PreparedPresetEdit(.init(operations: []), current: saved, physicalTransfers: [
        .init(kind: .copy, profileID: nil, source: .topLeft, destination: .topRight)
    ])

    try expectEqual(edit.before, saved, "Preparation keeps saved mappings intact")
    try expectEqual(edit.after.action(for: .topRight, profileID: nil), action, "Copy the exact key code")
    try expectEqual(edit.after.options(for: .topRight, profileID: nil), options, "Copy the interval and note")
    try expectEqual(edit.after.options(for: .topLeft, profileID: nil), options, "Retain the options at the source")
    try expectEqual(edit.review.rows.map(\.title), [D100HControl.topRight.displayName], "Review the changed control")
    try expect(edit.review.rows.first?.after.contains(options.note) == true, "Include the note in the review")
}

func testMoveInheritedPhysicalBinding() throws {
    let profile = DialProfile(name: "Editing", identifier: "editing")
    var saved = DialMappings()
    saved.profiles = [profile]
    let action = DialAction.media(.mute)
    let options = MappingOptions(note: "Desk audio", repeatMode: .interval(milliseconds: 450))
    saved.setAction(action, for: .topLeft, profileID: nil)
    saved.setOptions(options, for: .topLeft, profileID: nil)

    let edit = try PreparedPresetEdit(.init(operations: []), current: saved, physicalTransfers: [
        .init(kind: .move, profileID: profile.id, source: .topLeft, destination: .lowerRight)
    ])

    try expectEqual(edit.after.action(for: .topLeft, profileID: nil), action, "Leave the shared mapping intact")
    try expectEqual(edit.after.profile(withID: profile.id)?.overrides[.topLeft], DialAction.none, "Mask inherited source")
    try expectEqual(edit.after.options(for: .topLeft, profileID: profile.id), MappingOptions(), "Clear source options")
    try expectEqual(edit.after.action(for: .lowerRight, profileID: profile.id), action, "Move the inherited action")
    try expectEqual(edit.after.options(for: .lowerRight, profileID: profile.id), options, "Move the inherited options")
    try expectEqual(edit.review.rows.count, 2, "Review both changes together")
}

func testSwapUsesPreTurnPhysicalBindings() throws {
    var saved = DialMappings()
    let left = DialAction.smoothScroll(.up, pixels: 31, modifiers: .shift)
    let right = DialAction.scroll(.down, lines: 2, modifiers: .option)
    saved.setAction(left, for: .counterclockwise, profileID: nil)
    saved.setOptions(.init(note: "Up"), for: .counterclockwise, profileID: nil)
    saved.setAction(right, for: .clockwise, profileID: nil)
    saved.setOptions(.init(note: "Down"), for: .clockwise, profileID: nil)
    let turn: [PhysicalBindingTransfer] = [
        .init(kind: .swap, profileID: nil, source: .counterclockwise, destination: .clockwise)
    ]

    let prior = try PreparedPresetEdit(.init(operations: []), current: saved, physicalTransfers: turn)
    try expectEqual(prior.after.action(for: .clockwise, profileID: nil), left, "Transfer the exact scroll parameters")
    try expectEqual(prior.after.action(for: .counterclockwise, profileID: nil), right, "Keep the original second action")
    try expectEqual(prior.after.options(for: .counterclockwise, profileID: nil).note, "Down", "Swap notes as well")

    let operation = PresetEditOperation(kind: .binding, trigger: "topLeft", action: "media", value: "mute")
    let followUp = try PreparedPresetEdit(.init(operations: [operation]), current: saved, revising: prior, physicalTransfers: turn)
    var expected = saved
    expected.setAction(.media(.mute), for: .topLeft, profileID: nil)
    try expectEqual(followUp.after, expected, "Restore the raw slots after swapping twice")
    try expectEqual(followUp.review.rows.map(\.title), [D100HControl.topLeft.displayName], "Keep only the unrelated edit")
}

func testPhysicalTransfersUseOnePreTurnSnapshot() throws {
    var saved = DialMappings()
    saved.setAction(.text("One"), for: .topLeft, profileID: nil)
    saved.setAction(.text("Two"), for: .topMiddle, profileID: nil)
    let transfers: [PhysicalBindingTransfer] = [
        .init(kind: .copy, profileID: nil, source: .topLeft, destination: .topMiddle),
        .init(kind: .copy, profileID: nil, source: .topMiddle, destination: .topRight)
    ]
    let operation = PresetEditOperation(kind: .binding, trigger: "topLeft", action: "text", value: "Three")
    let edit = try PreparedPresetEdit(.init(operations: [operation]), current: saved, physicalTransfers: transfers)

    try expectEqual(edit.after.action(for: .topLeft, profileID: nil), .text("Three"), "Apply the independent assignment")
    try expectEqual(edit.after.action(for: .topMiddle, profileID: nil), .text("One"), "Read before the independent assignment")
    try expectEqual(edit.after.action(for: .topRight, profileID: nil), .text("Two"), "Read before another transfer writes")
}

func testMoveStagedBindingRestoresSource() throws {
    let profile = DialProfile(name: "Editing", identifier: "editing")
    var saved = DialMappings()
    saved.profiles = [profile]
    saved.setAction(.text("Shared"), for: .clockwise, profileID: nil)
    saved.setOptions(.init(note: "Shared note"), for: .clockwise, profileID: nil)
    let staged = PresetEditOperation(kind: .binding, profileID: profile.id, trigger: "clockwise", action: "text",
                                     value: "Draft", note: "Draft note")
    let prior = try PreparedPresetEdit(.init(operations: [staged]), current: saved)
    let transfers: [PhysicalBindingTransfer] = [
        .init(kind: .move, profileID: profile.id, source: .clockwise, destination: .counterclockwise, restoresSource: true)
    ]

    try PhysicalBindingTransfer.validate(transfers, in: prior.after, revising: prior)
    let followUp = try PreparedPresetEdit(.init(operations: []), current: saved, revising: prior, physicalTransfers: transfers)

    try expectEqual(followUp.after.profile(withID: profile.id)?.overrides[.clockwise], nil, "Restore inheritance of the source")
    try expectEqual(followUp.after.profile(withID: profile.id)?.options?[.clockwise], nil, "Restore option inheritance")
    try expectEqual(followUp.after.action(for: .clockwise, profileID: profile.id), .text("Shared"), "Read the saved source action")
    try expectEqual(followUp.after.action(for: .counterclockwise, profileID: profile.id), .text("Draft"), "Transfer the staged action")
    try expectEqual(followUp.after.options(for: .counterclockwise, profileID: profile.id).note, "Draft note", "Transfer the staged note")
    try expectEqual(followUp.review.rows.map(\.title), [D100HControl.counterclockwise.displayName], "Review the net change")
}

func testRejectIncompatiblePhysicalTransfers() throws {
    var saved = DialMappings()
    saved.setAction(.shortcut(.defaultShortcut), for: .topLeft, profileID: nil)
    saved.setOptions(.init(repeatMode: .hold), for: .topLeft, profileID: nil)
    saved.setAction(.none, for: .topMiddle, profileID: nil)
    saved.setAction(.smoothScroll(.down, pixels: 50), for: .clockwise, profileID: nil)
    saved.virtualShuttle = .init(trigger: .dialToggle)
    let rejected: [[PhysicalBindingTransfer]] = [
        [.init(kind: .copy, profileID: nil, source: .topLeft, destination: .counterclockwise)],
        [.init(kind: .move, profileID: nil, source: .clockwise, destination: .topMiddle)],
        [.init(kind: .copy, profileID: nil, source: .topMiddle, destination: .topRight)],
        [.init(kind: .copy, profileID: nil, source: .topLeft, destination: .dialPress)],
        [.init(kind: .move, profileID: nil, source: .topLeft, destination: .topRight, restoresSource: true)],
        [.init(kind: .copy, profileID: nil, source: .topLeft, destination: .topRight),
         .init(kind: .move, profileID: nil, source: .clockwise, destination: .topRight)],
    ]
    for transfers in rejected {
        do {
            _ = try PreparedPresetEdit(.init(operations: []), current: saved, physicalTransfers: transfers)
            try fail("Invalid transfer should produce no review: \(transfers)")
        } catch is PresetEditTransactionError {}
    }
    let transfers: [PhysicalBindingTransfer] = [.init(kind: .copy, profileID: nil, source: .topLeft, destination: .topRight)]
    let assignment = PresetEditOperation(kind: .binding, trigger: "topRight", action: "media", value: "mute")
    do {
        _ = try PreparedPresetEdit(.init(operations: [assignment]), current: saved, physicalTransfers: transfers)
        try fail("Overlapping writes should produce no review")
    } catch PresetEditTransactionError.malformedOperation {}
}
