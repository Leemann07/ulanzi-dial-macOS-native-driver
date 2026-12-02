import Foundation

func testMergeCollisions() throws {
    let selected = try DialSettingsArchive.decode(DialSettingsArchive.currentProfile(source.id, in: settings).encode())
    let merged = selected.merge(into: current, includeFallback: true)
    let newProfile = try unwrap(merged.mappings.profiles.first { $0.name == "Editing (Imported)" }, "Find the copied import item")
    let newEditingMacro = try unwrap(merged.mappings.macros?.first { $0.name == "Start Review (Imported)" }, "Find the copied import item")
    let newReviewMacro = try unwrap(merged.mappings.macros?.first { $0.name == "Back to Edit (Imported)" }, "Find the copied import item")
    try expect(merged.mappings.fallback == current.fallback, "A profile-only merge leaves local fallback bindings in place")
    try expect(merged.copiedProfiles == 1 && merged.copiedMacros == 2, "Collisions include stale references in local mappings")
    try expect(merged.mappings.profile(withID: localProfile.id) == localProfile && merged.mappings.macros?.first == localMacro,
            "Local profiles and macros keep their IDs and contents")
    try expect(merged.mappings.macros?.contains(where: { $0.id == reviewMacro.id }) == false,
            "An unrelated import cannot revive a stale local macro link")
    try expect(newProfile.overrides[.topLeft] == .macro(newEditingMacro.id), "Imported mapping follows the new macro ID")
    try expect(merged.mappings.profile(withID: dependency.id)?.overrides[.topRight] == .macro(newReviewMacro.id),
            "Transitive dependency follows its remapped macro ID")
    try expect(newReviewMacro.groups.first?.first?.action == .switchProfile(.profile(newProfile.id)),
            "An imported macro step follows the remapped named profile")
}

func testMergeFallback() throws {
    let full = try DialSettingsArchive.decode(DialSettingsArchive.allSettings(settings).encode())
    let mergedWithoutFallback = full.merge(into: current, includeFallback: false)
    try expect(mergedWithoutFallback.mappings.fallback == current.fallback && mergedWithoutFallback.clearedReferences == 2,
            "Unchecked fallback is excluded from writes and warnings")
    let mergedWithFallback = full.merge(into: current, includeFallback: true)
    try expect(mergedWithFallback.mappings.fallback[.topMiddle] == .macro(nil) && mergedWithFallback.clearedReferences == 3,
            "Selecting fallback applies sanitized All Applications mappings")
    try expect(mergedWithFallback.mappings.fallbackOptions == settings.fallbackOptions,
            "Selecting fallback imports its mapping options")
}

func testSelectiveMerge() throws {
    let full = try DialSettingsArchive.decode(DialSettingsArchive.allSettings(settings).encode())
    let selectedMerge = full.merge(into: current, includeFallback: false, selecting: [source.id])
    let selectedProfile = try unwrap(selectedMerge.mappings.profiles.first { $0.name == "Editing (Imported)" }, "Find the copied import item")
    let selectedMacro = try unwrap(selectedMerge.mappings.macros?.first { $0.name == "Start Review (Imported)" }, "Find the copied import item")
    let selectedLinkedMacro = try unwrap(selectedMerge.mappings.macros?.first { $0.name == "Back to Edit (Imported)" }, "Find the copied import item")
    try expect(selectedMerge.importedProfileIDs == [source.id, dependency.id], "Selective merge previews the chosen and linked profiles")
    try expect(selectedMerge.importedMacroCount == 2 && selectedMerge.clearedReferences == 2,
            "Selective merge previews the reachable macros and only the included missing links")
    try expect(selectedMerge.mappings.profile(withID: unrelated.id) == nil
            && selectedMerge.mappings.macros?.contains(where: { $0.id == unrelatedMacro.id }) == false,
            "Unselected profiles and macros are omitted unless referenced")
    try expect(selectedMerge.mappings.fallback == current.fallback
            && selectedMerge.mappings.action(for: .clockwise, profileID: selectedProfile.id) == .scroll(.down, lines: 3),
            "A selectively imported profile inherits the local fallback if the backup fallback is omitted")
    try expect(selectedProfile.overrides[.topLeft] == .macro(selectedMacro.id)
            && selectedLinkedMacro.groups.first?.first?.action == .switchProfile(.profile(selectedProfile.id)),
            "Selective merge preserves rewritten references through a profile and macro cycle")
}

