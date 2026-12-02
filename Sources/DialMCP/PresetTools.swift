import Darwin
import Foundation

enum PresetTools {
    private static let shortcutSourcesDescription = "Checks live application menus and bundled Help when available. documentation_urls lists references declared by the installed app."

    static func make(
        lookUpShortcuts: @escaping (String, String) async -> AppShortcutLookupResult = AppShortcutLookup.lookUp,
        searchShortcuts: @escaping (String, [String]) async -> AppShortcutSearchResult = AppShortcutLookup.discover,
        documentationURLs: @escaping (String) -> [URL] = AppShortcutDocumentation.referenceURLs,
        loadSettings: @escaping () throws -> DialMappings
    ) -> [MCPTool] {
        [
            MCPTool(
                name: "describe_preset_schema",
                description: "Describe native Dial OSS backups and live edit proposals, including D100H buttons, dial turns, gestures, combinations, Virtual Shuttle positions and transitions.",
                inputSchema: objectSchema()
            ) { arguments in
                guard arguments.isEmpty else { throw PresetToolError.unexpectedArguments }
                return [
                    "file_format": PresetFileSchema.fileFormat,
                    "models": ["d100h": ["name": "Ulanzi D100H"]],
                    "controls": PresetFileSchema.controls,
                    "combinations": PresetFileSchema.combinations,
                    "actions": try PresetActionSchema.actions(),
                    "example": try PresetFileSchema.example(),
                    "edit_proposal": try PresetFileSchema.editProposal(),
                ]
            },
            MCPTool(
                name: "get_preset_starting_point",
                description: "Get a portable starter profile. Ask the user to choose blank or copy All Applications if they have not specified a starting point.",
                inputSchema: [
                    "type": "object", "additionalProperties": false,
                    "properties": ["starting_point": ["type": "string", "enum": StartingPoint.allCases.map(\.rawValue)]],
                    "required": ["starting_point"],
                ]
            ) { arguments in
                try presetStartingPoint(arguments, loadSettings: loadSettings)
            },
            MCPTool(
                name: "list_presets",
                description: "List saved Dial OSS application and manual profiles, including their stable IDs and automatic defaults.",
                inputSchema: objectSchema()
            ) { arguments in
                guard arguments.isEmpty else { throw PresetToolError.unexpectedArguments }
                let settings = try loadSettings()
                return ["profiles": settings.profiles.map { profile in
                    var value: [String: Any] = ["id": profile.id, "name": profile.name, "model": "d100h"]
                    if let application = profile.application {
                        value["bundle_id"] = application.id
                        value["automatic_default"] = settings.automaticProfile(for: application.id) == profile.id
                    }
                    return value
                }]
            },
            MCPTool(
                name: "lookup_app_shortcuts",
                description: "Find macOS shortcuts for a named application command using a saved profile ID or app bundle ID. \(shortcutSourcesDescription)",
                inputSchema: shortcutSchema(field: "query", schema: [
                    "type": "string", "minLength": 1, "maxLength": 200,
                    "description": "A command such as Split Layer or Edit > Duplicate.",
                ])
            ) { arguments in
                guard arguments.count == 2,
                      let query = (arguments["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      AppShortcutLookup.isValidQuery(query) else { throw PresetToolError.invalidShortcutLookup }
                let bundleID = try shortcutBundleID(arguments, loadSettings: loadSettings)
                let result = await lookUpShortcuts(bundleID, query)
                var value: [String: Any] = [
                    "bundle_id": result.bundleID, "query": result.query, "matches": try json(result.matches),
                    "documentation_urls": documentationURLs(bundleID).map(\.absoluteString),
                ]
                value["live_menu_status"] = result.liveMenuStatus
                return value
            },
            MCPTool(
                name: "search_app_shortcuts",
                description: "Search for sourced application shortcuts by workflow keywords. \(shortcutSourcesDescription)",
                inputSchema: shortcutSchema(field: "terms", schema: [
                    "type": "array", "minItems": 1, "maxItems": 8,
                    "items": ["type": "string", "minLength": 1, "maxLength": 200],
                ])
            ) { arguments in
                guard arguments.count == 2, let terms = arguments["terms"] as? [String],
                      (1...8).contains(terms.count), terms.allSatisfy(AppShortcutLookup.isValidQuery)
                else { throw PresetToolError.invalidShortcutSearch }
                let bundleID = try shortcutBundleID(arguments, loadSettings: loadSettings)
                let result = await searchShortcuts(bundleID, terms)
                var value: [String: Any] = [
                    "bundle_id": result.bundleID, "terms": result.terms, "matches": try json(result.matches),
                    "documentation_urls": documentationURLs(bundleID).map(\.absoluteString),
                ]
                value["live_menu_status"] = result.liveMenuStatus
                return value
            },
            MCPTool(
                name: "export_preset",
                description: "Return a Dial OSS .dialoss profile backup including linked profiles and macros.",
                inputSchema: objectSchema("profile_id", description: "Profile ID from list_presets.")
            ) { arguments in
                let id = try requiredString("profile_id", in: arguments)
                let settings = try loadSettings()
                guard settings.profile(withID: id) != nil else { throw PresetToolError.unknownProfile(id) }
                let archive = try DialSettingsArchive.currentProfile(id, in: settings)
                return ["backup": try archiveJSON(archive)]
            },
            MCPTool(
                name: "validate_backup",
                description: "Validate a native .dialoss backup with the Dial OSS settings codec.",
                inputSchema: objectSchema("path", description: "Absolute path to a local .dialoss file.")
            ) { arguments in
                let path = try requiredString("path", in: arguments)
                let url = try backupURL(path)
                guard url.pathExtension.lowercased() == DialSettingsArchive.fileExtension else {
                    throw PresetToolError.nativeBackupRequired
                }
                let archive = try DialSettingsArchive.decode(readBackup(url))
                return [
                    "valid": true, "version": archive.version, "includes_fallback": archive.includesFallback,
                    "profile_count": archive.mappings.profiles.count, "macro_count": archive.mappings.macros?.count ?? 0,
                ]
            },
            MCPTool(
                name: "preview_import",
                description: "Preview merging a local Dial OSS or Shuttle OSS backup into saved mappings. Choose the source model for a multi-model Shuttle backup.",
                inputSchema: [
                    "type": "object", "required": ["path"], "additionalProperties": false,
                    "properties": [
                        "path": ["type": "string", "minLength": 1, "description": "Absolute path to a .dialoss or .contourshuttle backup."],
                        "model": ["type": "string", "enum": ShuttleSettingsBackup.Model.allCases.map(\.rawValue),
                                  "description": "Source device model for a Shuttle OSS backup."],
                    ],
                ]
            ) { arguments in
                guard Set(arguments.keys).isSubset(of: ["path", "model"]),
                      let path = arguments["path"] as? String, !path.isEmpty else {
                    throw PresetToolError.requiredString("path")
                }
                return try previewImport(path, model: arguments["model"], current: loadSettings())
            },
        ]
    }

    private enum StartingPoint: String, CaseIterable {
        case blank
        case allApplications = "all_applications"
    }

    private static func presetStartingPoint(
        _ arguments: [String: Any], loadSettings: () throws -> DialMappings
    ) throws -> [String: Any] {
        guard arguments.count == 1, let value = arguments["starting_point"] as? String,
              let point = StartingPoint(rawValue: value) else { throw PresetToolError.invalidStartingPoint }

        var mappings = try point == .blank ? DialMappings(fallback: [:]) : loadSettings()
        if point == .blank {
            let emptyGestures = Dictionary(uniqueKeysWithValues: ButtonGesture.allCases.map { ($0, DialAction.none) })
            mappings.fallbackGestures = Dictionary(uniqueKeysWithValues:
                D100HControl.allCases.filter(\.supportsHold).map { ($0, emptyGestures) })
            mappings.virtualShuttle = VirtualShuttleSettings()
        }
        let id = UUID().uuidString
        mappings.profiles.insert(DialProfile(name: String(localized: "New Profile"), identifier: id,
                                            inheritsCombinations: false), at: 0)
        if point == .allApplications {
            let combinations = mappings.effectiveCombinations(profileID: nil)
            mappings.profiles[0].combinations = combinations
        }
        let archive = try DialSettingsArchive.currentProfile(id, in: mappings)
        return ["starting_point": point.rawValue, "profile_id": id, "backup": try archiveJSON(archive)]
    }

    private static func shortcutSchema(field: String, schema: [String: Any]) -> [String: Any] {
        [
            "type": "object", "additionalProperties": false,
            "properties": [
                field: schema,
                "profile_id": ["type": "string", "minLength": 1, "description": "Profile ID from list_presets."],
                "bundle_id": ["type": "string", "minLength": 1, "maxLength": 255, "description": "macOS app bundle ID."],
            ],
            "required": [field],
            "oneOf": [["required": ["profile_id"]], ["required": ["bundle_id"]]],
        ]
    }

    private static func shortcutBundleID(
        _ arguments: [String: Any], loadSettings: () throws -> DialMappings
    ) throws -> String {
        let bundleID: String
        if let profileID = arguments["profile_id"] as? String, !profileID.isEmpty {
            guard let profile = try loadSettings().profile(withID: profileID) else {
                throw PresetToolError.unknownProfile(profileID)
            }
            guard let application = profile.application else { throw PresetToolError.invalidShortcutTarget }
            bundleID = application.id
        } else if let id = arguments["bundle_id"] as? String {
            bundleID = id
        } else {
            throw PresetToolError.invalidShortcutTarget
        }
        guard AppShortcutLookup.isValidBundleID(bundleID) else { throw PresetToolError.invalidShortcutTarget }
        return bundleID
    }

    private static func objectSchema(_ field: String? = nil, description: String = "") -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "additionalProperties": false, "properties": [String: Any]()]
        if let field {
            schema["properties"] = [field: ["type": "string", "description": description, "minLength": 1]]
            schema["required"] = [field]
        }
        return schema
    }

