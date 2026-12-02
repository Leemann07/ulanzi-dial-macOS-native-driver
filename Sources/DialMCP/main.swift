import Darwin
import Foundation

private struct InvalidSavedMappings: LocalizedError {
    var errorDescription: String? { "Could not read saved Dial OSS mappings." }
}

signal(SIGPIPE, SIG_IGN)
let tools = PresetTools.make {
    let saved = UserDefaults.standard.persistentDomain(forName: SharedDriverSettings.appIdentifier)
    guard let value = saved?[SharedDriverSettings.mappingsKey] else { return DialMappings() }
    guard let data = value as? Data, let mappings = try? JSONDecoder().decode(DialMappings.self, from: data) else {
        throw InvalidSavedMappings()
    }
    return mappings
}
let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
var server = MCPServer(tools: tools, serverVersion: version)
await server.run()
