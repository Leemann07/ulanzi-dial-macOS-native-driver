func testDiagramPreviewModeMigration() throws {
    try expectEqual(DialMappingViewMode(savedValue: nil, legacyList: false), .diagram, "Use Diagram for new installations")
    try expectEqual(DialMappingViewMode(savedValue: nil, legacyList: true), .list, "Keep the selected List view after upgrading")
    try expectEqual(DialMappingViewMode(savedValue: "preview", legacyList: true), .preview, "Prefer the current view preference")
}

func testDiagramPreviewUsesEffectiveMappings() throws {
    let profile = DialProfile(application: nil, name: "Editor", identifier: "editor", gestures: [
        .topLeft: [.doublePress: DialAction.none, .longPress: .text("Rename")],
        .topMiddle: [.longPress: .macro(nil)],
        .lowerLeft: [.counterclockwise: DialAction.none, .clockwise: .text("Reserved")],
    ])
    let chord = ButtonCombination(buttons: [.lowerLeft], dial: .clockwise)
    let disabled = ButtonCombination(buttons: [.topLeft, .topRight])
    var mappings = DialMappings(profiles: [profile], fallbackGestures: [
        .topLeft: [.doublePress: .text("Masked")],
        .topRight: [.longPress: .text("Inherited")],
    ])
    mappings.setAction(.text("Marker"), for: .topLeft, profileID: nil)
    mappings.setOptions(MappingOptions(note: "  Add marker  "), for: .topLeft, profileID: nil)
    mappings.setCombinationAction(.text("Zoom"), for: chord, profileID: nil)
    mappings.setCombinationAction(.text("Close"), for: disabled, profileID: nil)
    mappings.setCombinationAction(DialAction.none, for: disabled, profileID: profile.id)
    mappings.virtualShuttle = VirtualShuttleSettings(trigger: .lowerLeft, bindings: [
        .transition(from: 1, to: 3): VirtualShuttleBinding(action: .text("Advance")),
        .transition(from: 3, to: 5): VirtualShuttleBinding(),
    ])

    let preview = DiagramPreview(mappings: mappings, profileID: profile.id)
    try expectEqual(preview.buttons.count, 8, "Show all buttons and the dial click")
    try expectEqual(preview.buttons.first(where: { $0.id == .physical(.topLeft) })?.caption, "Add marker", "Prefer the inherited description")
    try expectEqual(preview.wheel.count, 20, "Show four rotations, fifteen positions and only the configured transition")
    let reservedGesture = DiagramPreview.Entry.ID.gesture(.lowerLeft, .clockwise)
    try expectEqual(preview.gestures.map(\.id), [.gesture(.topLeft, .longPress), .gesture(.topRight, .longPress), reservedGesture],
                    "Include assigned extra triggers and omit stored blanks, masked actions, and incomplete actions")
    let reservedEntry = preview.gestures.first(where: { $0.id == reservedGesture })
    try expectEqual(reservedEntry?.assignment,
                    "Reserved by Virtual Shuttle", "Explain when an assigned extra trigger is unavailable")
    try expectEqual(reservedEntry?.isAssigned, false, "Do not mark the reserved extra trigger as available")
    try expectEqual(preview.combinations.first(where: { $0.id == .combination(chord) })?.assignment,
                    "Reserved by Virtual Shuttle", "Explain unavailable combinations")
    try expectEqual(preview.combinations.first(where: { $0.id == .combination(disabled) })?.assignment,
                    "Disabled", "Show a profile’s explicit override")

    mappings.virtualShuttle?.trigger = .off
    let disabledPreview = DiagramPreview(mappings: mappings, profileID: profile.id)
    try expectEqual(disabledPreview.wheel.count, 4, "Hide saved shuttle mappings when the feature is off")
    try expectEqual(disabledPreview.gestures.first(where: { $0.id == reservedGesture })?.isAssigned, true,
                    "Make the assigned extra trigger available when the shuttle is off")
    try expectEqual(disabledPreview.combinations.first(where: { $0.id == .combination(chord) })?.assignment, "Zoom",
                    "When the shuttle is off, keep the side button available for its combination")
}

func testDiagramPreviewFollowsLiveMovement() throws {
    let chord = ButtonCombination(buttons: [.topLeft], dial: .clockwise)
    let sweep = VirtualShuttleControl.transition(from: 0, to: 3)
    let crossing = VirtualShuttleControl.transition(from: 1, to: 2)
    var mappings = DialMappings()
    mappings.setCombinationAction(.text("Zoom"), for: chord, profileID: nil)
    mappings.virtualShuttle = VirtualShuttleSettings(trigger: .dialToggle, bindings: [
        sweep: VirtualShuttleBinding(action: .text("Sweep")),
        crossing: VirtualShuttleBinding(action: .text("Step")),
    ])
    let preview = DiagramPreview(mappings: mappings, profileID: nil)
    let activation = DiagramPreview.Activity(physical: [.dialPress], lastInput: .dialPress, shuttlePosition: 0)
    try expectEqual(preview.liveRows(activation), [.shuttle(.zone(0)), .physical(.dialPress)],
                    "Highlight Center as soon as the activation is pressed")
    let buttons = DiagramPreview.Activity(physical: [.topLeft, .clockwise], lastInput: .clockwise, combination: chord)
    try expectEqual(preview.liveRows(buttons), [.combination(chord), .physical(.topLeft)],
                    "Highlight the captured combination rather than the standalone turn")
    let shuttle = DiagramPreview.Activity(physical: [.clockwise], lastInput: .clockwise, shuttlePosition: 3,
                                          shuttleMovement: sweep, shuttleTransitions: [crossing, sweep])
    try expectEqual(preview.liveRows(shuttle), [.shuttle(sweep), .shuttle(.zone(3)), .shuttle(crossing)],
                    "Lead with the current transition, then show its destination and earlier crossings")
}
