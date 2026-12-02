import Carbon.HIToolbox
import CoreGraphics
import Foundation
import IOKit.hidsystem

@MainActor
func testSystemShortcutKeyPairs() throws {
    let expected: [(SystemCommand, Int, CGEventFlags)] = [
        (.spaceLeft, kVK_LeftArrow, .maskControl),
        (.spaceRight, kVK_RightArrow, .maskControl),
        (.tileWindowLeft, kVK_LeftArrow, [.maskSecondaryFn, .maskControl]),
        (.arrangeWindowsLeftRight, kVK_LeftArrow, [.maskSecondaryFn, .maskControl, .maskShift]),
        (.controlCenter, kVK_ANSI_C, .maskSecondaryFn),
        (.focusStatusMenu, kVK_F8, .maskControl),
    ]
    for (command, keyCode, flags) in expected {
        let shortcut = try unwrap(DesktopSystemControls.keyboardShortcut(for: command), "Resolve \(command.rawValue)")
        let events = try unwrap(shortcut.events(source: nil), "Create the events for \(command.rawValue)")
        try expectEqual(events.map(\.type), [.keyDown, .keyUp], "Send a stroke for \(command.rawValue)")
        for event in events {
            try expectEqual(event.getIntegerValueField(.keyboardEventKeycode), Int64(keyCode), "Use the correct key")
            try expectEqual(event.flags, flags, "Apply the command's native modifiers")
        }
    }
}

@MainActor
func testSystemShortcutAppSwitcher() throws {
    let shortcut = try unwrap(DesktopSystemControls.keyboardShortcut(for: .switchApp), "Resolve Switch App")
    let events = try unwrap(shortcut.events(source: nil, heldFlags: .maskShift), "Create the app-switching events")
    try expectEqual(events.map(\.type), [.flagsChanged, .keyDown, .keyUp, .flagsChanged],
                    "Press Command, tap Tab, and release Command")
    try expectEqual(events.map { $0.getIntegerValueField(.keyboardEventKeycode) },
                    [kVK_Command, kVK_Tab, kVK_Tab, kVK_Command].map(Int64.init), "Use Command and Tab")
    let command = CGEventFlags.maskCommand.union(CGEventFlags(rawValue: UInt64(NX_DEVICELCMDKEYMASK)))
    try expectEqual(events.map(\.flags), [command.union(.maskShift), command, command, .maskShift],
                    "Preserve the prior modifier state around a Command-Tab stroke")
    let heldEvents = try unwrap(shortcut.events(source: nil, heldFlags: .maskCommand), "Create Tab events")
    try expectEqual(heldEvents.map(\.type), [.keyDown, .keyUp], "Leave the user's Command key held")
}

func testSystemShortcutStorage() throws {
    let action = DialAction.system(.spaceRight)
    let step = MacroStep(action: action, repeatCount: 4)
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()

    let command = try decoder.decode(SystemCommand.self, from: Data("\"spaceRight\"".utf8))
    try expectEqual(command, .spaceRight, "Read the stored identifier")
    let mapping = try decoder.decode(DialAction.self, from: encoder.encode(action))
    try expectEqual(mapping, action, "Restore a Space switch mapping")
    let macroStep = try decoder.decode(MacroStep.self, from: encoder.encode(step))
    try expectEqual(macroStep, step, "Restore a macro with a system action")
    try expect(macroStep.isSupported, "Allow a Space switch in a macro")
    try expectEqual(macroStep.repetitions, 1, "Run the Space switch once")
    try expect(DialAction.system(.brightnessUp).supportsInterval, "Allow brightness to repeat")
}
