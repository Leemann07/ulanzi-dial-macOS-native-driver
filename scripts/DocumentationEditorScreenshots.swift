import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
func editorDocumentationScreenshots() throws -> [DocumentationScreenshot] {
    [macroScreenshot(), combinationScreenshot(), try shuttleImportScreenshot()]
}

private func shortcut(_ keyCode: Int, _ name: String) -> DialAction {
    .shortcut(Shortcut(keyCode: UInt16(keyCode), modifiers: 0, keyName: name))
}

@MainActor
private func macroScreenshot() -> DocumentationScreenshot {
    let macros = [
        DialMacro(id: "documentation-mark-cut", name: "Premiere · Mark Cut", groups: [[
            MacroStep(action: shortcut(kVK_UpArrow, "↑")),
            MacroStep(action: shortcut(kVK_RightArrow, "→"), delayMilliseconds: 120,
                      repeatCount: 2, repeatIntervalMilliseconds: 50),
            MacroStep(action: shortcut(kVK_ANSI_M, "M"), delayMilliseconds: 90),
        ]]),
        DialMacro(id: "documentation-pick-and-advance", name: "Pick and Advance", groups: [[
            MacroStep(action: shortcut(kVK_ANSI_V, "V")),
            MacroStep(action: shortcut(kVK_RightArrow, "→"), delayMilliseconds: 80),
        ]]),
    ]
    return DocumentationScreenshot(
        filename: "dial-oss-macros.png",
        size: NSSize(width: 805, height: 530),
        title: "Dial OSS Macros",
        content: AnyView(MacroEditor(documentationMacros: macros, selectedStep: 1))
    )
}

@MainActor
private func combinationScreenshot() -> DocumentationScreenshot {
    let clockwise = ButtonCombination(buttons: [.upperLeft], dial: .clockwise)
    let counterclockwise = ButtonCombination(buttons: [.upperLeft], dial: .counterclockwise)
    let click = ButtonCombination(buttons: [.upperLeft], dial: .dialPress)
    let profile = DialProfile(application: nil, name: "After Effects", identifier: "documentation-after-effects",
                              combinations: [
                                  clockwise: shortcut(kVK_PageDown, "Page Down"),
                                  counterclockwise: shortcut(kVK_PageUp, "Page Up"),
                                  click: shortcut(kVK_Space, "Space"),
                              ])
    let model = DialModel(documentationMappings: DialMappings(fallback: [:], profiles: [profile]), profileID: profile.id)
    return DocumentationScreenshot(
        filename: "dial-oss-combinations.png",
        size: NSSize(width: 720, height: 515),
        title: "Dial OSS",
        content: AnyView(ButtonCombinationEditor(documentationModel: model, profileID: profile.id, combination: clockwise))
    )
}

@MainActor
private func shuttleImportScreenshot() throws -> DocumentationScreenshot {
    // Decode the same version 1 backup format as a file chosen from Settings Files.
    let backupData = Data(#"""
        {
          "version": 1,
          "mappings": {
            "defaults": {},
            "profiles": [{
              "id": "documentation-premiere-pro",
              "name": "Premiere Pro",
              "targetBundleID": "com.adobe.PremierePro",
              "devices": {
                "proV2": {"actions": {
                  "button-6": {"kind": "shortcut", "note": "Set in point", "shortcut": {"keyCode": 34, "keyLabel": "I"}},
                  "button-8": {"kind": "shortcut", "note": "Set out point", "shortcut": {"keyCode": 31, "keyLabel": "O"}},
                  "shuttle-1": {"kind": "shortcut", "note": "Play forward", "shortcut": {"keyCode": 37, "keyLabel": "L"}},
                  "shuttle-transition:1:2": {"kind": "shortcut", "note": "Speed up playback", "shortcut": {"keyCode": 37, "keyLabel": "L"}}
                }}
              }
            }]
          }
        }
        """#.utf8)
    let backup = try ShuttleSettingsBackup.decode(backupData)
    let plan = ShuttleSettingsImport(backup: backup, model: .proV2, resolveApplication: { _ in nil })
    guard let profile = plan.previews.first else { throw EditorScreenshotError.missingShuttleProfile }
    let focus = ShuttleImportFocus(selecting: .shuttle(.button(6)), in: profile)
    return DocumentationScreenshot(
        filename: "dial-oss-shuttle-import.png",
        size: NSSize(width: 590, height: 660),
        title: "Dial OSS",
        content: AnyView(ShuttleSettingsImportView(documentationBackup: backup, filename: "Premiere Pro.contourshuttle",
                                                  model: .proV2, focus: focus)
            .padding(20)
            .nativeSettingsButton(fallback: .automatic))
    )
}

private enum EditorScreenshotError: Error {
    case missingShuttleProfile
}
