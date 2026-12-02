func testMappingFallbackAndReset() throws {
    let profile = DialProfile(application: nil, name: "Editing", identifier: "editing")
    let hold = MappingOptions(note: "Timeline", repeatMode: .hold)
    var mappings = DialMappings(fallback: [.topLeft: .shortcutDraft(.command)], profiles: [profile],
                                fallbackOptions: [.topLeft: hold])

    try expectEqual(mappings.action(for: .topLeft, profileID: profile.id), .shortcutDraft(.command), "Inherit the fallback action")
    try expectEqual(mappings.options(for: .topLeft, profileID: profile.id), hold, "Inherit the fallback repeat and note")
    mappings.setAction(.shortcutDraft(.option), for: .topLeft, profileID: profile.id)
    try expectEqual(mappings.options(for: .topLeft, profileID: profile.id), hold, "Editing the same action kind preserves options")

    mappings.setAction(.text("Frame"), for: .topLeft, profileID: profile.id)
    try expectEqual(mappings.options(for: .topLeft, profileID: profile.id), MappingOptions(note: "Timeline"),
                    "Changing action kind preserves the note and resets repeat mode")
    mappings.setAction(.none, for: .topLeft, profileID: profile.id)
    try expectEqual(mappings.action(for: .topLeft, profileID: profile.id), .none, "An explicit unassigned override blocks fallback")
    mappings.reset(.topLeft, profileID: profile.id)
    try expectEqual(mappings.action(for: .topLeft, profileID: profile.id), .shortcutDraft(.command), "Reset restores the inherited action")
    try expectEqual(mappings.options(for: .topLeft, profileID: profile.id), hold, "Reset restores the inherited options")
}
