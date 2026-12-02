import Foundation

func testCombinationArchiveVersion() throws {
    let chord = ButtonCombination(buttons: [.topLeft, .lowerRight], dial: .clockwise)
    let profile = DialProfile(application: nil, name: "Editor", identifier: "editor", combinations: [chord: .text("Resize")])
    let source = DialMappings(profiles: [profile], fallbackCombinations: [chord: .media(.volumeDown)])
    let data = try DialSettingsArchive.allSettings(source).encode()
    let decoded = try DialSettingsArchive.decode(data)
    try expectEqual(decoded.version, 4, "A backup with combinations requires version four")
    try expectEqual(decoded.mappings, source, "Keep both the global default and per-profile override")

    var document = try unwrap(JSONSerialization.jsonObject(with: data) as? [String: Any], "Read the archive envelope")
    var settings = try unwrap(document["mappings"] as? [String: Any], "Read the archive mappings")
    let map = try unwrap(settings["fallbackCombinations"] as? [String: Any], "Use keyed storage for stable combination ordering")
    let action = try unwrap(map["1+8:10"], "Encode held buttons in canonical control order")
    for invalid in ["8+1:10", "1+1:10", "1+7:10", "1+8:4", "1:99"] {
        settings["fallbackCombinations"] = [invalid: action]
        document["mappings"] = settings
        do {
            _ = try DialSettingsArchive.decode(JSONSerialization.data(withJSONObject: document))
            try fail("Reject an invalid or noncanonical combination key: \(invalid)")
        } catch DialSettingsArchiveError.invalidFormat {}
    }
    settings["fallbackCombinations"] = map
    document["mappings"] = settings
    document["version"] = 3
    do {
        _ = try DialSettingsArchive.decode(JSONSerialization.data(withJSONObject: document))
        try fail("A version-three backup cannot contain combinations")
    } catch DialSettingsArchiveError.invalidFormat {}

    let invalid = DialMappings(fallbackCombinations: [ButtonCombination(buttons: [.topLeft]): .media(.mute)])
    do {
        _ = try DialSettingsArchive.allSettings(invalid).encode()
        try fail("Reject combinations that could not be decoded again")
    } catch DialSettingsArchiveError.invalidFormat {}
}

func testCombinationArchiveProfileSnapshot() throws {
    let chord = ButtonCombination(buttons: [.topMiddle, .lowerRight])
    let masked = ButtonCombination(buttons: [.topLeft], dial: .dialPress)
    let local = ButtonCombination(buttons: [.lowerLeft], dial: .counterclockwise)
    let target = DialProfile(application: nil, name: "Target", identifier: "target")
    let macro = DialMacro(id: "switch", name: "Switch", groups: [[MacroStep(action: .switchProfile(.profile(target.id)))]])
    let profile = DialProfile(application: nil, name: "Editor", identifier: "editor", combinations: [masked: .none])
    let source = DialMappings(profiles: [profile, target], macros: [macro],
                              fallbackCombinations: [chord: .macro(macro.id), masked: .text("Global")])
    let archive = try DialSettingsArchive.decode(DialSettingsArchive.currentProfile(profile.id, in: source).encode())
    try expectEqual(archive.mappings.profiles.map(\.id), [profile.id, target.id], "Follow inherited chord targets through macros")
    try expectEqual(archive.mappings.macros?.map(\.id), [macro.id], "Include referenced macros in a profile export")
    try expect(archive.mappings.fallbackCombinations == nil, "Export a profile without global defaults")

    let current = DialMappings(profiles: [target], macros: [macro], fallbackCombinations: [local: .text("Local")])
    let plan = archive.merge(into: current, includeFallback: false)
    let actions = plan.mappings.effectiveCombinations(profileID: profile.id)
    let copied = try unwrap(plan.mappings.macros?.last, "Import the referenced macro")
    let copiedTarget = try unwrap(plan.mappings.profiles.last, "Import the referenced target")
    try expect(copied.id != macro.id && copiedTarget.id != target.id, "Copy colliding references")
    try expectEqual(actions, [chord: .macro(copied.id)], "An independent snapshot does not need an unassigned mask")
    try expectEqual(copied.groups.first?.first?.action, .switchProfile(.profile(copiedTarget.id)), "Remap transitive references")
    try expectEqual(plan.mappings.fallbackCombinations, current.fallbackCombinations, "A profile merge preserves the global mappings")
}

func testCombinationArchiveGlobalMerge() throws {
    let chord = ButtonCombination(buttons: [.upperLeft, .topLeft])
    let dial = ButtonCombination(buttons: [.lowerRight], dial: .heldCounterclockwise)
    let target = DialProfile(application: nil, name: "Target", identifier: "target")
    let current = DialMappings(profiles: [target], fallbackCombinations: [chord: .text("Keep")])
    let old = DialSettingsArchive.allSettings(DialMappings(virtualShuttle: .init(trigger: .upperRight)))
    try expectEqual(old.version, 3, "The previous format still represents virtual shuttle settings")
    try expectEqual(old.merge(into: current, includeFallback: true).mappings.fallbackCombinations,
                    current.fallbackCombinations, "Merging older defaults preserves combinations")

    let source = DialMappings(profiles: [target], fallbackCombinations: [
        chord: .switchProfile(.profile(target.id)), dial: .macro("missing"),
    ])
    let scoped = try DialSettingsArchive.currentProfile(nil, in: source)
    let result = scoped.merge(into: current, includeFallback: true, selecting: [])
    let targetCopy = try unwrap(result.mappings.profiles.last, "Include a target only reachable from a global combination")
    try expect(targetCopy.id != target.id, "Do not replace an existing profile")
    try expectEqual(result.mappings.fallbackCombinations, [chord: .switchProfile(.profile(targetCopy.id))],
                    "Rewrite valid references and omit dangling global combinations")
    try expect(targetCopy.combinations?[dial] == nil, "Also omit the dangling combination in the independent snapshot")
    try expectEqual(result.clearedReferences, 2, "Count the unavailable global and copied actions separately")
}

func testImportRetainsOnlyNecessaryCombinationMasks() throws {
    let inherited = ButtonCombination(buttons: [.upperLeft], dial: .clockwise)
    let unused = ButtonCombination(buttons: [.lowerLeft], dial: .counterclockwise)
    let profile = DialProfile(name: "Imported", identifier: "imported", combinations: [
        inherited: .none, unused: .none,
    ])
    let source = DialMappings(profiles: [profile], fallbackCombinations: [
        inherited: .text("Default"), unused: .shortcutDraft(.command),
    ])
    let local = DialMappings(fallbackCombinations: [inherited: .text("Local")])
    let archive = try DialSettingsArchive.decode(DialSettingsArchive.allSettings(source).encode())

    for plan in [archive.replacement(), archive.merge(into: local, includeFallback: false),
                 archive.merge(into: local, includeFallback: true)] {
        let mappings = try unwrap(plan?.mappings, "Load a replacement or merged archive")
        let imported = try unwrap(mappings.profile(withID: profile.id), "Keep the imported profile")
        try expect(mappings.fallbackCombinations?[unused] == nil, "No record for an unassigned global combination")
        try expectEqual(imported.combinations, [inherited: .none], "Retain only the mask for an assigned inherited action")
    }
}
