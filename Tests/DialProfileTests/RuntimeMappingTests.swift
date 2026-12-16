import Foundation

func testRuntimeMappingSharing() throws {
    let zone = VirtualShuttleControl.zone(2)
    let chord = ButtonCombination(buttons: [.topLeft, .topRight])
    let profile = DialProfile(application: nil, name: "Edit", overrides: [.topMiddle: .none], identifier: "a",
                              gestures: [.topLeft: [.clockwise: .none, .longPress: .media(.mute)]],
                              virtualShuttle: VirtualShuttleProfile(bindings: [
                                zone: VirtualShuttleBinding(action: .text("Frame"), repeats: true, note: "Forward")
                              ]), combinations: [chord: .none])
    var copy = profile
    copy.identifier = "b"
    var different = profile
    different.identifier = "c"
    different.virtualShuttle?.bindings[zone]?.note = "Next frame"
    different.gestures?[.topLeft]?[.clockwise] = nil
    let original = DialMappings(profiles: [profile, copy, different])
    let data = try JSONEncoder().encode(original)
    struct LegacyMappings: Codable {
        var fallback: [D100HControl: DialAction]
        var profiles: [DialProfile]
    }
    let legacy = try JSONDecoder().decode(LegacyMappings.self, from: data)
    try expectEqual(legacy.profiles, original.profiles, "Older readers still receive an ordinary array of profiles")
    let legacyData = try JSONEncoder().encode(legacy)
    try expectEqual(try JSONDecoder().decode(DialMappings.self, from: legacyData), original, "Accept existing settings")
    let update = try JSONEncoder().encode(DriverCommand.updateMappings(original))
    guard case .updateMappings(let received) = try JSONDecoder().decode(DriverCommand.self, from: update) else {
        try fail("The driver should receive the complete mappings update")
    }
    try expectEqual(received, original, "IPC updates retain all profile details")
    let runtime = RuntimeMappings(try JSONDecoder().decode(DialMappings.self, from: data))
    try expectEqual(runtime.settings, original, "Sharing preserves explicit masks, absent actions and individual notes")

    var edited = runtime.settings
    edited.profiles[0].gestures?[.topLeft]?[.longPress] = .media(.playPause)
    edited.profiles[0].virtualShuttle?.bindings[zone]?.repeats = false
    edited.profiles[0].combinations?[chord] = .text("Edited")
    edited.profiles[0].overrides[.topMiddle] = .text("Edited")
    try expectEqual(edited.profiles[1], copy, "Editing one shared profile leaves its copy alone")
    try expectEqual(runtime.settings, original, "Editing a copy leaves the driver's settings snapshot intact")
}

func testRuntimeMappingUnicodePreservation() throws {
    let chord = ButtonCombination(buttons: [.topLeft, .topRight])
    // These pairs compare equal in Swift but must keep their individual byte sequences.
    for values in [["\u{00E9}", "e\u{0301}"], ["K", "\u{212A}"]] {
        let profiles = values.enumerated().map { index, text in
            DialProfile(application: nil, name: "Profile", overrides: [.topLeft: .text(text)], identifier: String(index),
                        gestures: [.upperRight: [.longPress: .text(text)]],
                        virtualShuttle: VirtualShuttleProfile(bindings: [.zone(1): VirtualShuttleBinding(note: text)]),
                        combinations: [chord: .text(text)])
        }
        let data = try JSONEncoder().encode(DialMappings(profiles: profiles))
        let decoded = try JSONDecoder().decode(DialMappings.self, from: data)
        for (index, text) in values.enumerated() {
            let profile = decoded.profiles[index]
            for action in [profile.overrides[.topLeft], profile.gestures?[.upperRight]?[.longPress], profile.combinations?[chord]] {
                guard case .text(let value)? = action else { try fail("Expected a text mapping") }
                try expect(value.utf8.elementsEqual(text.utf8), "Keep the original text bytes for each trigger")
            }
            let note = try unwrap(profile.virtualShuttle?.bindings[.zone(1)]?.note, "Expected a zone note")
            try expect(note.utf8.elementsEqual(text.utf8), "Keep the original zone note bytes")
        }
    }
}

