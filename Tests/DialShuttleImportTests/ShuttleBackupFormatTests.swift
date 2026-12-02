import Foundation

func testUnsupportedShuttleBackupVersion() throws {
    let payload = Data(#"{"version":2,"mappings":{"defaults":{},"profiles":[]}}"#.utf8)
    do {
        _ = try ShuttleSettingsBackup.decode(payload)
        try fail("A new Shuttle backup version must be rejected explicitly")
    } catch ShuttleSettingsBackup.Failure.unsupportedVersion(2) {}
}

func testShuttleBackupSizeLimit() throws {
    let payload = Data(repeating: 0x20, count: ShuttleSettingsBackup.maximumFileBytes + 1)
    do {
        _ = try ShuttleSettingsBackup.decode(payload)
        try fail("Bound Shuttle backup size before parsing its data")
    } catch ShuttleSettingsBackup.Failure.fileTooLarge {}
}

func testRejectsDuplicateShuttleProfileIDs() throws {
    let profiles = [sourceProfile("Editing", action: nil), sourceProfile("editing", action: nil)]
    let payload = try JSONSerialization.data(withJSONObject: [
        "version": 1, "mappings": ["defaults": [:], "profiles": profiles],
    ])
    do {
        _ = try ShuttleSettingsBackup.decode(payload)
        try fail("Profile references ignore case, so IDs differing only by case must be rejected")
    } catch ShuttleSettingsBackup.Failure.invalidFile {}
}

func testProtectsOtherShuttleActionsFromMalformedFields() throws {
    let backup = try artificialBackup([
        "button-1": ["kind": "shortcut", "shortcut": ["keyCode": "invalid"]],
        "button-2": "invalid action",
        "button-3": ["kind": "typeText", "text": "Intact"],
    ])
    let actions = try unwrap(backup.profiles.first?.devices[.express]?.actions, "Decode the device containing malformed actions")
    try expectEqual(actions["button-1"]?.malformedFields, ["shortcut"], "Report the malformed action field")
    try expectEqual(actions["button-2"]?.kind, "", "Keep the malformed action recognizable for import review")
    try expectEqual(actions["button-3"]?.text, "Intact", "Preserve adjacent valid actions")
}
