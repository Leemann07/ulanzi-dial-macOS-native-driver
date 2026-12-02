import Carbon.HIToolbox
import Foundation

func testStockPreset() throws {
    let stockArchive = try UlanziPresetArchive.read(stockPresetURL)
    let stock = try UlanziStudioPreset.decode(profileManifest: stockArchive.profileManifest,
                                             pageManifest: stockArchive.pageManifest, fallbackName: "Fallback")
    let stockBindings: [D100HControl: DialAction] = [
        .topLeft: .media(.previous), .topMiddle: .media(.playPause), .topRight: .media(.next),
        .upperLeft: shortcut(kVK_ANSI_V, "V", .command), .upperRight: shortcut(kVK_ANSI_Z, "Z", [.command, .shift]),
        .lowerLeft: shortcut(kVK_ANSI_C, "C", .command), .lowerRight: shortcut(kVK_ANSI_Z, "Z", .command),
        .dialPress: .media(.mute), .counterclockwise: .media(.volumeDown), .clockwise: .media(.volumeUp),
        .heldCounterclockwise: .media(.volumeDown), .heldClockwise: .media(.volumeUp)
    ]
    try expect(stock.name == "Default Profile" && stock.applicationBundleID == nil, "The stock Dial profile keeps its own name")
    try expect(stock.bindings == stockBindings, "Every calibrated physical button and dial direction is translated")
    try expect(stock.issues.isEmpty && stock.macros.isEmpty && stock.gestures.isEmpty, "Stock direct actions need no conversion notes")
}

func testMixedStudioActions() throws {
    let (mixed, calculator, resolved) = try mixedStudioPreset()
    let calculatorURL = URL(fileURLWithPath: calculator.path)
    try expect(mixed.name == "Archive Name", "An empty name uses the archive name")
    try expect(mixed.bindings[.topLeft] == shortcut(kVK_F10, "F10", [.option, .shift]), "Translate a Windows named modifier shortcut")
    try expect(mixed.bindings[.topMiddle] == .text("  Keep whitespace ☕  "), "Preserve text payload whitespace and Unicode")
    try expect(mixed.bindings[.topRight] == .openWebsite("https://example.com/preset?q=test#target"), "Keep HTTP(S) website URLs")
    try expect(mixed.bindings[.upperLeft] == .openApp(calculator) && resolved == [calculatorURL], "Resolve only the supported application target")
    try expect(mixed.bindings[.dialPress] == shortcut(kVK_LeftArrow, "←", .control), "Translate named navigation keys in dial subslots")
    try expect(mixed.bindings[.clockwise] == shortcut(kVK_F13, "F13"), "Translate an ordinary dial shortcut")
    try expect(mixed.macros.count == 1 && mixed.bindings[.lowerLeft] == .macro(mixed.macros.first?.id), "Text with Enter links to one macro")
    try expect(mixed.macros.first?.groups == [[MacroStep(action: .text("hello")), MacroStep(action: shortcut(kVK_Return, "↩"))]],
            "Text with Enter posts a separate Return key after the text")
    try expect(mixed.bindings[.upperRight] == nil && mixed.bindings[.lowerRight] == nil && mixed.bindings[.counterclockwise] == nil,
            "Unsafe URL schemes, third-party actions and unrecognized keys remain unassigned")
    try expect(mixed.issues.count == 6 && mixed.issues.contains { $0.control == .topLeft && $0.message.contains("already") },
            "Report duplicates, malformed actions and unsupported positions without discarding neighboring actions")
    try expect(mixed.issues.contains { $0.control == .lowerRight && $0.message.contains("example.plugin.action") },
            "Identify the unsupported plugin without showing its path")
}

func testImportedStudioProfile() throws {
    let (mixed, calculator, _) = try mixedStudioPreset()
    let imported = mixed.makeProfile(application: calculator)
    try expect(imported.application == calculator && imported.id != calculator.id, "The review's selected application is applied to a new profile")
    let combo = ButtonCombination(buttons: [.lowerRight], dial: .clockwise)
    let current = DialMappings(fallback: [.lowerRight: .text("fallback"), .clockwise: .scroll(.down, lines: 1)],
                               fallbackGestures: [.lowerRight: [.longPress: .text("fallback hold")]],
                               virtualShuttle: .init(trigger: .dialToggle, bindings: [.zone(1): .init(action: .media(.mute))]),
                               fallbackCombinations: [combo: .media(.mute)])
    let archive = DialSettingsArchive.allSettings(DialMappings(fallback: [:], profiles: [imported], macros: mixed.macros))
    let mappings = archive.merge(into: current, includeFallback: false).mappings
    try expect(imported.overrides[.lowerRight] == DialAction.none && mappings.action(for: .lowerRight, profileID: imported.id) == .none,
            "An imported unassigned button overrides All Applications")
    try expect(mappings.gestureAction(for: .longPress, control: .lowerRight, profileID: imported.id) == .none,
            "An imported unassigned gesture overrides All Applications")
    try expect(mappings.effectiveCombinations(profileID: imported.id).isEmpty,
               "A Studio profile does not acquire combinations from Dial OSS")
    let shuttle = mappings.effectiveVirtualShuttle(profileID: imported.id)
    try expect(shuttle.trigger == .off && shuttle.bindings.isEmpty, "Keep the imported dial click free of unrelated activation")
    try expect(mixed.makeProfile(application: nil).id != imported.id, "Repeated imports get independent identities")
}

