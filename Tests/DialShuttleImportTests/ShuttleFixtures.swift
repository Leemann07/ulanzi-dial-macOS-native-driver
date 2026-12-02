import Foundation

private let shuttleFixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Fixtures/shuttle-oss.contourshuttle")

func readShuttleFixture() throws -> ShuttleSettingsBackup {
    try ShuttleSettingsBackup.read(shuttleFixture)
}

func artificialBackup(_ bindings: [String: Any], macros: [[String: Any]] = [],
                      model: ShuttleSettingsBackup.Model = .express) throws -> ShuttleSettingsBackup {
    let envelope: [String: Any] = ["version": 1, "mappings": ["defaults": [:], "macros": macros, "profiles": [[
        "id": "artificial", "name": "Synthetic Fixture", "targetBundleID": "", "devices": [model.rawValue: ["actions": bindings]],
    ]]]]
    return try ShuttleSettingsBackup.decode(JSONSerialization.data(withJSONObject: envelope))
}

func sourceProfile(_ id: String, action: [String: Any]?) -> [String: Any] {
    let actions = action.map { ["button-2": $0] } ?? [:]
    return ["id": id, "name": "Backup \(id)", "targetBundleID": "test.\(id)", "devices": ["express": ["actions": actions]]]
}
