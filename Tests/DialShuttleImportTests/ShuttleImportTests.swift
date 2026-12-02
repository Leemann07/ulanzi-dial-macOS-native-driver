import Foundation

func testShuttleProfileScopes() throws {
    let backup = try readShuttleFixture()
    let xpress = ShuttleSettingsImport(backup: backup, model: .express, includeDefaults: true, resolveApplication: { _ in nil })
    try expect(xpress.includesFallback && xpress.mappings.fallback[.topLeft] == .system(.brightnessUp),
               "Import All Applications as real fallback settings alongside selected profiles")
    try expectEqual(Set(xpress.mappings.profiles.map(\.id)), Set(backup.profiles.map(\.id)),
                    "Do not create a duplicate manual profile for the All Applications mappings")
    try expect(xpress.mappings.automaticProfile(for: "com.apple.finder") == "fixture-finder", "Preserve the source application identifier and default")
    try expect(xpress.mappings.profile(withID: "fixture-finder")?.application?.id == "com.apple.finder", "An unavailable app keeps its bundle ID")
}

func testShuttleFallbackSelection() throws {
    let backup = try readShuttleFixture()
    let local = DialMappings(fallback: [.topLeft: .text("Local")],
                             virtualShuttle: .init(trigger: .lowerRight, idleMilliseconds: 1320, showsOverlay: false),
                             fallbackCombinations: [.init(buttons: [.topLeft, .topRight]): .text("Local chord")])
    let defaultsOnly = ShuttleSettingsImport(backup: backup, model: .express, selectedProfileIDs: [],
                                             includeDefaults: true, resolveApplication: { _ in nil })
    try expect(defaultsOnly.hasImportableSettings && defaultsOnly.includesFallback && defaultsOnly.mappings.profiles.isEmpty,
               "Selecting just All Applications can import without creating any profile")
    let merged = ShuttleSettingsImport.merge(defaultsOnly.mappings, into: local, includeFallback: defaultsOnly.includesFallback)
    try expectEqual(merged.mappings.fallback[.topLeft], .system(.brightnessUp), "Apply the selected source defaults")
    try expect(merged.mappings.effectiveCombinations(profileID: nil).isEmpty, "An imported blank global chord bank clears old chords")
    try expectEqual(merged.mappings.virtualShuttle?.trigger, .off,
                    "The fixture's All Applications has no ring bank, so it leaves the Virtual Shuttle off")
    try expectEqual(merged.mappings.virtualShuttle?.idleMilliseconds, 1320, "Preserve existing timeout preferences")
    try expectEqual(merged.mappings.virtualShuttle?.showsOverlay, false, "Preserve the existing overlay preference")

    let profilesOnly = ShuttleSettingsImport(backup: backup, model: .express, includeDefaults: false)
    let rejected = ShuttleSettingsImport.merge(profilesOnly.mappings, into: local, includeFallback: profilesOnly.includesFallback)
    try expectEqual(rejected.mappings.fallback, local.fallback, "Unchecking All Applications leaves the local mappings intact")
    try expectEqual(rejected.mappings.fallbackCombinations, local.fallbackCombinations, "Unchecking All Applications preserves local chords")
    try expectEqual(rejected.mappings.virtualShuttle, local.virtualShuttle, "Unchecking All Applications preserves driver defaults")
}

