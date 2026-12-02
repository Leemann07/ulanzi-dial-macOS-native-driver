func testVirtualShuttleInheritance() throws {
    var mappings = DialMappings(profiles: [
        DialProfile(application: nil, name: "Editing", identifier: "editing"),
        DialProfile(application: nil, name: "Review", identifier: "review",
                    virtualShuttle: VirtualShuttleProfile(trigger: .off, bindings: [.zone(2): .init()])),
        DialProfile(application: nil, name: "Export", identifier: "export",
                    virtualShuttle: VirtualShuttleProfile(trigger: .upperRight, bindings: [
                        .transition(from: 2, to: 0): .init(action: .text("Export center")),
                    ])),
    ])
    try expectEqual(mappings.effectiveVirtualShuttle(profileID: "editing").trigger, .off,
                    "Existing profiles default to off")
    mappings.virtualShuttle = VirtualShuttleSettings(trigger: .lowerLeft, idleMilliseconds: 40,
                                                    showsOverlay: false, bindings: [
        .zone(2): .init(action: .scroll(.up, lines: 1), repeats: true),
        .transition(from: 2, to: 0): .init(action: .text("Global center")),
    ])

    let editing = mappings.effectiveVirtualShuttle(profileID: "editing")
    try expectEqual(editing.trigger.button, D100HControl.lowerLeft, "An inherited trigger uses the chosen physical side button")
    try expectEqual(editing.idleMilliseconds, VirtualShuttleSettings.idleRange.lowerBound, "Bounds saved idle times")
    try expect(!editing.showsOverlay, "The overlay preference is global")
    try expectEqual(editing.bindings[.zone(2)]?.action, .scroll(.up, lines: 1), "Inherits global zone actions")

    let review = mappings.effectiveVirtualShuttle(profileID: "review")
    try expectEqual(review.trigger, .off, "A profile can switch off an enabled global trigger")
    try expectEqual(review.bindings[.zone(2)]?.action, DialAction.none, "An unassigned override masks a global binding")

    let export = mappings.effectiveVirtualShuttle(profileID: "export")
    try expectEqual(export.trigger.button, .upperRight, "A profile can choose a different side button")
    try expectEqual(export.bindings[.zone(2)]?.action, editing.bindings[.zone(2)]?.action, "Untouched bindings still inherit")
    try expectEqual(export.bindings[.transition(from: 2, to: 0)]?.action, .text("Export center"),
                    "A transition can be set independently in one profile")
    try expect(VirtualShuttleTrigger.dial.button == nil, "Knob activation uses pressed rotation, not a physical side button")
}

func testVirtualShuttleRepeatOptions() throws {
    let scroll = VirtualShuttleBinding(action: .scroll(.down, lines: 1), repeats: true)
    try expectEqual(scroll.repeatInterval(for: .zone(-1)), 550, "The first zone uses Shuttle timing")
    try expectEqual(scroll.repeatInterval(for: .zone(7)), 45, "The outer zone repeats faster")
    try expect(scroll.repeatInterval(for: .zone(0)) == nil, "Center fires once")
    try expect(scroll.repeatInterval(for: .zone(Int.min)) == nil, "Malformed positions cannot start repeat timers")
    try expect(scroll.repeatInterval(for: .transition(from: 3, to: 0)) == nil, "Transitions fire once")

    let open = VirtualShuttleBinding(action: .openWebsite("https://example.com"), repeats: true)
    try expect(open.repeatInterval(for: .zone(2)) == nil, "One-shot actions cannot enable repetition")
    let custom = VirtualShuttleBinding(action: .smoothScroll(.left, pixels: 56), repeats: true, repeatIntervalMilliseconds: 1)
    try expectEqual(custom.repeatInterval(for: .zone(2)), ButtonRepeatMode.intervalRange.lowerBound,
                    "Bounds custom intervals while supporting smooth scrolling")
}

func testVirtualShuttleDialToggleReservations() throws {
    let trigger = VirtualShuttleTrigger.dialToggle
    let buttons: Set<D100HControl> = [.topLeft, .topMiddle]
    let controls = D100HControl.allCases
    try expectEqual(controls.filter { trigger.reserves($0) }, [.dialPress], "Reserve only the toggle input for the profile")
    try expect(trigger.reserves(ButtonCombination(buttons: buttons, dial: .dialPress)),
               "The dial click is reserved in combinations too")
    try expect(!trigger.reserves(ButtonCombination(buttons: buttons)), "Button combinations remain available")
    for turn in controls where turn.isRotation {
        try expect(!trigger.reserves(ButtonCombination(buttons: buttons, dial: turn)),
                   "Turn combinations stay available whenever the shuttle is inactive")
    }
}

func testVirtualShuttleOverlayAppearanceFallback() throws {
    try expectEqual(VirtualShuttleOverlayAppearance(storedValue: nil, supportsLiquidGlass: true), .clear,
                    "Use Clear Glass by default when supported")
    try expectEqual(VirtualShuttleOverlayAppearance(storedValue: "unknown", supportsLiquidGlass: true), .clear,
                    "Recover from an unrecognised preference")
    for appearance in VirtualShuttleOverlayAppearance.allCases {
        try expectEqual(VirtualShuttleOverlayAppearance(storedValue: appearance.rawValue, supportsLiquidGlass: true),
                        appearance, "Restore the selected appearance when supported")
        try expectEqual(VirtualShuttleOverlayAppearance(storedValue: appearance.rawValue, supportsLiquidGlass: false), .classic,
                        "Render Classic when Liquid Glass is unavailable")
    }
}
