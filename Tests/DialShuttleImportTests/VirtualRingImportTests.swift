import Foundation

func testDefaultRingImportUsesDialToggle() throws {
    let backup = try readShuttleFixture()
    let plan = ShuttleSettingsImport(backup: backup, model: .express, defaultShuttleTrigger: .upperLeft)
    let profile = try unwrap(plan.mappings.profile(withID: "fixture-manual"), "Import the Xpress profile")
    let virtual = try unwrap(profile.virtualShuttle, "By default, the ring becomes a Virtual Shuttle")
    try expectEqual(virtual.trigger, .dialToggle, "The default import picks click-to-toggle independently of driver defaults")
    try expectEqual(virtual.bindings[.transition(from: 0, to: 1)]?.action, .macro("fixture-macro"),
                    "An imported ring transition retains its original mapping")
    try expectEqual(plan.mappings.action(for: .counterclockwise, profileID: profile.id), .scroll(.up, lines: 1),
                    "The jog stays mapped to ordinary dial turns")
    try expectEqual(profile.overrides[.dialPress], DialAction.none, "No Xpress button requires Dial Click")
}

func testDefaultRingImportMapsProTopCorners() throws {
    let left = ["kind": "system", "systemAction": "mute"]
    let right = ["kind": "system", "systemAction": "playPause"]
    let formerCorners = ["kind": "typeText", "text": "Skip this"]
    let ring = ["kind": "system", "systemAction": "volumeUp"]
    let actions = [
        "assigned": ["button-1": formerCorners, "button-4": formerCorners, "button-6": left, "button-8": right, "shuttle-1": ring],
        "unassigned": ["button-6": ["kind": "none"], "button-8": ["kind": "none"], "shuttle-1": ring],
    ]
    for model: ShuttleSettingsBackup.Model in [.proV1, .proV2] {
        let profiles = actions.map { id, bindings -> [String: Any] in
            ["id": id, "name": id, "targetBundleID": "", "devices": [model.rawValue: ["actions": bindings]]]
        }
        let envelope: [String: Any] = ["version": 1, "mappings": ["defaults": [:], "profiles": profiles]]
        let backup = try ShuttleSettingsBackup.decode(JSONSerialization.data(withJSONObject: envelope))
        let plan = ShuttleSettingsImport(backup: backup, model: model)
        let assigned = try unwrap(plan.mappings.profile(withID: "assigned"), "Import the profile with all candidate buttons assigned")
        let unassigned = try unwrap(plan.mappings.profile(withID: "unassigned"), "Import the profile with the top buttons clear")
        for profile in [assigned, unassigned] {
            try expectEqual(profile.virtualShuttle?.trigger, .dialToggle, "Use the dial toggle for both profiles")
            try expectEqual(profile.overrides[.dialPress], DialAction.none, "Only the shuttle reserves Dial Click")
            try expectEqual(profile.virtualShuttle?.bindings[.zone(1)]?.action, .media(.volumeUp),
                            "Both profiles retain the virtual ring assignment")
        }
        try expectEqual(assigned.overrides[.topLeft], .media(.mute), "Map Button 6 to Top Left")
        try expectEqual(assigned.overrides[.topRight], .media(.playPause), "Map Button 8 to Top Right")
        let preview = try unwrap(plan.previews.first { $0.id == "assigned" }, "Review the assigned controls")
        try expectEqual(preview.rows.first { $0.destination == .topLeft }?.sourceControl, .button(6),
                        "Select Button 6 on the source diagram")
        try expectEqual(preview.rows.first { $0.destination == .topRight }?.sourceControl, .button(8),
                        "Select Button 8 on the source diagram")
        try expectEqual(Set(preview.issues.filter { $0.kind == .skipped }.map(\.source)), ["Button 1", "Button 4"],
                        "Review both assignments that lost their destinations")
        let clear = try unwrap(plan.previews.first { $0.id == "unassigned" }, "Review the profile with clear top buttons")
        try expect(clear.issues.isEmpty, "Unassigned buttons do not produce a skipped row")
    }
}