func testShuttleCombinationImport() throws {
    let defaults: [String: Any] = ["actions": [:], "combinations": [
        "1+2": ["kind": "typeText", "text": "Default chord"],
        "3|jog-left": ["kind": "none"],
        "3|shuttle-1": ["kind": "scroll", "scrollDirection": "down"],
    ]]
    let profiles: [[String: Any]] = [[
        "id": "local", "name": "Local", "targetBundleID": "", "devices": ["express": [
            "actions": [:], "combinations": [
                "1+2": ["kind": "none"],
                "4|jog-right": ["kind": "typeText", "text": "Jog chord"],
            ],
        ]],
    ], [
        "id": "isolated", "name": "Isolated", "targetBundleID": "", "devices": ["express": [
            "actions": [:], "combinations": ["1+2": ["kind": "none"]], "inheritsCombinations": false,
        ]],
    ]]
    let payload = try JSONSerialization.data(withJSONObject: [
        "version": 1, "mappings": ["defaults": ["express": defaults], "profiles": profiles],
    ])
    let plan = ShuttleSettingsImport(backup: try ShuttleSettingsBackup.decode(payload), model: .express, includeDefaults: true)
    let buttons = ButtonCombination(buttons: [.lowerLeft, .topLeft])
    let jog = ButtonCombination(buttons: [.topRight], dial: .clockwise)
    try expectEqual(plan.mappings.fallbackCombinations, [buttons: .text("Default chord")], "Keep the representable, assigned global chord")
    try expectEqual(plan.mappings.profile(withID: "local")?.combinations, [jog: .text("Jog chord")],
                    "Translate the assigned jog chord without keeping a blank suppression record")
    try expectEqual(plan.mappings.effectiveCombinations(profileID: "local"), [jog: .text("Jog chord")],
                    "Do not inherit the suppressed source default chord")
    try expectEqual(plan.mappings.profile(withID: "isolated")?.inheritsCombinations, false, "Preserve source chord isolation")
    try expect(plan.mappings.profile(withID: "isolated")?.combinations == nil, "Create no records for unassigned chords")
    let preview = try unwrap(plan.previews.first { $0.id == nil }, "Review the All Applications imports")
    try expectEqual(preview.combinationRows.count, 1, "Preview the assigned chord")
    try expect(preview.issues.contains { $0.kind == .skipped && $0.message.contains("independent Shuttle ring") },
               "Report a source combination that cannot be represented")
}

func testImportedMacroTiming() throws {
    let backup = try readShuttleFixture()
    let xpress = ShuttleSettingsImport(backup: backup, model: .express, includeDefaults: true, resolveApplication: { _ in nil })
    let macro = xpress.mappings.macros?.first
    try expect(macro?.groups.count == 2 && macro?.groups.first?.first == MacroStep(action: .text("Sample tool"), delayMilliseconds: 30),
           "Keep macro groups and the first-step delay")
    try expect(macro?.groups.first?.last?.repetitions == 3 && macro?.groups.first?.last?.repeatInterval == 40 && macro?.groups.first?.last?.delay == 55,
           "Preserve Shuttle macro repeat timing")
}

func testImportedSystemControls() throws {
    let backup = try artificialBackup([
        "button-2": ["kind": "macro", "macroID": "tile"],
        "jog-left": ["kind": "system", "systemAction": "spaceLeft"],
        "jog-right": ["kind": "system", "systemAction": "spaceRight"],
    ], macros: [[
        "id": "tile", "name": "Tile Window", "groups": [[
            ["action": ["kind": "system", "systemAction": "tileWindowLeft"], "delayMilliseconds": 0],
        ]],
    ]])
    let plan = ShuttleSettingsImport(backup: backup, model: .express)
    try expectEqual(plan.mappings.action(for: .counterclockwise, profileID: "artificial"), .system(.spaceLeft),
                    "Import the left Space action as a native system control")
    try expectEqual(plan.mappings.action(for: .clockwise, profileID: "artificial"), .system(.spaceRight),
                    "Import the right Space action as a native system control")
    try expectEqual(plan.mappings.action(for: .topLeft, profileID: "artificial"), .macro("tile"),
                    "Retain the button assignment that invokes the imported macro")
    try expectEqual(plan.mappings.macros?.first?.groups.first?.first?.action, .system(.tileWindowLeft),
                    "Preserve a window tiling action inside an imported macro")
}

func testDeselectedProfile() throws {
    let backup = try readShuttleFixture()
    let partial = ShuttleSettingsImport(backup: backup, model: .proV2, selectedProfileIDs: ["fixture-manual"])
    try expect(partial.mappings.action(for: .lowerRight, profileID: "fixture-manual") == .none && partial.previews.first?.issues.contains {
        $0.source == "Button 15" && $0.kind == .skipped
    } == true, "Do not follow a switch into a deselected profile")
}

