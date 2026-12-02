import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
func settingsDocumentationScreenshots() throws -> [DocumentationScreenshot] {
    let profileID = "premiere-pro"
    let transition = VirtualShuttleControl.transition(from: 2, to: 3)
    let premiere = DialProfile(
        application: ApplicationTarget(documentationID: "com.Adobe.PremierePro", name: "Premiere Pro"),
        name: "Premiere Pro",
        overrides: [
            .topLeft: documentationKey(kVK_ANSI_J, "J"),
            .topMiddle: documentationKey(kVK_ANSI_K, "K"),
            .upperLeft: documentationKey(kVK_UpArrow, "↑"),
            .upperRight: documentationKey(kVK_DownArrow, "↓"),
            .clockwise: documentationKey(kVK_RightArrow, "→"),
            .counterclockwise: documentationKey(kVK_LeftArrow, "←"),
            .dialPress: documentationKey(kVK_Space, "Space"),
        ],
        options: [
            .topLeft: MappingOptions(note: "Play in reverse"),
            .topMiddle: MappingOptions(note: "Stop playback"),
            .upperLeft: MappingOptions(note: "Previous edit point"),
            .upperRight: MappingOptions(note: "Next edit point"),
            .clockwise: MappingOptions(note: "Advance one frame"),
            .counterclockwise: MappingOptions(note: "Go back one frame"),
            .dialPress: MappingOptions(note: "Play or pause"),
        ],
        identifier: profileID,
        combinations: [
            ButtonCombination(buttons: [.upperLeft], dial: .counterclockwise): documentationKey(kVK_UpArrow, "↑"),
            ButtonCombination(buttons: [.upperRight], dial: .clockwise): documentationKey(kVK_DownArrow, "↓"),
        ]
    )
    let mappings = DialMappings(profiles: [
        premiere,
        DialProfile(application: ApplicationTarget(documentationID: "com.adobe.AfterEffects", name: "After Effects"),
                    name: "After Effects", overrides: [.clockwise: documentationKey(kVK_PageDown, "⇟")]),
        DialProfile(application: ApplicationTarget(documentationID: "com.adobe.LightroomClassicCC7", name: "Lightroom Classic"),
                    name: "Lightroom Classic", overrides: [.clockwise: documentationKey(kVK_RightArrow, "→")]),
    ])

    var shuttleMappings = mappings
    shuttleMappings.profiles[0].virtualShuttle = VirtualShuttleProfile(trigger: .dialToggle, bindings: [
        .zone(0): VirtualShuttleBinding(action: documentationKey(kVK_ANSI_K, "K"), note: "Stop playback"),
        .transition(from: 0, to: 1): VirtualShuttleBinding(action: documentationKey(kVK_ANSI_L, "L"), note: "Play forward"),
        .transition(from: 1, to: 2): VirtualShuttleBinding(action: documentationKey(kVK_ANSI_L, "L"), note: "Speed up playback"),
        transition: VirtualShuttleBinding(action: documentationKey(kVK_ANSI_L, "L"), note: "Speed up forward playback"),
    ])

    let diagram = DialModel(documentationMappings: mappings, profileID: profileID)
    let preview = DialModel(documentationMappings: mappings, profileID: profileID, viewMode: .preview)
    let shuttle = DialModel(documentationMappings: shuttleMappings, profileID: profileID, shuttlePosition: 3)
    let assistant = DialModel(documentationMappings: mappings, profileID: profileID, viewMode: .preview)
    let draft = try assistant.preparePresetEdit(.init(operations: [
        .init(kind: .binding, profileID: profileID, trigger: "topRight", action: "shortcut", value: "M", note: "Add marker"),
    ]))
    let session = AppleIntelligenceDraftView.Session(documentationMessages: [
        PresetEditMessage(role: .user, text: "Set Top Right to M and label it Add marker."),
        PresetEditMessage(role: .assistant, text: "Top Right will add a marker at the playhead. Review the draft in Preview."),
    ])
    let size = NSSize(width: 1_120, height: 700)
    let title = "Dial OSS Settings"

    return [
        DocumentationScreenshot(filename: "dial-oss-settings.png", size: size, title: title,
            content: AnyView(SettingsView(documentationModel: diagram, profileID: profileID, selection: .physical(.clockwise)))),
        DocumentationScreenshot(filename: "dial-oss-profile-preview.png", size: size, title: title,
            content: AnyView(SettingsView(documentationModel: preview, profileID: profileID, selection: .physical(.clockwise)))),
        DocumentationScreenshot(filename: "dial-oss-virtual-shuttle.png", size: size, title: title,
            content: AnyView(SettingsView(documentationModel: shuttle, profileID: profileID, selection: .shuttle(transition)))),
        DocumentationScreenshot(filename: "dial-oss-apple-intelligence.png", size: NSSize(width: size.width, height: 788), title: title,
            content: AnyView(SettingsView(documentationModel: assistant, profileID: profileID, selection: .physical(.topRight),
                                         session: session, draft: draft))),
    ]
}

private func documentationKey(_ code: Int, _ name: String) -> DialAction {
    .shortcut(Shortcut(keyCode: UInt16(code), modifiers: 0, keyName: name))
}

private extension ApplicationTarget {
    init(documentationID: String, name: String) {
        id = documentationID
        self.name = name
        path = ""
    }
}
