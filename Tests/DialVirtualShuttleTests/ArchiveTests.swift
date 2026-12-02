import Foundation

func testVirtualShuttleArchiveVersion() throws {
    let profile = DialProfile(application: nil, name: "Shuttle", identifier: "shuttle", virtualShuttle: .init(trigger: .off))
    let bindings: [VirtualShuttleControl: VirtualShuttleBinding] = [
        .zone(-7): .init(action: .media(.volumeDown), repeats: true),
        .transition(from: 7, to: 0): .init(action: .media(.playPause)),
    ]
    let source = DialMappings(profiles: [profile], virtualShuttle: .init(trigger: .lowerRight, idleMilliseconds: 800,
                                                                      showsOverlay: false, bindings: bindings))
    let archive = DialSettingsArchive.allSettings(source)
    let encoded = try archive.encode()
    let restored = try DialSettingsArchive.decode(encoded)
    try expectEqual(restored.version, 3, "Virtual shuttle settings encode in version 3")
    try expectEqual(restored.mappings, source, "Activation choices, options, zones, and transitions round trip")

    var document = try unwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any], "Read native archive envelope")
    document["version"] = 2
    do {
        _ = try DialSettingsArchive.decode(JSONSerialization.data(withJSONObject: document))
        try fail("A version-two archive cannot contain virtual shuttle settings")
    } catch DialSettingsArchiveError.invalidFormat {}

    for control in [VirtualShuttleControl.zone(8), .transition(from: 0, to: 0), .transition(from: -8, to: 0)] {
        let malformed = DialMappings(virtualShuttle: .init(bindings: [control: .init(action: .text("Invalid"))]))
        do {
            _ = try DialSettingsArchive.allSettings(malformed).encode()
            try fail("Invalid positional bindings must be rejected")
        } catch DialSettingsArchiveError.invalidFormat {}
    }
}

func testVirtualShuttleScopedArchiveSnapshot() throws {
    let profile = DialProfile(application: nil, name: "Shuttle", identifier: "shuttle", virtualShuttle: .init(bindings: [.zone(4): .init()]))
    let linked = DialProfile(application: nil, name: "Target", identifier: "target")
    let macro = DialMacro(id: "shuttle-center", name: "Shuttle Center", groups: [[
        MacroStep(action: .switchProfile(.profile(linked.id))),
    ]])
    let source = DialMappings(profiles: [profile, linked], macros: [macro], virtualShuttle: .init(trigger: .lowerRight, bindings: [
        .zone(4): .init(action: .media(.volumeUp)),
        .transition(from: 4, to: 0): .init(action: .macro(macro.id)),
    ]))

    let scoped = try DialSettingsArchive.decode(DialSettingsArchive.currentProfile(profile.id, in: source).encode())
    try expectEqual(scoped.version, 3, "A profile snapshot with inherited shuttle actions uses version 3")
    try expect(scoped.mappings.virtualShuttle == nil, "A profile file does not change global shuttle defaults")
    try expectEqual(scoped.mappings.profiles.map(\.id), [profile.id, linked.id], "Virtual transition dependencies are exported")
    try expectEqual(scoped.mappings.macros?.map(\.id), [macro.id], "The macro is reachable through a virtual transition")

    let other = DialMappings(virtualShuttle: .init(trigger: .dial, idleMilliseconds: 900, bindings: [
        .zone(-2): .init(action: .text("Local action")),
        .zone(4): .init(action: .media(.volumeDown)),
    ]))
    let merged = scoped.merge(into: other, includeFallback: false)
    let effective = merged.mappings.effectiveVirtualShuttle(profileID: profile.id)
    try expectEqual(merged.mappings.virtualShuttle, other.virtualShuttle, "Importing a profile preserves app-wide behaviour")
    try expectEqual(effective.trigger, .lowerRight, "The exported profile retains effective activation")
    try expect(effective.bindings[.zone(-2)] == nil, "A standalone profile does not inherit extra local actions")
    try expect(effective.bindings[.zone(4)] == nil, "An explicitly unassigned position stays empty without a placeholder")
    try expectEqual(effective.bindings[.transition(from: 4, to: 0)]?.action, .macro(macro.id), "Retain the linked macro")

    let defaults = try DialSettingsArchive.currentProfile(nil, in: source)
    try expectEqual(defaults.mappings.virtualShuttle, source.virtualShuttle, "All Applications exports its shuttle configuration")
    try expectEqual(defaults.mappings.profiles.map(\.id), [linked.id], "Follow dependencies attached to global virtual controls")
}