func testEmptySelection() throws {
    let full = try DialSettingsArchive.decode(DialSettingsArchive.allSettings(settings).encode())
    let noSelection = full.merge(into: current, includeFallback: false, selecting: [])
    try expect(!noSelection.hasImportableSettings && noSelection.mappings == current,
            "An empty selection has no imported settings")
}

func testFallbackDependencies() throws {
    var fallbackLinkedSettings = settings
    fallbackLinkedSettings.fallback[.dialPress] = .macro(unrelatedMacro.id)
    var fallbackLinkedMacro = unrelatedMacro
    fallbackLinkedMacro.groups = [[MacroStep(action: .switchProfile(.profile(unrelated.id)))]]
    fallbackLinkedSettings.macros = [editingMacro, reviewMacro, fallbackLinkedMacro]
    let fallbackLinkedArchive = DialSettingsArchive.allSettings(fallbackLinkedSettings)
    let fallbackSelection = fallbackLinkedArchive.merge(into: current, includeFallback: true, selecting: [])
    try expect(fallbackSelection.hasImportableSettings && fallbackSelection.includesFallback,
            "All Applications can be selected without selecting a profile")
    try expect(fallbackSelection.importedProfileIDs == [unrelated.id] && fallbackSelection.importedMacroCount == 1,
            "Selected fallback follows its macro and the profile reached by that macro")
    try expect(fallbackSelection.mappings.fallback[.dialPress] == .macro(unrelatedMacro.id)
            && fallbackSelection.mappings.fallbackOptions == settings.fallbackOptions,
            "Selected fallback keeps the linked binding and included mapping options")
    try expect(fallbackSelection.mappings.profile(withID: dependency.id) == nil,
            "Fallback-only import omits profiles outside its dependency chain")
    let combinedSelection = fallbackLinkedArchive.merge(into: current, includeFallback: true, selecting: [source.id])
    try expect(combinedSelection.importedProfileIDs == [source.id, dependency.id, unrelated.id]
            && combinedSelection.importedMacroCount == 3, "Profile and fallback dependencies can be imported together")
}

func testImportedDefault() throws {
    let initial = try DialSettingsArchive.decode(initialArchive)
    let safariProfile = try unwrap(initial.mappings.profiles.first, "Find the legacy Safari profile")
    let safariReview = DialProfile(application: safariProfile.application, name: "Safari Review",
                                  overrides: [.topRight: .switchProfile(.nextForApp)],
                                  identifier: "safari-review")
    var alternatives = DialMappings(profiles: [safariProfile, safariReview])
    try expect(alternatives.preferProfile(safariReview.id), "A second profile can be chosen as the app's default")
    let alternativesArchive = try DialSettingsArchive.decode(DialSettingsArchive.allSettings(alternatives).encode())
    try expect(alternativesArchive.replacement()?.mappings.automaticProfile(for: safariProfile.application?.id) == safariReview.id,
            "Replacing settings preserves app defaults")
    let collision = DialMappings(profiles: [DialProfile(application: nil, name: "Local", identifier: safariReview.id)])
    let alternativesMerge = alternativesArchive.merge(into: collision, includeFallback: false)
    let importedDefault = alternativesMerge.mappings.automaticProfile(for: safariProfile.application?.id)
    try expect(importedDefault != nil && importedDefault != safariReview.id
            && alternativesMerge.mappings.profile(withID: importedDefault)?.name == "Safari Review (Imported)",
            "Merging remaps the imported default's ID when it collides")
    let retainLocalDefault = alternativesArchive.merge(into: initial.mappings, includeFallback: false)
    try expect(retainLocalDefault.mappings.automaticProfile(for: safariProfile.application?.id) == safariProfile.id,
            "Merging preserves the default of an app that already has profiles")
    let nonDefaultOnly = alternativesArchive.merge(into: DialMappings(), includeFallback: false, selecting: [safariProfile.id])
    try expect(nonDefaultOnly.mappings.defaultProfiles == nil
            && nonDefaultOnly.mappings.automaticProfile(for: safariProfile.application?.id) == safariProfile.id,
            "Selective merge only retains defaults for imported profiles")
}
