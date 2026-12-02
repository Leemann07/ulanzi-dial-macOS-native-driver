import Carbon.HIToolbox
import CoreGraphics
import Foundation

func testEmbeddedDriverLocation() throws {
    let app = URL(fileURLWithPath: "/tmp/Fixture Apps/Dial OSS.app", isDirectory: true)
    let driver = SharedDriverSettings.driverURL(in: app)
    try expect(driver.path == "/tmp/Fixture Apps/Dial OSS.app/Contents/Library/LoginItems/Dial OSS Driver.app",
               "Find the helper at the main app’s login item path")
    try expect(SharedDriverSettings.containingApp(for: driver) == app, "Recover the settings app URL from the embedded helper")
    try expect(SharedDriverSettings.driverIdentifier == SharedDriverSettings.appIdentifier + ".driver",
               "Give the embedded helper its own bundle identifier")
}

func testShortcutModifiers() throws {
    let defaultShortcut = SharedDriverSettings.defaultShortcut
    try expect(defaultShortcut.keyCode == UInt16(kVK_ANSI_D) && defaultShortcut.label == "⌃⌥⌘D",
               "Keep the platform default settings shortcut")
    let noise: CGEventFlags = [.maskAlphaShift, .maskNumericPad, .maskSecondaryFn]
    let shortcut = Shortcut(keyCode: UInt16(kVK_F10), modifiers: noise.union([.maskAlternate, .maskShift]).rawValue, keyName: "F10")
    try expect(shortcut.flags == [.maskAlternate, .maskShift] && shortcut.label == "⌥⇧F10",
               "Strip event flags that are not part of the shortcut")
    try expect(KeyboardModifiers(rawValue: noise.rawValue).actionValue == nil, "Do not create an action modifier from unrelated flags")
}

func testInvalidSettingsShortcut() throws {
    let hotkey = SettingsHotKey()
    for flags: CGEventFlags in [[], [.maskShift], [.maskAlphaShift, .maskSecondaryFn]] {
        let shortcut = Shortcut(keyCode: UInt16(kVK_F10), modifiers: flags.rawValue, keyName: "F10")
        do {
            try hotkey.register(shortcut)
            try fail("Reject settings shortcuts missing Command, Control, or Option")
        } catch let error as LocalizedError {
            try expect(error.errorDescription == "Include Command, Control, or Option in the shortcut.",
                       "Reject invalid modifiers before attempting to register a Carbon hotkey")
        }
    }
}