func testDefaultRingImportRequiresRingActions() throws {
    let backup = try artificialBackup(["button-5": ["kind": "system", "systemAction": "mute"]], model: .proV2)
    let plain = ShuttleSettingsImport(backup: backup, model: .proV2)
    let buttonOnly = try unwrap(plain.mappings.profiles.first, "Import the physical button")
    try expectEqual(buttonOnly.virtualShuttle, .init(trigger: .off, inheritsBindings: false),
                    "A button-only import keeps the Virtual Shuttle disabled and stores no detent records")

    let local = DialMappings(virtualShuttle: .init(trigger: .dialToggle, bindings: [.zone(1): .init(action: .media(.mute))]))
    let merged = ShuttleSettingsImport.merge(plain.mappings, into: local, includeFallback: false)
    let effective = merged.mappings.effectiveVirtualShuttle(profileID: buttonOnly.id)
    try expectEqual(effective.trigger, .off, "Keep a button-only layout independent of an unrelated dial toggle")
    try expect(effective.bindings.isEmpty, "Keep a button-only layout independent of unrelated detent mappings")

    let withSideTrigger = ShuttleSettingsImport(backup: backup, model: .proV2, defaultShuttleTrigger: .upperLeft)
    let profile = try unwrap(withSideTrigger.mappings.profiles.first, "Import a profile with no ring mappings")
    try expectEqual(profile.virtualShuttle?.trigger, .off, "Prevent the driver default from taking over the mapped button")
    try expectEqual(profile.overrides[.upperLeft], .media(.mute), "Keep the physical binding active")
}

func testVirtualRingImportsDistinctZonesAndTransitions() throws {
    let backup = try artificialBackup([
        "shuttle--3": ["kind": "scroll", "scrollDirection": "up", "smoothShuttleScroll": true],
        "shuttle-2": ["kind": "system", "systemAction": "volumeUp", "repeatsWhileHeld": true, "repeatIntervalMilliseconds": 100],
        "shuttle-3": ["kind": "modifier", "modifierFlags": KeyboardModifiers.shift.rawValue],
        "shuttle-transition:-3:0": ["kind": "typeText", "text": "Returned"],
        "shuttle-0": ["kind": "system", "systemAction": "mute"],
    ])
    let plan = ShuttleSettingsImport(backup: backup, model: .express, ringMapping: .virtualShuttle(.lowerRight))
    let profile = try unwrap(plan.mappings.profiles.first, "A ring-only source creates an importable profile")
    let virtual = try unwrap(profile.virtualShuttle, "Store the Virtual Shuttle mappings on the imported profile")
    try expectEqual(virtual.trigger, .lowerRight, "Keep the chosen thumb button override")
    try expectEqual(virtual.bindings[.zone(-3)], VirtualShuttleBinding(action: .smoothScroll(.up, pixels: 48), repeats: true),
                    "Keep the independent smooth left zone")
    try expectEqual(virtual.bindings[.zone(2)], VirtualShuttleBinding(action: .media(.volumeUp), repeats: true, repeatIntervalMilliseconds: 100),
                    "Keep the right zone and its repeat interval")
    try expectEqual(virtual.bindings[.transition(from: -3, to: 0)]?.action, .text("Returned"), "Keep a direct return-to-center transition")
    try expectEqual(virtual.bindings[.zone(0)]?.action, .media(.mute), "Preserve a center action")
    try expectEqual(virtual.bindings[.zone(3)]?.action, .modifierHold(.shift), "Hold modifiers until the zone ends")
    try expectEqual(plan.mappings.action(for: .heldClockwise, profileID: profile.id), .none, "Keep virtual actions separate from physical step mappings")
    try expectEqual(plan.previews.first?.virtualRows.count, 5, "Preview each virtual assignment")

    let preview = try unwrap(plan.previews.first, "The import has a diagram preview")
    let focus = ShuttleImportFocus(selecting: .virtual(.transition(from: -3, to: 0)), in: preview)
    let review = ShuttleImportFocus.review(focus, in: [preview])
    try expectEqual(review.shuttle, .ring(-1), "Highlight the original ring direction for a center-return transition")
    try expectEqual(review.virtualRow?.destination, .transition(from: -3, to: 0), "Focus the exact virtual mapping")
}

