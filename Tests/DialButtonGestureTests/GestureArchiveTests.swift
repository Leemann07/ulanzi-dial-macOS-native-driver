import Foundation

func testLegacyGestureArchive() throws {
    let source = DialProfile(application: nil, name: "Editing", identifier: "editing")
    let dependency = DialProfile(application: nil, name: "Review", identifier: "review")
    let macro = DialMacro(id: "stamp", name: "Stamp", groups: [[MacroStep(action: .text("Stamp"))]])
    let mappings = DialMappings(profiles: [source, dependency], macros: [macro])
    let legacy = try DialSettingsArchive.allSettings(mappings).encode()
    try expectEqual(try DialSettingsArchive.decode(legacy).version, 1, "Settings without new features stay on version 1")
    try expect(!String(decoding: legacy, as: UTF8.self).contains("fallbackGestures"))
}

func testGestureInheritance() throws {
    let source = DialProfile(application: nil, name: "Editing", identifier: "editing")
    let dependency = DialProfile(application: nil, name: "Review", identifier: "review")
    let macro = DialMacro(id: "stamp", name: "Stamp", groups: [[MacroStep(action: .text("Stamp"))]])
    var mappings = DialMappings(profiles: [source, dependency], macros: [macro])
    mappings.setGestureAction(.macro(macro.id), for: .doublePress, control: .topLeft, profileID: nil)
    mappings.setGestureAction(.switchProfile(.profile(dependency.id)), for: .clockwise, control: .topLeft, profileID: source.id)
    mappings.setGestureAction(.shortcutDraft([]), for: .counterclockwise, control: .topLeft, profileID: source.id)
    try expectEqual(mappings.enabledGestures(for: .topLeft, profileID: source.id), [.doublePress, .clockwise], "Inherit active gestures and ignore action drafts")
    mappings.setGestureAction(DialAction.none, for: .doublePress, control: .topLeft, profileID: source.id)
    try expectEqual(mappings.enabledGestures(for: .topLeft, profileID: source.id), [.clockwise], "An explicit Do Nothing disables inheritance")
    mappings.setGestureAction(nil, for: .doublePress, control: .topLeft, profileID: source.id)
    try expectEqual(mappings.enabledGestures(for: .topLeft, profileID: source.id), [.doublePress, .clockwise], "Reset re-enables inheritance")
}

func testGestureArchiveMerge() throws {
    let source = DialProfile(application: nil, name: "Editing", identifier: "editing")
    let dependency = DialProfile(application: nil, name: "Review", identifier: "review")
    let macro = DialMacro(id: "stamp", name: "Stamp", groups: [[MacroStep(action: .text("Stamp"))]])
    var mappings = DialMappings(profiles: [source, dependency], macros: [macro])
    mappings.setGestureAction(.macro(macro.id), for: .doublePress, control: .topLeft, profileID: nil)
    mappings.setGestureAction(.switchProfile(.profile(dependency.id)), for: .clockwise, control: .topLeft, profileID: source.id)
    mappings.setGestureAction(.shortcutDraft([]), for: .counterclockwise, control: .topLeft, profileID: source.id)
    let archive = try DialSettingsArchive.currentProfile(source.id, in: mappings)
    let decoded = try DialSettingsArchive.decode(archive.encode())
    try expectEqual(decoded.version, 2, "Gesture archives use version 2")
    try expectEqual(Set(decoded.mappings.profiles.map(\.id)), Set([source.id, dependency.id]), "Gesture-referenced profile is exported")
    try expectEqual(decoded.mappings.macros?.map(\.id), [macro.id], "Inherited gesture-referenced macro is exported")
    try expectEqual(decoded.mappings.profile(withID: source.id)?.gestures?[.topLeft]?[.doublePress], .macro(macro.id), "Profile export freezes inherited gestures")
    try expectEqual(decoded.mappings.fallbackGestures, nil, "Profile archive excludes All Applications gestures")

    var local = DialMappings(profiles: [dependency], macros: [macro])
    local.setGestureAction(.text("Local"), for: .longPress, control: .lowerRight, profileID: nil)
    let merged = decoded.merge(into: local, includeFallback: true, selecting: [source.id])
    let mergedGesture = merged.mappings.gestureAction(for: .doublePress, control: .topLeft, profileID: source.id)
    guard case .macro(let duplicateMacroID?) = mergedGesture, duplicateMacroID != macro.id else {
        try fail("Imported gesture must target its copied macro")
    }
    try expectEqual(merged.mappings.macros?.first(where: { $0.id == duplicateMacroID })?.name, "Stamp (Imported)", "Gesture macro reference remapped")
    let switched = merged.mappings.gestureAction(for: .clockwise, control: .topLeft, profileID: source.id)
    guard case .switchProfile(.profile(let duplicateProfileID)) = switched, duplicateProfileID != dependency.id else {
        try fail("Imported gesture must target its copied profile")
    }
    try expectEqual(merged.mappings.profile(withID: duplicateProfileID)?.name, "Review (Imported)", "Gesture profile reference remapped")
    try expectEqual(merged.mappings.gestureAction(for: .longPress, control: .lowerRight, profileID: source.id), .none, "Profile snapshot blocks unrelated local gestures")
    try expectEqual(merged.mappings.gestureAction(for: .longPress, control: .lowerRight, profileID: nil), .text("Local"), "Local All Applications gesture is preserved")
}

func testGestureArchiveValidation() throws {
    var invalidReference = DialMappings(fallbackGestures: [.topLeft: [.doublePress: .macro("missing"),
                                                                       .clockwise: .switchProfile(.profile("missing"))]])
    let repaired = DialSettingsArchive.allSettings(invalidReference).replacement()
    try expectEqual(repaired?.clearedReferences, 2, "Discard missing gesture references")
    try expectEqual(repaired?.mappings.enabledGestures(for: .topLeft, profileID: nil), [], "Repaired gestures do not intercept Press")
    invalidReference.fallbackGestures = [.dialPress: [.longPress: .text("unsupported")]]
    do {
        _ = try DialSettingsArchive.allSettings(invalidReference).encode()
        try fail("Dial click gestures should be rejected")
    } catch DialSettingsArchiveError.invalidFormat {}
}
