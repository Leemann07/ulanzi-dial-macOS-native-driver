import Carbon.HIToolbox
import Foundation

enum PresetFileSchema {
    static let fileFormat: [String: Any] = [
        "extension": ".\(DialSettingsArchive.fileExtension)",
        "encoding": "JSON",
        "accepted_versions": [1, 2, 3, 4],
        "description": "A Dial OSS settings archive has version, scope and mappings. Use the starting-point tool for a valid profile envelope, or export a saved profile to inspect its dependencies.",
        "scope_examples": [
            "all_settings": ["allSettings": [String: String]()],
            "all_applications": ["allApplications": [String: String]()],
            "profile": ["profile": ["_0": "profile-id"]],
        ],
        "mapping_fields": [
            "fallback": "All Applications control/action pairs. Leave empty in a profile-only archive.",
            "fallbackOptions": "Optional All Applications control/options pairs.",
            "profiles": "An array of profiles with name, overrides, and identifier. Older profiles use application.id as their identifier.",
            "macros": "Optional macros with id, name, and groups of ordered steps.",
            "defaultProfiles": "Optional dictionary from app bundle IDs to their automatic default profile IDs.",
            "fallbackGestures": "Optional All Applications control/gesture map pairs.",
            "virtualShuttle": "Optional All Applications configuration and zone/transition binding pairs.",
            "fallbackCombinations": "Optional All Applications dictionary keyed by canonical combination codes.",
        ],
        "profile_fields": [
            "identifier": "Stable profile ID. Required for a manual profile with no application.",
            "name": "Display name.",
            "application": "Optional target application with id, name, and path.",
            "overrides": "Control/action pairs. The corresponding All Applications mapping is inherited when an override is omitted.",
            "options": "Optional control/options pairs. Options contain note and repeatMode.",
            "gestures": "Optional control/gesture map pairs. A gesture map uses doublePress, longPress, clockwise, or counterclockwise.",
            "virtualShuttle": "Optional trigger and zone/transition binding pairs. A binding includes action and repeats, with an optional repeatIntervalMilliseconds.",
            "combinations": "Optional dictionary keyed by the canonical combination code.",
            "inheritsCombinations": "Optional Boolean. A profile inherits All Applications combinations unless this is false.",
        ],
        "encoding_notes": [
            "Control pairs are a flat array alternating between the decimal control code and its value. Virtual Shuttle pairs alternate between an encoded zone or transition object and a binding.",
            "Actions use an object keyed by case name with a nested payload. Use the encoded examples for exact field names.",
            "A matched profile or macro ID in a merge creates a copy and rewrites internal references. Inspect the preview before importing.",
            "Use version 4 when a drafted archive uses combinations. Virtual Shuttle uses version 3 or later and gestures use version 2 or later.",
        ],
    ]

    static let controls: [String: Any] = [
        "physical": D100HControl.allCases.map { [
            "name": String(describing: $0), "title": $0.displayName, "backup_code": Int($0.rawValue),
            "supports_hold": $0.supportsHold,
        ] as [String: Any] },
        "gestures": [
            "kinds": ButtonGesture.allCases.map(\.rawValue),
            "edit_trigger": "gesture:<button>:<kind>",
            "example": "gesture:upperLeft:doublePress",
        ],
        "virtual_shuttle": [
            "positions": Array(VirtualShuttleControl.zoneRange),
            "activation_values": VirtualShuttleTrigger.allCases.map(\.rawValue),
            "zone_backup_key": ["zone": ["_0": -2]],
            "transition_backup_key": ["transition": ["from": -2, "to": 0]],
            "zone_edit_trigger": "zone:<position>",
            "transition_edit_trigger": "transition:<from>:<to>",
            "activation_edit_trigger": "virtualShuttle",
            "description": "Negative positions are left of Center. A transition joins two distinct positions. Configure activation if the selected profile has Virtual Shuttle off.",
        ],
    ]

    static let combinations: [String: Any] = [
        "buttons": "Use two or more unique holdable button codes in ascending order, joined by +.",
        "with_dial": "Use one or more holdable button codes followed by : and a dial-click or dial-rotation code.",
        "button_example": ButtonCombination(buttons: [.topLeft, .upperLeft]).codingKey.stringValue,
        "dial_example": ButtonCombination(buttons: [.upperLeft], dial: .clockwise).codingKey.stringValue,
        "edit_trigger": "combination:<code>",
        "inheritance": "A local assignment overrides the same combination from All Applications. An explicit none masks it.",
    ]

    static func example() throws -> [String: Any] {
        let id = "example-editor"
        let combo = ButtonCombination(buttons: [.upperLeft], dial: .clockwise)
        let arrow = Shortcut(keyCode: UInt16(kVK_RightArrow), modifiers: 0, keyName: "→")
        let profile = DialProfile(name: "Example Editor", overrides: [.topLeft: .shortcut(.defaultShortcut)],
                                  identifier: id, combinations: [combo: .shortcut(arrow)], inheritsCombinations: false)
        let mappings = DialMappings(fallback: [:], profiles: [profile])
        let backup = try DialSettingsArchive.currentProfile(id, in: mappings)
        return [
            "description": "Top Left sends Space. Hold Upper Left and turn clockwise to send Right Arrow.",
            "backup": try JSONSerialization.jsonObject(with: backup.encode()),
        ]
    }

    static func editProposal() throws -> [String: Any] {
        let newID = UUID(uuid: (0xa5, 0x03, 0xa7, 0x3f, 0x16, 0xfe, 0x4c, 0xcb, 0xac, 0xd4, 0x2c, 0xc6, 0x04, 0xda, 0x0a, 0xb8))
        let example = PresetEditProposal(operations: [
            .init(kind: .duplicateProfile, profileID: "example-editor", name: "Frame Review", newProfileID: newID),
            .init(kind: .binding, profileID: newID.uuidString, trigger: "clockwise", action: "shortcut",
                  value: "Right Arrow", note: "Advance one frame"),
        ])
        return [
            "description": "A batch that can be prepared for review by dial-oss-agent.",
            "version": PresetEditProposal.currentVersion,
            "operations": [
                "renameProfile": ["profileID": "Existing profile ID", "name": "New display name"],
                "duplicateProfile": ["profileID": "Existing profile ID, or omit to copy All Applications.", "name": "Copy name",
                                     "newProfileID": "Fresh UUID. Other operations in the batch can target the copy."],
                "createProfile": ["name": "Display name", "newProfileID": "Fresh UUID",
                                  "value": "Optional installed app bundle ID. Omit for a manual profile.",
                                  "action": "Optional blank. By default the profile inherits All Applications."],
                "binding": [
                    "profileID": "Profile ID, or omit for All Applications.",
                    "model": "Optional; when supplied, d100h.",
                    "trigger": "A physical control name, gesture, combination, zone, transition, or virtualShuttle.",
                    "action": "A Dial action ID, or trigger for virtualShuttle.",
                    "value": "The edit value of the selected action. For virtualShuttle, use a listed activation value or inherit for a named profile.",
                    "repeats": "Optional for a repeatable physical button or noncenter Virtual Shuttle position.",
                    "note": "Optional mapping description for a physical control.",
                    "matchedShortcut": "Optional exact match returned by a shortcut lookup.",
                ],
            ],
            "example": try json(example),
        ]
    }

    static func json(_ value: some Encodable) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }
}