func testVirtualRingInheritsTriggerAndPreservesMacro() throws {
    let backup = try readShuttleFixture()
    let plan = ShuttleSettingsImport(backup: backup, model: .express, ringMapping: .virtualShuttle(nil))
    let settings = DialSettingsArchive.allSettings(plan.mappings).merge(into: DialMappings(
        virtualShuttle: VirtualShuttleSettings(trigger: .upperLeft, bindings: [.zone(6): .init(action: .text("Default"))])
    ), includeFallback: false).mappings
    let effective = settings.effectiveVirtualShuttle(profileID: "fixture-manual")
    try expectEqual(effective.trigger, .upperLeft, "Imported profile follows the driver's trigger")
    try expectEqual(effective.bindings[.transition(from: 0, to: 1)]?.action, .macro("fixture-macro"), "Preserve the ring's macro reference")
    try expectEqual(settings.macros?.map(\.id), ["fixture-macro"], "Import macros referenced by virtual transitions")
    try expectEqual(effective.bindings[.zone(6)], nil, "Unused imported zones do not inherit unrelated actions")
    try expectEqual(settings.profile(withID: "fixture-manual")?.virtualShuttle?.bindings.count,
                    plan.previews.first { $0.id == "fixture-manual" }?.virtualRows.count,
                    "Store only translated Virtual Shuttle positions and transitions")
}

func testVirtualShuttlePreservesPhysicalImportChoices() throws {
    let backup = try artificialBackup([
        "button-1": ["kind": "system", "systemAction": "mute"],
        "shuttle-1": ["kind": "system", "systemAction": "volumeUp"],
    ])
    let physicalPlan = ShuttleSettingsImport(backup: backup, model: .express, ringMapping: .pressAndTurn,
                                             defaultShuttleTrigger: .dial)
    let physical = try unwrap(physicalPlan.mappings.profiles.first, "Import the physical mappings")
    try expectEqual(physical.virtualShuttle?.trigger, .off, "The driver default must not consume a mapped press-and-turn step")
    try expectEqual(physical.overrides[.heldClockwise], .media(.volumeUp), "Keep the press-and-turn mapping")

    let virtualPlan = ShuttleSettingsImport(backup: backup, model: .express, ringMapping: .virtualShuttle(.lowerLeft))
    let virtual = try unwrap(virtualPlan.mappings.profiles.first, "Import the virtual layout")
    try expectEqual(virtual.overrides[.lowerLeft], .media(.mute), "Keep the button action for use with another trigger")
    try expect(virtualPlan.previews.first?.issues.contains { $0.source == "Button 1" && $0.message.contains("activates Virtual Shuttle") } == true,
               "Report that the trigger button's action is reserved")
}

func testProButtonFourOnlyImport() throws {
    let backup = try artificialBackup(["button-4": ["kind": "system", "systemAction": "mute"]], model: .proV2)
    let plan = ShuttleSettingsImport(backup: backup, model: .proV2, ringMapping: .pressAndTurn)
    try expect(!plan.hasImportableSettings, "A profile with only a skipped Button 4 action has nothing to import")
    let preview = try unwrap(plan.previews.first, "Review the skipped Button 4 action")
    try expect(preview.rows.isEmpty && preview.issues.contains { $0.source == "Button 4" && $0.kind == .skipped },
               "Button 4 stays unmapped when choosing legacy Press and Turn Actions")
}