    private static func requiredString(_ field: String, in arguments: [String: Any]) throws -> String {
        guard arguments.count == 1, let value = arguments[field] as? String, !value.isEmpty else {
            throw PresetToolError.requiredString(field)
        }
        return value
    }

    private static func backupURL(_ path: String) throws -> URL {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw PresetToolError.invalidPath }
        return URL(fileURLWithPath: path)
    }

    private static func readBackup(_ url: URL) throws -> Data {
        // Opening nonblocking allows named pipes to be rejected without waiting for a writer.
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw PresetToolError.unreadableFile }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            throw PresetToolError.unreadableFile
        }
        let limit = DialSettingsArchive.maximumFileBytes
        guard info.st_size <= limit else { throw DialSettingsArchiveError.fileTooLarge }
        let data = try file.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw DialSettingsArchiveError.fileTooLarge }
        return data
    }

    private static func previewImport(_ path: String, model: Any?, current: DialMappings) throws -> [String: Any] {
        let url = try backupURL(path)
        let format = url.pathExtension.lowercased()
        let plan: DialSettingsArchive.ImportPlan
        var details: [String: Any] = ["format": format]
        switch format {
        case DialSettingsArchive.fileExtension:
            guard model == nil else { throw PresetToolError.unexpectedModel }
            let archive = try DialSettingsArchive.decode(readBackup(url))
            plan = archive.merge(into: current, includeFallback: true)
        case ShuttleSettingsBackup.fileExtension:
            let backup = try ShuttleSettingsBackup.decode(readBackup(url))
            let available = backup.models
            let selected: ShuttleSettingsBackup.Model
            if let name = model as? String, let specified = ShuttleSettingsBackup.Model(rawValue: name),
               available.contains(specified) {
                selected = specified
            } else if model == nil, available.count == 1, let only = available.first {
                selected = only
            } else {
                throw PresetToolError.invalidShuttleModel(available.map(\.rawValue))
            }
            let preview = ShuttleSettingsImport(backup: backup, model: selected, includeDefaults: true,
                                               defaultShuttleTrigger: current.effectiveVirtualShuttle(profileID: nil).trigger)
            plan = ShuttleSettingsImport.merge(preview.mappings, into: current, includeFallback: preview.includesFallback)
            details["source_model"] = selected.rawValue
            details["omitted_count"] = preview.previews.reduce(0) { sum, profile in
                sum + profile.issues.filter { $0.kind == .skipped }.count
            }
        default:
            throw PresetToolError.unsupportedBackupFormat
        }

        details["includes_fallback"] = plan.includesFallback
        details["profile_count"] = plan.importedProfileIDs.count
        details["macro_count"] = plan.importedMacroCount
        details["copied_profiles"] = plan.copiedProfiles
        details["copied_macros"] = plan.copiedMacros
        details["cleared_references"] = plan.clearedReferences
        details["profiles"] = plan.importedProfiles.map { profile in
            var result = ["id": profile.id, "name": profile.name]
            result["bundle_id"] = profile.application?.id
            return result
        }
        return details
    }

    private static func archiveJSON(_ archive: DialSettingsArchive) throws -> Any {
        try JSONSerialization.jsonObject(with: archive.encode())
    }

    private static func json(_ value: some Encodable) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }
}