func testShuttleMerge() throws {
    let backup = try readShuttleFixture()
    let v2 = ShuttleSettingsImport(backup: backup, model: .proV2)
    let application = v2.mappings.profile(withID: "fixture-finder")?.application
    let local = DialMappings(fallback: [.clockwise: .text("Existing")], profiles: [
        DialProfile(application: application, name: "Local Finder", identifier: "fixture-finder"),
    ], defaultProfiles: ["com.apple.finder": "fixture-finder"])
    let merged = DialSettingsArchive.allSettings(v2.mappings).merge(into: local, includeFallback: false).mappings
    try expect(merged.fallback == local.fallback && merged.automaticProfile(for: "com.apple.finder") == "fixture-finder",
           "Existing Dial mappings and automatic defaults stay intact")
    if case .switchProfile(.profile(let target)) = merged.action(for: .lowerRight, profileID: "fixture-manual") {
        try expect(target != "fixture-finder" && merged.profile(withID: target)?.name == "Finder Editing (Imported)",
               "Rewrite a source switch when its target ID collides with a local profile")
    } else {
        try fail("The merged mapping should retain its source profile switch")
    }
}

func testShuttleGestureIsolation() throws {
    let backup = try readShuttleFixture()
    let imported = ShuttleSettingsImport(backup: backup, model: .proV2, resolveApplication: { _ in nil })
    try expect(imported.mappings.profiles.allSatisfy { $0.gestures == nil && $0.inheritsGestures == false },
               "Shuttle profiles have no extra trigger records")

    let archive = try DialSettingsArchive.decode(DialSettingsArchive.allSettings(imported.mappings).encode())
    let local = DialMappings(fallbackGestures: [.lowerLeft: [.doublePress: .text("Existing")]])
    var merged = archive.merge(into: local, includeFallback: false).mappings
    let id = "fixture-manual"
    try expect(merged.profile(withID: id)?.gestures == nil, "Serializing and merging keep the extra trigger bank empty")
    try expectEqual(merged.gestureAction(for: .doublePress, control: .lowerLeft, profileID: id), .none,
                    "Keep the imported profile independent of existing Dial gestures")

    merged.setGestureAction(.text("Added later"), for: .longPress, control: .topLeft, profileID: nil)
    try expectEqual(merged.gestureAction(for: .longPress, control: .topLeft, profileID: id), .none,
                    "Keep the imported profile independent of newly assigned defaults")

    merged.setGestureAction(.text("Profile gesture"), for: .clockwise, control: .topLeft, profileID: id)
    merged.setGestureAction(nil, for: .doublePress, control: .lowerLeft, profileID: id)
    try expectEqual(merged.gestureAction(for: .doublePress, control: .lowerLeft, profileID: id), .text("Existing"),
                    "Use All Applications restores inheritance for the selected trigger")
    try expectEqual(merged.gestureAction(for: .longPress, control: .topLeft, profileID: id), .none,
                    "Restoring one trigger keeps the other defaults suppressed")
    try expectEqual(merged.gestureAction(for: .clockwise, control: .topLeft, profileID: id), .text("Profile gesture"),
                    "Restoring one trigger preserves configured profile gestures")
}