func testVirtualShuttleArchiveRemap() throws {
    let target = DialProfile(application: nil, name: "Target", identifier: "target")
    let macro = DialMacro(id: "zoom", name: "Zoom", groups: [[MacroStep(action: .text("zoom"))]])
    let source = DialProfile(application: nil, name: "Source", identifier: "source", virtualShuttle: .init(trigger: .upperLeft, bindings: [
        .zone(2): .init(action: .macro(macro.id)),
        .transition(from: 2, to: 0): .init(action: .switchProfile(.profile(target.id))),
        .zone(3): .init(action: .macro("missing")),
    ]))
    let incoming = DialSettingsArchive.allSettings(DialMappings(profiles: [source, target], macros: [macro]))
    let existing = DialMappings(profiles: [target], macros: [macro])
    let result = incoming.merge(into: existing, includeFallback: false, selecting: [source.id])
    let bindings = try unwrap(result.mappings.profile(withID: source.id)?.virtualShuttle?.bindings, "Import the selected virtual bindings")
    let copiedMacro = try unwrap(result.mappings.macros?.last, "Import the macro dependency")
    let copiedProfile = try unwrap(result.mappings.profiles.last, "Import the targeted profile")
    try expect(copiedMacro.id != macro.id && copiedProfile.id != target.id, "Both colliding IDs are renamed")
    try expectEqual(bindings[.zone(2)]?.action, .macro(copiedMacro.id), "Remap a virtual-zone macro reference")
    try expectEqual(bindings[.transition(from: 2, to: 0)]?.action, .switchProfile(.profile(copiedProfile.id)),
                    "Remap a virtual transition profile reference")
    try expectEqual(bindings[.zone(3)]?.action, .macro(nil), "Clear an unavailable virtual reference")
    try expectEqual(result.clearedReferences, 1, "Count cleared references from virtual controls")

    let global = DialSettingsArchive.allSettings(DialMappings(profiles: [target], macros: [macro], virtualShuttle: .init(bindings: [
        .zone(-1): .init(action: .macro(macro.id)),
        .transition(from: -1, to: 0): .init(action: .switchProfile(.profile(target.id))),
    ])))
    let globalMerge = global.merge(into: existing, includeFallback: true, selecting: [])
    let globalMacro = try unwrap(globalMerge.mappings.macros?.last, "Import the global zone's referenced macro")
    let globalProfile = try unwrap(globalMerge.mappings.profiles.last, "Import the global transition's referenced profile")
    try expectEqual(globalMerge.mappings.virtualShuttle?.bindings[.zone(-1)]?.action, .macro(globalMacro.id), "Remap a global zone action")
    try expectEqual(globalMerge.mappings.virtualShuttle?.bindings[.transition(from: -1, to: 0)]?.action,
                    .switchProfile(.profile(globalProfile.id)), "Remap a global transition")
}

func testVirtualShuttleMergingLegacyDefaults() throws {
    let local = DialMappings(virtualShuttle: .init(trigger: .upperRight, bindings: [.zone(2): .init(action: .text("Local"))]))
    let original = DialSettingsArchive.allSettings(DialMappings())
    let withWebsite = DialSettingsArchive.allSettings(DialMappings(fallback: [.topLeft: .openWebsite("https://example.com")]))
    try expectEqual([original.version, withWebsite.version], [1, 2], "Test both older archive versions")
    for archive in [original, withWebsite] {
        let result = archive.merge(into: local, includeFallback: true)
        try expectEqual(result.mappings.virtualShuttle, local.virtualShuttle, "An older archive preserves the virtual shuttle during merge")
        try expect(archive.replacement()?.mappings.virtualShuttle == nil, "Replacing all settings restores exactly what the backup contained")
    }
    let modern = DialSettingsArchive.allSettings(DialMappings(virtualShuttle: .init(trigger: .dial)))
    try expectEqual(modern.merge(into: local, includeFallback: true).mappings.virtualShuttle?.trigger, .dial,
                    "Current backups can replace the global virtual shuttle")
}

func testVirtualShuttleDialToggleArchive() throws {
    let inherited = DialProfile(application: nil, name: "Editing", identifier: "editing")
    let override = DialProfile(application: nil, name: "Review", identifier: "review",
                               virtualShuttle: .init(trigger: .dialToggle))
    let disabled = DialProfile(application: nil, name: "Export", identifier: "export",
                               virtualShuttle: .init(trigger: .off))
    let source = DialMappings(profiles: [inherited, override, disabled], virtualShuttle: .init(trigger: .dialToggle))
    let backup = try DialSettingsArchive.decode(DialSettingsArchive.allSettings(source).encode())
    try expectEqual(backup.mappings, source, "Round-trip the toggle as a stored global and per-profile trigger")
    try expectEqual(backup.mappings.effectiveVirtualShuttle(profileID: inherited.id).trigger, .dialToggle,
                    "An inherited profile follows the saved global toggle")
    try expectEqual(backup.mappings.effectiveVirtualShuttle(profileID: disabled.id).trigger, .off,
                    "An explicit Off profile overrides the global toggle")

    let scoped = try DialSettingsArchive.decode(DialSettingsArchive.currentProfile(override.id, in: source).encode())
    let sideTrigger = DialMappings(virtualShuttle: .init(trigger: .upperLeft))
    let merged = scoped.merge(into: sideTrigger, includeFallback: false)
    try expectEqual(merged.mappings.virtualShuttle?.trigger, .upperLeft, "Importing a profile keeps the current global trigger")
    try expectEqual(merged.mappings.effectiveVirtualShuttle(profileID: override.id).trigger, .dialToggle,
                    "The imported profile can choose toggle independently")
}