private enum PresetToolError: LocalizedError {
    case unexpectedArguments
    case requiredString(String)
    case unknownProfile(String)
    case invalidPath
    case unreadableFile
    case nativeBackupRequired
    case unsupportedBackupFormat
    case invalidShortcutLookup
    case invalidShortcutSearch
    case invalidShortcutTarget
    case invalidStartingPoint
    case unexpectedModel
    case invalidShuttleModel([String])

    var errorDescription: String? {
        switch self {
        case .unexpectedArguments: "This tool does not take arguments."
        case .requiredString(let name): "Supply a nonempty \(name) string."
        case .unknownProfile(let id): "No saved preset has the profile ID \(id)."
        case .invalidPath: "Supply an absolute path to a local backup file."
        case .unreadableFile: "The backup path must refer to a readable regular file."
        case .nativeBackupRequired: "Supply a native .dialoss backup."
        case .unsupportedBackupFormat: "Supply a .dialoss or Shuttle OSS .contourshuttle backup."
        case .invalidShortcutLookup: "Supply a command query and either profile_id or bundle_id."
        case .invalidShortcutSearch: "Supply one to eight shortcut search terms and either profile_id or bundle_id."
        case .invalidShortcutTarget: "Supply either an app-bound profile_id or a valid macOS bundle_id."
        case .invalidStartingPoint: "Supply starting_point as blank or all_applications."
        case .unexpectedModel: "Specify a source model only for Shuttle OSS backups."
        case .invalidShuttleModel(let models):
            models.isEmpty ? "The Shuttle OSS backup contains no supported model."
                : "Choose a source model from this backup: \(models.joined(separator: ", "))."
        }
    }
}
