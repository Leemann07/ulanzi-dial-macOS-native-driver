import Foundation

func testFullArchive() throws {
    let full = try DialSettingsArchive.decode(DialSettingsArchive.allSettings(settings).encode())
    try expect(full.mappings == settings, "All settings, mapping notes, and macro groups survive the archive round trip")
    let restored = try unwrap(full.replacement(), "A full archive supports replacing settings")
    try expect(restored.clearedReferences == 3, "Replace reports and clears all dangling references")
    try expect(restored.mappings.profile(withID: source.id)?.overrides[.upperLeft] == DialAction.none,
            "An unavailable named profile is unassigned")
    try expect(restored.mappings.profile(withID: source.id)?.overrides[.lowerLeft] == DialAction.macro(nil),
            "An unavailable macro is cleared")
}

func testProfileArchive() throws {
    let selected = try DialSettingsArchive.decode(DialSettingsArchive.currentProfile(source.id, in: settings).encode())
    try expect(selected.title == source.name && !selected.includesFallback, "File keeps the selected profile scope")
    try expect(selected.mappings.profiles.map(\.id) == [source.id, dependency.id], "Includes transitive profiles in source order")
    try expect(selected.mappings.macros?.map(\.id) == [editingMacro.id, reviewMacro.id], "Includes dependencies but no unrelated macros")
    try expect(selected.mappings.profile(withID: source.id)?.overrides.count == D100HControl.allCases.count,
            "Scoped export captures all effective controls")
    try expect(selected.mappings.action(for: .clockwise, profileID: source.id) == .smoothScroll(.right, pixels: 40, modifiers: .control),
            "Scoped export preserves inherited smooth scrolling and its modifiers")
    try expect(selected.mappings.options(for: .clockwise, profileID: source.id).note == "Timeline scroll",
            "Scoped export preserves inherited mapping options")
    try expect(selected.replacement() == nil, "A named profile export cannot replace the settings library")
}

func testEmptyScopedTriggersDoNotInheritOnImport() throws {
    let profile = DialProfile(name: "Independent", identifier: "independent")
    let combination = ButtonCombination(buttons: [.topLeft], dial: .clockwise)
    let current = DialMappings(
        fallbackGestures: [.topLeft: [.doublePress: .media(.mute)]],
        virtualShuttle: .init(trigger: .dialToggle, bindings: [.zone(1): .init(action: .media(.mute))]),
        fallbackCombinations: [combination: .media(.mute)]
    )
    let data = try DialSettingsArchive.currentProfile(profile.id, in: DialMappings(profiles: [profile])).encode()
    let archive = try DialSettingsArchive.decode(data)
    let result = archive.merge(into: current, includeFallback: false).mappings

    try expectEqual(result.gestureAction(for: .doublePress, control: .topLeft, profileID: profile.id),
                    .none, "Preserve unassigned gestures in independently exported profiles")
    try expect(result.effectiveCombinations(profileID: profile.id).isEmpty,
               "An empty standalone profile does not acquire the receiver’s combinations")
    let shuttle = result.effectiveVirtualShuttle(profileID: profile.id)
    try expect(shuttle.trigger == .off && shuttle.bindings.isEmpty, "Keep unrelated Virtual Shuttle settings out of the profile")
}

func testLegacyArchive() throws {
    let initial = try DialSettingsArchive.decode(initialArchive)
    try expect(initial.mappings.profiles.first?.id == "com.apple.Safari" && initial.mappings.macros == nil,
            "Old profiles resolve IDs from the bundle identifier and optional collections decode")
}