func testRuntimeProfileResolution() throws {
    let turn = ButtonCombination(buttons: [.lowerRight], dial: .clockwise)
    let chord = ButtonCombination(buttons: [.topLeft, .topRight])
    let profile = DialProfile(application: nil, name: "Edit", overrides: [.topMiddle: .none], identifier: "edit",
                              gestures: [.topLeft: [.clockwise: .none, .longPress: .switchProfile(.profile("other"))],
                                         .lowerRight: [.counterclockwise: .macro("missing")]],
                              virtualShuttle: VirtualShuttleProfile(trigger: .lowerRight), combinations: [chord: .none])
    let other = DialProfile(application: nil, name: "Other", identifier: "other", inheritsCombinations: false,
                            inheritsGestures: false)
    let mappings = DialMappings(fallback: [.topMiddle: .shortcut(.defaultShortcut)], profiles: [profile, other],
                               fallbackOptions: [.topMiddle: MappingOptions(repeatMode: .hold)],
                               fallbackGestures: [.topLeft: [.clockwise: .text("Increase")]],
                               fallbackCombinations: [turn: .text("Scroll"), chord: .text("Save")])
    var runtime = RuntimeMappings(mappings)
    try expectEqual(runtime.active.combinationTriggers, [turn, chord], "Resolve All Applications at startup")
    try expectEqual(runtime.active.legacyTurnButtons[.clockwise], [.topLeft], "Cache inherited turn gestures")
    try expectEqual(runtime.active.repeatModes[.topMiddle], .hold, "Cache the default hold mode")

    runtime.activate(profile.id)
    try expectEqual(runtime.active.actions[.topMiddle], DialAction.none, "Explicitly unassigned controls block fallback")
    try expectEqual(runtime.active.repeatModes[.topMiddle], .once, "Overriding a control resets its inherited repeat")
    try expect(runtime.active.combinations.isEmpty, "Exclude masked chords and the Virtual Shuttle trigger")
    try expectEqual(runtime.active.enabledGestures, [.topLeft: [.longPress]], "Validate references across profiles")
    try expect(runtime.active.legacyTurnButtons.isEmpty, "Exclude masked turns and broken macros")
    runtime.activate(other.id)
    try expect(runtime.active.enabledGestures.isEmpty && runtime.active.combinationTriggers.isEmpty,
               "A standalone profile opts out of inheritance")
    runtime.activate(nil)
    try expectEqual(runtime.active.combinations, mappings.fallbackCombinations, "Restore fallback on automatic selection")
}

func testRuntimePreviewInvalidation() throws {
    let profile = DialProfile(application: nil, name: "Edit", identifier: "edit",
                              virtualShuttle: VirtualShuttleProfile(trigger: .upperLeft))
    let preview = VirtualShuttlePreviewTarget(ownerPID: 42, profileID: profile.id)
    var settings = DialMappings(profiles: [profile], virtualShuttle: VirtualShuttleSettings(trigger: .dialToggle))
    var runtime = RuntimeMappings(settings, preview: preview)
    try expectEqual(runtime.previewShuttle?.trigger, .upperLeft, "An independent preview uses the selected profile")
    try expectEqual(runtime.active.shuttle.trigger, .dialToggle, "Preview leaves output bindings untouched")
    runtime.activate(profile.id)
    runtime.setPreview(VirtualShuttlePreviewTarget(ownerPID: 42, profileID: nil))
    try expectEqual(runtime.previewShuttle?.trigger, .dialToggle, "All Applications is a valid preview target")
    settings.virtualShuttle?.trigger = .lowerRight
    settings.profiles[0].virtualShuttle?.trigger = .upperRight
    runtime = RuntimeMappings(settings, activeID: profile.id, preview: runtime.requestedPreview)
    try expectEqual(runtime.previewShuttle?.trigger, .lowerRight, "Rebuild preview after changing defaults")
    try expectEqual(runtime.active.shuttle.trigger, .upperRight, "Rebuild unchanged active ID after editing mappings")
    settings.profiles.removeAll()
    runtime = RuntimeMappings(settings, preview: preview)
    try expect(runtime.previewShuttle == nil, "A deleted profile cannot silently preview All Applications")
    runtime.setPreview(nil)
    try expect(runtime.requestedPreview == nil && runtime.previewShuttle == nil, "Closing preview clears its cache")
}
