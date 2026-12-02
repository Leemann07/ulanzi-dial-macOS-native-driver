import Carbon.HIToolbox
import Foundation

func json(_ object: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: object)
}

func action(_ identifier: String, _ parameters: [String: Any]) -> [String: Any] {
    ["Action": identifier, "ActionParam": parameters]
}

func keypad(_ actions: [String: Any]) -> [String: Any] {
    ["Type": "Keypad", "Actions": actions]
}

func shortcut(_ key: Int, _ name: String, _ modifiers: KeyboardModifiers = []) -> DialAction {
    .shortcut(Shortcut(keyCode: UInt16(key), modifiers: modifiers.rawValue, keyName: name))
}

let stockPresetURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Fixtures/studio-d100h-default.ulanziDeckProfile")

let prefix = "com.ulanzi.ulanzideck.system."

private let applicationURL = URL(fileURLWithPath: "/Applications/Fixture.app")

private func applicationFixture() throws -> ApplicationTarget {
    try JSONDecoder().decode(ApplicationTarget.self, from: json([
        "id": "example.fixture", "name": "Fixture", "path": applicationURL.path,
    ]))
}

func mixedStudioPreset() throws -> (preset: UlanziStudioPreset, application: ApplicationTarget, resolvedLocations: [URL]) {
    let metadata = try json(["Device": ["Model": "D100H"], "Name": "   ", "Version": 2])
    let calculatorURL = applicationURL
    let calculator = try applicationFixture()
    var resolved = [URL]()
    let mixedPage = try json(["Controllers": [
        keypad([
            "0_0": action(prefix + "hotkey", ["Hotkey": "Alt+Shift+F10"]),
            "1_0": action(prefix + "text", ["Text": "  Keep whitespace ☕  ", "Enter": false]),
            "2_0": action(prefix + "website", ["Url": "https://example.com/preset?q=test#target"]),
            "0_1": action(prefix + "open", ["Path": calculatorURL.path]),
            "1_1": action(prefix + "website", ["Url": "file:///private/tmp/script.sh"]),
            "2_1": action(prefix + "text", ["Text": "hello", "Enter": true]),
            "1_2": action("example.plugin.action", ["Path": "/bin/sh"]),
            "3_3": action(prefix + "hotkey", ["Hotkey": "⌘ A"]),
            "4_4": [:]
        ]),
        ["Type": "Encoder", "Actions": ["0_2": action(prefix + "hotkey", [
            "knob_press": ["Hotkey": "Ctrl+Left"],
            "knob_rotate_left": ["Hotkey": "☃"],
            "knob_rotate_right": ["Hotkey": "F13"],
            "knob_hold_left": [:],
            "knob_hold_right": NSNull(),
            "knob_invalid": ["Hotkey": "F20"]
        ])]],
        keypad(["0_0": action(prefix + "hotkey", ["Hotkey": "⌃ ⌘ Q"])])
    ]])
    let mixed = try UlanziStudioPreset.decode(profileManifest: metadata, pageManifest: mixedPage,
                                             fallbackName: "Archive Name") { url in
        resolved.append(url)
        return url == calculatorURL ? calculator : nil
    }
    return (mixed, calculator, resolved)
}

func nestedStudioPreset() throws -> (preset: UlanziStudioPreset, application: ApplicationTarget) {
    let calculatorURL = applicationURL
    let calculator = try applicationFixture()
    let combination = "com.ulanzi.ulanzideck.keylogic.combo"
    let rotation = "com.ulanzi.dial.system.combo"
    let trigger = "com.ulanzi.ulanzideck.keylogic.trigger"
    let sequence = "com.ulanzi.ulanzideck.multiactions.routine"
    let switchingSequence = "com.ulanzi.ulanzideck.multiactions.routine2"
    let delay = "com.ulanzi.ulanzideck.multiactions.delay"
    let nested = try json(["Device": ["Model": "Dial"], "App": calculatorURL.path, "Controllers": [
        keypad([
            "0_0": action(combination, ["KEY_MULTI_INFO": ["Actions": [
                action(prefix + "hotkey", ["Hotkey": "⌃ ⌘ Q"]),
                action(prefix + "text", ["Text": "double"]),
                action(prefix + "text", ["Text": "hold"])
            ]]]),
            "1_0": action(rotation, [
                "knob_rotate_left": ["Hotkey": "Volumn_Down"], "knob_rotate_right": ["Hotkey": "F19"]
            ]),
            "2_0": action(sequence, ["KEY_MULTI_INFO": ["Actions": [
                action(prefix + "hotkey", ["Hotkey": "⌘ T"]),
                action(delay, ["Value": 125]),
                action(prefix + "text", ["Text": "sequence", "Enter": true]),
                action(prefix + "website", ["Url": "https://example.com/"])
            ]]]),
            "0_1": action(switchingSequence, ["KEY_MULTI_INFO": ["Actions": [
                [], [action(prefix + "multimedia", ["Hotkey": "Next_Track"])]
            ]]]),
            "1_1": action(sequence, ["KEY_MULTI_INFO": ["Actions": [
                action(prefix + "hotkey", ["Hotkey": "⌘ T"]),
                action("example.plugin.action", [:])
            ]]]),
            "2_1": action(sequence, ["KEY_MULTI_INFO": ["Actions": [
                action(prefix + "website", ["Url": "https://example.com/"]),
                action(prefix + "hotkey", ["Hotkey": "F1"])
            ]]]),
            "1_2": action(sequence, ["KEY_MULTI_INFO": ["Actions": [action(delay, ["Value": 60_001])]]])
        ]),
        ["Type": "Encoder", "Actions": ["0_2": action(trigger, ["Actions": [
            [:], action(prefix + "hotkey", ["Hotkey": "F16"]), action(prefix + "hotkey", ["Hotkey": "F17"]),
            action(prefix + "hotkey", ["Hotkey": "F18"]), action(prefix + "hotkey", ["Hotkey": "F20"])
        ]])]]
    ]])
    let nestedPreset = try UlanziStudioPreset.decode(profileManifest: nested, pageManifest: nil, fallbackName: "Nested") { url in
        url == calculatorURL ? calculator : nil
    }
    return (nestedPreset, calculator)
}