func testLegacyActions() throws {
    let previousActions: [(String, DialAction)] = [
        (#"{"scroll":{"_0":"up","lines":2}}"#, .scroll(.up, lines: 2)),
        (#"{"smoothScroll":{"_0":"left","pixels":48}}"#, .smoothScroll(.left, pixels: 48)),
        (#"{"mouse":{"_0":"left"}}"#, .mouse(.left)),
        (#"{"media":{"_0":"volumeUp"}}"#, .media(.volumeUp)),
        (#"{"switchProfile":{"_0":{"next":{}}}}"#, .switchProfile(.next))
    ]
    for (payload, expected) in previousActions {
        let action = try JSONDecoder().decode(DialAction.self, from: Data(payload.utf8))
        try expect(action == expected, "New controls preserve previously saved actions")
    }
}

func testDuplicateProfiles() throws {
    do {
        let invalid = DialMappings(profiles: [source, source])
        _ = try DialSettingsArchive.allSettings(invalid).encode()
        try fail("Duplicate profiles should be rejected")
    } catch DialSettingsArchiveError.invalidProfiles {}
}

func testNestedMacroArchive() throws {
    do {
        let invalid = DialMappings(macros: [DialMacro(name: "Unsupported", groups: [[MacroStep(action: .macro("nested"))]])])
        _ = try DialSettingsArchive.allSettings(invalid).encode()
        try fail("Nested macros should be rejected")
    } catch DialSettingsArchiveError.invalidMacros {}
}

func testFutureVersionArchive() throws {
    do {
        let unsupported = String(decoding: initialArchive, as: UTF8.self).replacingOccurrences(of: "\"version\":1", with: "\"version\":5")
        _ = try DialSettingsArchive.decode(Data(unsupported.utf8))
        try fail("Newer format version should be rejected")
    } catch DialSettingsArchiveError.unsupportedVersion(5) {}
}

func testAllApplicationsArchive() throws {
    var fallbackMappings = settings
    fallbackMappings.fallback[.topLeft] = .macro(editingMacro.id)
    let archive = try DialSettingsArchive.currentProfile(nil, in: fallbackMappings)
    let decoded = try DialSettingsArchive.decode(archive.encode())
    try expectEqual(decoded.scope, .allApplications, "Export the fallback in its own archive scope")
    try expectEqual(decoded.mappings.fallback, fallbackMappings.fallback, "Keep fallback actions")
    try expectEqual(decoded.mappings.fallbackOptions, fallbackMappings.fallbackOptions, "Keep fallback options")
    try expectEqual(decoded.mappings.profiles.map(\.id), [source.id, dependency.id], "Follow only fallback profile dependencies")
    try expectEqual(decoded.mappings.macros?.map(\.id), [editingMacro.id, reviewMacro.id], "Follow only fallback macro dependencies")
    try expect(decoded.replacement() == nil, "A scoped fallback backup cannot replace the settings library")

    let chord = ButtonCombination(buttons: [.upperLeft], dial: .clockwise)
    let current = DialMappings(virtualShuttle: .init(trigger: .dialToggle),
                               fallbackCombinations: [chord: .media(.mute)])
    let empty = try DialSettingsArchive.currentProfile(nil, in: DialMappings(fallback: [:]))
    let merged = try DialSettingsArchive.decode(empty.encode()).merge(into: current, includeFallback: true).mappings
    try expect(merged.fallback.isEmpty && merged.virtualShuttle == nil && merged.fallbackCombinations == nil,
               "An All Applications export represents the complete default layout, including cleared Virtual Shuttle and combination settings")
}

func testWebsiteArchiveVersion() throws {
    let website = DialAction.openWebsite("https://example.com/docs")
    let direct = DialSettingsArchive.allSettings(DialMappings(fallback: [.topLeft: website]))
    let macro = DialMacro(id: "website", name: "Documentation", groups: [[MacroStep(action: website)]])
    let nested = DialSettingsArchive.allSettings(DialMappings(macros: [macro]))
    for archive in [direct, nested] {
        let encoded = try archive.encode()
        let decoded = try DialSettingsArchive.decode(encoded)
        try expectEqual(decoded.version, 2, "Website actions require version 2 even in macro steps")
        try expectEqual(decoded.mappings, archive.mappings, "Preserve URL actions in archive round trips")
        var mislabeled = try unwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any],
                                    "Read the encoded archive envelope")
        mislabeled["version"] = 1
        do {
            _ = try DialSettingsArchive.decode(JSONSerialization.data(withJSONObject: mislabeled))
            try fail("A version-one archive cannot contain website actions")
        } catch DialSettingsArchiveError.invalidFormat {}
    }
}

func testArchiveSizeLimits() throws {
    let count = DialSettingsArchive.maximumFileBytes + 1
    do {
        _ = try DialSettingsArchive.decode(Data(repeating: 0x20, count: count))
        try fail("An oversized backup must be rejected before parsing")
    } catch DialSettingsArchiveError.fileTooLarge {}

    let mappings = DialMappings(fallback: [.topLeft: .text(String(repeating: "a", count: count))])
    do {
        _ = try DialSettingsArchive.allSettings(mappings).encode()
        try fail("An oversized backup must not be exportable")
    } catch DialSettingsArchiveError.fileTooLarge {}
}
