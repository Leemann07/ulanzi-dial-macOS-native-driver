import Foundation

func testShuttleBackup() throws {
    let backup = try readShuttleFixture()
    try expect(Set(backup.models) == [.express, .proV1, .proV2], "Decode each supported model from a Shuttle OSS backup")
}

func testXpressControls() throws {
    let backup = try readShuttleFixture()
    let xpress = ShuttleSettingsImport(backup: backup, model: .express, includeDefaults: true,
                                       ringMapping: .pressAndTurn, resolveApplication: { _ in nil })
    let sideKeys = try unwrap(xpress.mappings.profile(withID: "fixture-manual"), "Find the manual Xpress profile")
    try expect(sideKeys.application == nil, "Keep a manual source profile manual")
    try expect(sideKeys.overrides[.lowerLeft]?.summary == "⌘A" && sideKeys.overrides[.lowerRight] == .media(.mute),
           "Map both Xpress side buttons by hand position")
    try expect(sideKeys.options?[.lowerLeft]?.note == "Select all", "Keep the source description on the imported control")
    try expect(sideKeys.overrides[.counterclockwise] == .scroll(.up, lines: 1) && sideKeys.overrides[.clockwise]?.summary == "→",
           "Map jog turns independently")
    try expect(sideKeys.overrides[.heldCounterclockwise] == .media(.volumeDown) && sideKeys.overrides[.heldClockwise] == .macro("fixture-macro"),
           "Map center departures to the corresponding pressed turn")
    let preview = try unwrap(xpress.previews.first { $0.id == "fixture-manual" }, "Find the manual Xpress preview")
    let previewSources = Dictionary(uniqueKeysWithValues: preview.rows.compactMap { row in
        row.sourceControl.map { (row.destination, $0) }
    })
    try expect(previewSources[.lowerLeft] == .button(1) && previewSources[.counterclockwise] == .jog(-1) &&
           previewSources[.heldClockwise] == .ring(1), "Focus button, jog, and ring hotspots from the mapping rows")
    try expectEqual(preview.rows.first { $0.destination == .lowerLeft }?.note, "Select all",
                    "Show the saved note in the import review")
    try expect(sideKeys.overrides[.dialPress] == DialAction.none && xpress.previews.contains { preview in
        preview.issues.contains { $0.source == "Shuttle Center" && $0.kind == .skipped }
    }, "The ring returning to center must not run a dial-click action")
}

func testXpressSideChoices() throws {
    let backup = try readShuttleFixture()
    let upperXpress = ShuttleSettingsImport(backup: backup, model: .express,
                                            xpressSides: .init(left: .upper, right: .upper))
    try expect(upperXpress.mappings.action(for: .upperLeft, profileID: "fixture-manual").summary == "⌘A" &&
           upperXpress.mappings.action(for: .upperRight, profileID: "fixture-manual") == .media(.mute), "Choose both upper side positions")
    try expect(upperXpress.mappings.action(for: .lowerLeft, profileID: "fixture-manual") == .none, "Leave the other side position unassigned")
}

func testProV1Controls() throws {
    let backup = try readShuttleFixture()
    let v1 = ShuttleSettingsImport(backup: backup, model: .proV1)
    try expect(v1.mappings.profiles.count == 1, "Do not copy a profile lacking mappings for the selected model")
    try expect(v1.mappings.action(for: .lowerLeft, profileID: "fixture-manual") == .text("Original Pro") &&
           v1.mappings.action(for: .lowerRight, profileID: "fixture-manual") == .macro("fixture-macro") &&
           v1.mappings.action(for: .upperRight, profileID: "fixture-manual") == .media(.playPause), "Map the Pro v1 side positions")
    try expect(v1.mappings.options(for: .upperLeft, profileID: "fixture-manual").repeatMode == .interval(milliseconds: 90),
           "Preserve repeat intervals on physical buttons")
    try expectEqual(v1.mappings.action(for: .dialPress, profileID: "fixture-manual"), .none,
                    "Leave Dial Click free")
    let website = "https://example.com/shuttle-fixture"
    try expectEqual(v1.mappings.action(for: .topLeft, profileID: "fixture-manual"), .openWebsite(website),
                    "Map Pro v1 Button 6 to Top Left")
    let websiteBackup = try artificialBackup(["button-7": ["kind": "openWebsite", "websiteAddress": website]], model: .proV1)
    let websiteImport = ShuttleSettingsImport(backup: websiteBackup, model: .proV1)
    try expectEqual(websiteImport.mappings.action(for: .topMiddle, profileID: "artificial"), .openWebsite(website),
                    "Keep Button 7 in the top row and preserve website actions")
}

func testProV2Controls() throws {
    let backup = try readShuttleFixture()
    let v2 = ShuttleSettingsImport(backup: backup, model: .proV2)
    try expect(v2.mappings.action(for: .upperRight, profileID: "fixture-manual") == .mouse(.right, modifiers: .shift) &&
           v2.mappings.action(for: .lowerLeft, profileID: "fixture-manual") == .modifierHold(.option) &&
           v2.mappings.action(for: .lowerRight, profileID: "fixture-manual") == .switchProfile(.profile("fixture-finder")),
           "Map all four Pro v2 side positions")
    try expect(v2.mappings.options(for: .upperLeft, profileID: "fixture-manual").repeatMode == .hold, "Preserve shortcuts held until release")
    try expectEqual(v2.mappings.action(for: .topLeft, profileID: "fixture-manual"), .media(.mute),
                    "Map Pro v2 Button 6 to Top Left")
    try expect(v2.mappings.macros == nil, "Skip macros unused by selected layouts")
}