func testUnsupportedAssignments() throws {
    let smooth: [String: Any] = ["kind": "scroll", "scrollDirection": "down", "smoothShuttleScroll": true]
    let invalidMacro: [String: Any] = ["id": "broken", "name": "Broken Sequence", "groups": [[
        ["action": ["kind": "typeText", "text": "Must be skipped"], "delayMilliseconds": 1],
        ["action": ["kind": "unknown"]],
    ]]]
    var bindings: [String: Any] = [
        "shuttle--1": ["kind": "system", "systemAction": "volumeDown"],
        "shuttle--2": ["kind": "typeText", "text": "A divergent assignment"],
        "button-1": ["kind": "switchProfile", "profileTarget": 5],
        "button-2": ["kind": "openApplication", "applicationPath": "/bin/sh"],
        "button-3": ["kind": "macro", "macroID": "broken"],
        "button-4": ["kind": "shortcut", "legacyRepeatCount": -1, "shortcut": ["keyCode": 44]],
        "button-99": ["kind": "typeText", "text": "No physical position"],
    ]
    for zone in 1...7 { bindings["shuttle-\(zone)"] = smooth }
    let mixed = ShuttleSettingsImport(backup: try artificialBackup(bindings, macros: [invalidMacro]), model: .express,
                                      ringMapping: .pressAndTurn)
    try expect(mixed.mappings.action(for: .heldClockwise, profileID: "artificial") == .smoothScroll(.down, pixels: 48),
           "A uniform smooth ring bank maps to smooth scrolling in the same direction")
    try expect(mixed.mappings.action(for: .heldCounterclockwise, profileID: "artificial") == .none,
           "Conflicting detent assignments do not silently pick one behavior")
    try expect(mixed.mappings.action(for: .topMiddle, profileID: "artificial") == .none && mixed.mappings.macros == nil,
           "A macro with one unsupported step cannot partially run")
    try expect(mixed.mappings.action(for: .lowerLeft, profileID: "artificial") == .none &&
           mixed.mappings.action(for: .topLeft, profileID: "artificial") == .none, "Reject malformed profile references and executable paths")
    let issues = mixed.previews.first?.issues ?? []
    try expect(issues.contains { $0.kind == .adjusted && $0.source == "Shuttle Right 1" } &&
           Set(issues.filter { $0.kind == .skipped }.map(\.source)) == ["Button 1", "Button 2", "Button 3", "Button 99", "Shuttle Left 1", "Shuttle Left 2"],
           "Preview omissions and motion approximations")
}

func testUnavailableDependencies() throws {
    let unavailableProfiles: [[String: Any]] = [
        sourceProfile("Excluded", action: ["kind": "unsupported"]),
        sourceProfile("DirectSwitch", action: ["kind": "switchProfile", "profileTarget": "EXCLUDED"]),
        sourceProfile("MacroSwitch", action: ["kind": "macro", "macroID": "skip-all"]),
        sourceProfile("DeliberateEmpty", action: nil),
        sourceProfile("ValidSwitch", action: ["kind": "switchProfile", "profileTarget": "DELIBERATEEMPTY"]),
    ]
    let dependencies: [String: Any] = ["version": 1, "mappings": ["defaults": [:], "profiles": unavailableProfiles, "macros": [[
        "id": "skip-all", "name": "Unavailable switch", "groups": [[
            ["action": ["kind": "typeText", "text": "This step also must be skipped"]],
            ["action": ["kind": "switchProfile", "profileTarget": "DirectSwitch"]],
        ]],
    ]]]]
    let dependencyBackup = try ShuttleSettingsBackup.decode(JSONSerialization.data(withJSONObject: dependencies))
    let dependencyPlan = ShuttleSettingsImport(backup: dependencyBackup, model: .express, resolveApplication: { _ in nil })
    try expect(Set(dependencyPlan.mappings.profiles.map(\.id)) == ["DeliberateEmpty", "ValidSwitch"],
           "Do not create profiles with only skipped actions, but keep deliberate blank layouts")
    try expect(dependencyPlan.mappings.macros == nil, "Discard a whole macro with an unavailable profile switch")
    try expect(dependencyPlan.mappings.action(for: .topLeft, profileID: "ValidSwitch") == .switchProfile(.profile("DeliberateEmpty")),
           "Resolve mixed-case profile references to their canonical imported ID")
    try expect(dependencyPlan.previews.first { $0.id == "MacroSwitch" }?.issues.first?.kind == .skipped,
           "Show why a dependent action was removed")
}