func testInlineStudioActions() throws {
    let inline = try json(["Device": ["Model": "Dial"], "Controllers": [
        keypad([
            "0_0": action(prefix + "text", ["Text": "", "Enter": true]),
            "1_0": action(prefix + "text", ["Text": "invalid", "Enter": 1]),
            "2_0": action(prefix + "open", ["Path": "/private/tmp/archive.exe"]),
            "0_1": action("com.ulanzi.ulanzideck.keylogic.combo", ["Actions": [:]]),
            "1_1": action("com.ulanzi.ulanzideck.multiactions.routine", ["Actions": []])
        ])
    ]])
    var resolved: [URL] = []
    let inlinePreset = try UlanziStudioPreset.decode(profileManifest: inline, pageManifest: nil, fallbackName: "Inline") {
        resolved.append($0)
        return nil
    }
    try expect(resolved.isEmpty, "A Windows executable path must not reach app resolution")
    try expect(inlinePreset.bindings == [.topLeft: shortcut(kVK_Return, "↩")] && inlinePreset.macros.isEmpty,
            "An empty text action with Enter requires only a Return key")
    try expect(inlinePreset.issues.count == 4, "Reject malformed Enter options, executable targets and unknown nested actions")
}

func testStudioGestures() throws {
    let (nestedPreset, calculator) = try nestedStudioPreset()
    try expect(nestedPreset.applicationBundleID == calculator.id, "Resolve the local Studio manifest's application path")
    try expect(nestedPreset.bindings[.topLeft] == shortcut(kVK_ANSI_Q, "Q", [.control, .command]),
            "Translate the first Action Combination array position as a normal press")
    try expect(nestedPreset.gestures[.topLeft] == [.doublePress: .text("double"), .longPress: .text("hold")],
            "Translate the remaining Action Combination positions as double and long presses")
    try expect(nestedPreset.bindings[.topMiddle] == nil && nestedPreset.gestures[.topMiddle] == [
        .clockwise: shortcut(kVK_F19, "F19"), .counterclockwise: .media(.volumeDown)
    ], "A key and dial combination maps both directions and leaves a normal press unassigned")
    try expect(nestedPreset.bindings[.heldCounterclockwise] == nil &&
            nestedPreset.bindings[.counterclockwise] == shortcut(kVK_F16, "F16") &&
            nestedPreset.bindings[.dialPress] == shortcut(kVK_F17, "F17") &&
            nestedPreset.bindings[.clockwise] == shortcut(kVK_F18, "F18") &&
            nestedPreset.bindings[.heldClockwise] == shortcut(kVK_F20, "F20"),
            "Dial Trigger positions preserve empty entries and translate the four remaining directions")
    let nestedProfile = nestedPreset.makeProfile(application: calculator)
    try expect(nestedProfile.gestures?[.topLeft]?[.longPress] == .text("hold"), "Imported gestures survive profile construction")
}

func testStudioSequences() throws {
    let (nestedPreset, _) = try nestedStudioPreset()
    try expect(nestedPreset.macros.count == 2, "Convert the two fully supported sequences")
    try expect(nestedPreset.bindings[.topRight] == .macro(nestedPreset.macros[1].id) && nestedPreset.macros[1].groups == [[
        MacroStep(action: shortcut(kVK_ANSI_T, "T", .command)), MacroStep(delayMilliseconds: 125),
        MacroStep(action: .text("sequence")), MacroStep(action: shortcut(kVK_Return, "↩")),
        MacroStep(action: .openWebsite("https://example.com/"))
    ]], "A sequence preserves order, delay, optional Return and a final website action")
    try expect(nestedPreset.bindings[.upperLeft] == .macro(nestedPreset.macros[0].id) && nestedPreset.macros[0].groups == [
        [], [MacroStep(action: .media(.next))]
    ], "A switching sequence preserves both groups, including an empty group")
    try expect(nestedPreset.issues.count == 3 && nestedPreset.issues.contains { $0.message.contains("Sequence step 2") },
            "An incompatible sequence stays unassigned and reports the failing step")
}
