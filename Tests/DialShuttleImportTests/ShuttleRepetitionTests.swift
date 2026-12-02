func testShuttleRingRepetitionImport() throws {
    let backup = try artificialBackup([
        "button-2": ["kind": "typeText", "text": "Mark", "note": "Marker", "repeatIntervalMilliseconds": 140],
        "shuttle--1": ["kind": "scroll", "scrollDirection": "up", "smoothShuttleScroll": true],
        "shuttle--2": ["kind": "shortcut", "shortcut": ["keyCode": 49, "keyLabel": "Space"],
                      "legacyRepeatCount": -1, "note": "Hold playback"],
        "shuttle-2": ["kind": "system", "systemAction": "volumeUp", "repeatIntervalMilliseconds": 200,
                     "legacyRepeatCount": 5, "legacyRepeatDelay": 1_000],
        "shuttle-3": ["kind": "typeText", "text": "Repeat", "legacyRepeatCount": 4, "legacyRepeatDelay": 600],
        "shuttle-0": ["kind": "typeText", "text": "Center", "legacyRepeatCount": 2,
                     "legacyRepeatDelay": 90, "legacyStartDelay": -2, "repeatsWhileHeld": false],
        "shuttle-transition:0:1": ["kind": "typeText", "text": "Step", "note": "Advance",
                                   "legacyRepeatCount": 3, "repeatIntervalMilliseconds": 100,
                                   "legacyStartDelay": 70, "repeatsWhileHeld": false],
        "shuttle-transition:1:2": ["kind": "typeText", "text": "Single", "repeatIntervalMilliseconds": 200],
        "shuttle-transition:2:3": ["kind": "typeText", "text": "Normal", "legacyRepeatCount": 1,
                                   "legacyRepeatDelay": 0, "legacyStartDelay": -2],
    ])
    let imported = ShuttleSettingsImport(backup: backup, model: .express)
    let bindings = imported.mappings.effectiveVirtualShuttle(profileID: "artificial").bindings
    let transition = VirtualShuttleControl.transition(from: 0, to: 1)
    try expectEqual(bindings[.zone(-1)]?.action, .smoothScroll(.up, pixels: 48), "Retain smooth zone scrolling")
    try expectEqual(bindings[.zone(-2)]?.heldShortcut(for: .zone(-2)), Shortcut(keyCode: 49, modifiers: 0, keyName: "Space"),
                    "Keep the shortcut down while the position is active")
    try expectEqual(bindings[.zone(-2)]?.note, "Hold playback", "Store a position's source note")
    try expectEqual(bindings[.zone(2)]?.repeatInterval(for: .zone(2)), 200, "Retain the source interval while in the zone")
    try expectEqual(bindings[.zone(2)]?.eventRepetition, nil, "Legacy timing in a held position retains the source's continuous mode")
    try expectEqual(bindings[.zone(3)]?.repeatInterval(for: .zone(3)), 150, "Read a legacy position rate from the total delay and count")
    try expectEqual(bindings[transition]?.finiteRepetition(for: transition),
                    .init(count: 3, intervalMilliseconds: 100, startDelayMilliseconds: 70),
                    "Retain a finite transition sequence and its explicit timing")
    try expectEqual(bindings[transition]?.note, "Advance", "Store a transition's source note")
    try expectEqual(bindings[.zone(0)]?.finiteRepetition(for: .zone(0)),
                    .init(count: 2, intervalMilliseconds: 45, startDelayMilliseconds: 0),
                    "Retain finite Center repeats without treating a legacy sentinel as a delay")
    let preview = try unwrap(imported.previews.first, "Review the imported settings")
    try expect(preview.issues.contains { $0.source.contains("Right 1 → Right 2") },
               "Review a nonfinite interval on a transition that cannot stay held")
    try expect(!preview.issues.contains { $0.source.contains("Right 2 → Right 3") },
               "Ordinary transition defaults and legacy sentinels produce no warning")
    try expectEqual(preview.rows.first { $0.destination == .topLeft }?.repeatMode, .interval(milliseconds: 140),
                    "Review the physical repeat rate before importing")

    let collapsed = ShuttleSettingsImport(backup: backup, model: .express, ringMapping: .pressAndTurn)
    try expect(collapsed.previews.first?.issues.contains {
        $0.kind == .adjusted && $0.source.contains("Center → Right 1")
    } == true, "Report finite repeat timing lost when a transition becomes a single dial step")

    let data = try DialSettingsArchive.allSettings(imported.mappings).encode()
    let decoded = try DialSettingsArchive.decode(data)
    try expectEqual(decoded.mappings.effectiveVirtualShuttle(profileID: "artificial").bindings[transition], bindings[transition],
                    "Keep event timing and the original note when exporting and reopening the imported profile")
}
