import Foundation

@MainActor
func testMCPHandshake() async throws {
    var server = MCPServer(tools: tools(in: DialMappings()))
    let legacy = await server.response(to: """
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"Fixture","version":"1"}}}
        """)
    let negotiated = try payload(legacy)
    try expectEqual(negotiated["protocolVersion"] as? String, "2025-03-26", "Retain the requested supported MCP version")

    let discovery = await server.response(to: """
        {"jsonrpc":"2.0","id":2,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}
        """)
    let modern = try payload(discovery)
    try expectEqual(modern["resultType"] as? String, "complete", "Expose stateless MCP discovery")
    try expect((modern["supportedVersions"] as? [String])?.contains("2026-07-28") == true, "Advertise the modern protocol")

    let listed = try payload(await server.response(to: """
        {"jsonrpc":"2.0","id":3,"method":"tools/list"}
        """))
    let descriptors = try unwrap(listed["tools"] as? [[String: Any]], "Decode the list of MCP tools")
    try expect(descriptors.contains { $0["name"] as? String == "describe_preset_schema" }, "Expose the Dial preset schema")
    try expect(descriptors.allSatisfy { ($0["annotations"] as? [String: Bool])?["readOnlyHint"] == true },
               "Mark every MCP tool as read-only")
}

@MainActor
func testSchemaExample() async throws {
    let result = try await tool("describe_preset_schema", in: tools(in: DialMappings())).call([:])
    let example = try unwrap(result["example"] as? [String: Any], "Include a native schema example")
    let backup = try archive(in: example)
    let profile = try unwrap(backup.mappings.profiles.first, "Include the example profile")
    try expectEqual(profile.overrides[.topLeft], .shortcut(.defaultShortcut), "Use Dial native control and action identifiers")
    let combination = ButtonCombination(buttons: [.upperLeft], dial: .clockwise)
    try expect(profile.combinations?[combination] != nil, "Demonstrate a physical button and dial turn combination")
}

@MainActor
func testStartingPoints() async throws {
    let combination = ButtonCombination(buttons: [.upperLeft], dial: .clockwise)
    let action = DialAction.shortcut(.defaultShortcut)
    let source = DialMappings(fallback: [.topLeft: action], fallbackGestures: [.upperLeft: [.doublePress: action]],
                              virtualShuttle: VirtualShuttleSettings(trigger: .dialToggle), fallbackCombinations: [combination: action])
    let startingPoint = try tool("get_preset_starting_point", in: tools(in: source))
    let inheritedBackup = try archive(in: await startingPoint.call(["starting_point": "all_applications"]))
    let inherited = try unwrap(inheritedBackup.mappings.profiles.first, "Include a profile seeded from All Applications")
    try expectEqual(inherited.overrides[.topLeft], action, "Snapshot the inherited physical binding")
    try expectEqual(inherited.gestures?[.upperLeft]?[.doublePress], action, "Snapshot inherited gestures")
    try expectEqual(inherited.virtualShuttle?.trigger, .dialToggle, "Snapshot inherited Virtual Shuttle")
    try expectEqual(inherited.combinations?[combination], action, "Snapshot inherited combinations")

    let blankBackup = try archive(in: await startingPoint.call(["starting_point": "blank"]))
    let blank = try unwrap(blankBackup.mappings.profiles.first, "Include a blank profile")
    try expectEqual(blank.overrides[.topLeft], DialAction.none, "Mask All Applications physical actions")
    try expectEqual(blank.gestures?[.upperLeft]?[.doublePress], DialAction.none, "Mask All Applications gestures")
    try expectEqual(blank.virtualShuttle?.trigger, VirtualShuttleTrigger.off, "Disable inherited Virtual Shuttle")
    try expectEqual(blank.inheritsCombinations, false, "Keep a blank preset independent of existing combinations")
}

@MainActor
func testBackupTools() async throws {
    let profile = DialProfile(name: "Fixture", identifier: "fixture")
    let settings = DialMappings(profiles: [profile])
    let toolset = tools(in: settings)
    let incoming = try await tool("export_preset", in: toolset).call(["profile_id": "fixture"])
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dial-mcp-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("fixture.dialoss")
    try archive(in: incoming).encode().write(to: file)

    let validation = try await tool("validate_backup", in: toolset).call(["path": file.path])
    try expectEqual(validation["valid"] as? Bool, true, "Validate a native backup through the production codec")
    let preview = try await tool("preview_import", in: toolset).call(["path": file.path])
    try expectEqual(preview["copied_profiles"] as? Int, 1, "Describe the collision as a copied profile")
    try expectEqual(preview["includes_fallback"] as? Bool, false, "Leave All Applications out of profile imports")
    let profiles = try unwrap(preview["profiles"] as? [[String: String]], "List the profiles the import adds")
    try expect(profiles.count == 1 && profiles.first?["id"] != profile.id && profiles.first?["name"] == "Fixture (Imported)",
               "Show the resulting copy instead of the local profile whose identifier collided")
    let listed = try await tool("list_presets", in: toolset).call([:])
    try expectEqual((listed["profiles"] as? [[String: Any]])?.count, 1, "Leave the saved profile list untouched")
}

private func tools(in settings: DialMappings) -> [MCPTool] {
    PresetTools.make { settings }
}

private func tool(_ name: String, in tools: [MCPTool]) throws -> MCPTool {
    try unwrap(tools.first { $0.name == name }, "Find \(name) in the Dial MCP toolset")
}

private func payload(_ response: Any?) throws -> [String: Any] {
    let object = try unwrap(response as? [String: Any], "Read a JSON-RPC response")
    return try unwrap(object["result"] as? [String: Any], "Read the JSON-RPC result")
}

private func archive(in result: [String: Any]) throws -> DialSettingsArchive {
    let backup = try unwrap(result["backup"], "Read the native backup")
    return try DialSettingsArchive.decode(JSONSerialization.data(withJSONObject: backup))
}
