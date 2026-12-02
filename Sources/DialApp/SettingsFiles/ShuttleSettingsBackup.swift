import Foundation

/// Reads the version 1 JSON backup exported by Shuttle OSS.
struct ShuttleSettingsBackup {
    static let fileExtension = "contourshuttle"
    static let maximumFileBytes = DialSettingsArchive.maximumFileBytes

    enum Model: String, CaseIterable, Identifiable {
        case express, proV1, proV2

        var id: Self { self }

        var name: String {
            switch self {
            case .express: "ShuttleXpress"
            case .proV1: "ShuttlePRO v1"
            case .proV2: "ShuttlePRO v2"
            }
        }

        var buttonCount: Int {
            switch self {
            case .express: 5
            case .proV1: 13
            case .proV2: 15
            }
        }
    }

    struct Profile: Identifiable {
        let id: String
        let name: String
        let devices: [Model: Device]
        let targetBundleID: String?
        let isAutomaticDefault: Bool?

        // The original backup used the application bundle identifier as the profile identifier.
        var bundleID: String { targetBundleID ?? id }
    }

    struct Macro: Decodable, Identifiable {
        let id: String
        let name: String
        let groups: [[Step]]
    }

    struct Step: Decodable {
        let action: Action
        let delayMilliseconds: Int?

        private enum CodingKeys: String, CodingKey { case action, delayMilliseconds }

        init(from decoder: Decoder) throws {
            let fields = try? decoder.container(keyedBy: CodingKeys.self)
            let delay: Int?
            do {
                delay = try fields?.decodeIfPresent(Int.self, forKey: .delayMilliseconds)
            } catch {
                action = .malformed
                delayMilliseconds = nil
                return
            }
            action = (try fields?.decodeIfPresent(Action.self, forKey: .action)) ?? .malformed
            delayMilliseconds = delay
        }
    }

    struct KeyShortcut: Decodable {
        let keyCode: UInt16
        let modifiers: UInt64
        let keyLabel: String?

        private enum CodingKeys: String, CodingKey { case keyCode, modifiers, keyLabel }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            keyCode = try fields.decode(UInt16.self, forKey: .keyCode)
            modifiers = try fields.decodeIfPresent(UInt64.self, forKey: .modifiers) ?? 0
            keyLabel = try fields.decodeIfPresent(String.self, forKey: .keyLabel)
        }
    }

    struct Action: Decodable {
        let kind: String
        let shortcut: KeyShortcut?
        let scrollDirection: String
        let scrollLines: Int
        let repeatsWhileHeld: Bool
        let note: String?
        let repeatIntervalMilliseconds: Int?
        let smoothShuttleScroll: Bool?
        let legacyRepeatCount: Int?
        let legacyRepeatDelay: Int?
        let legacyStartDelay: Int?
        let applicationPath: String?
        let mouseAction: String?
        let systemAction: String?
        let text: String?
        let modifierFlags: UInt64?
        let profileTarget: String?
        let profileSwitchDirection: Int?
        let macroID: String?
        let websiteAddress: String?
        let malformedFields: [String]

        fileprivate static let malformed = Self(nil)

        private enum CodingKeys: String, CodingKey {
            case kind, shortcut, scrollDirection, scrollLines, repeatsWhileHeld, note, repeatIntervalMilliseconds
            case smoothShuttleScroll, legacyRepeatCount, legacyRepeatDelay, legacyStartDelay, applicationPath
            case mouseAction, systemAction, text, modifierFlags, profileTarget, profileSwitchDirection, macroID
            case websiteAddress
        }

        init(from decoder: Decoder) throws {
            self.init(try? decoder.container(keyedBy: CodingKeys.self))
        }

        private init(_ fields: KeyedDecodingContainer<CodingKeys>?) {
            var invalid: [String] = []
            func value<Value: Decodable>(_ type: Value.Type, _ field: CodingKeys) -> Value? {
                do {
                    return try fields?.decodeIfPresent(type, forKey: field)
                } catch {
                    invalid.append(field.rawValue)
                    return nil
                }
            }

            // Preserve unknown action names for the importer's per-binding diagnostics.
            kind = value(String.self, .kind) ?? ""
            shortcut = value(KeyShortcut.self, .shortcut)
            scrollDirection = value(String.self, .scrollDirection) ?? "down"
            scrollLines = value(Int.self, .scrollLines) ?? 3
            repeatsWhileHeld = value(Bool.self, .repeatsWhileHeld) ?? true
            note = value(String.self, .note)
            repeatIntervalMilliseconds = value(Int.self, .repeatIntervalMilliseconds)
            smoothShuttleScroll = value(Bool.self, .smoothShuttleScroll)
            legacyRepeatCount = value(Int.self, .legacyRepeatCount)
            legacyRepeatDelay = value(Int.self, .legacyRepeatDelay)
            legacyStartDelay = value(Int.self, .legacyStartDelay)
            applicationPath = value(String.self, .applicationPath)
            mouseAction = value(String.self, .mouseAction)
            systemAction = value(String.self, .systemAction)
            text = value(String.self, .text)
            modifierFlags = value(UInt64.self, .modifierFlags)
            profileTarget = value(String.self, .profileTarget)
            profileSwitchDirection = value(Int.self, .profileSwitchDirection)
            macroID = value(String.self, .macroID)
            websiteAddress = value(String.self, .websiteAddress)
            malformedFields = invalid
        }
    }

    struct Device: Decodable {
        let actions: [String: Action]
        let combinations: [String: Action]?
        let inheritsCombinations: Bool?

        func effectiveCombinations(inheriting defaults: Device?) -> [String: Action] {
            let local = combinations ?? [:]
            guard inheritsCombinations != false, let fallback = defaults?.combinations else { return local }
            return fallback.merging(local) { _, action in action }
        }
    }

    let defaults: [Model: Device]
    let profiles: [Profile]
    let macros: [Macro]

    var models: [Model] {
        Model.allCases.filter { model in
            defaults[model] != nil || profiles.contains { $0.devices[model] != nil }
        }
    }

    static func read(_ url: URL) throws -> Self {
        guard url.isFileURL else { throw Failure.invalidFile }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw Failure.invalidFile }
        guard (values.fileSize ?? 0) <= maximumFileBytes else { throw Failure.fileTooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumFileBytes + 1) ?? Data()
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumFileBytes else { throw Failure.fileTooLarge }
        let mappings: EncodedMappings
        do {
            mappings = try JSONDecoder().decode(BackupEnvelope.self, from: data).mappings
        } catch let error as Failure {
            throw error
        } catch {
            throw Failure.invalidFile
        }
        let profiles = mappings.profiles.map { source in
            Profile(id: source.id, name: source.name, devices: bindings(source.devices),
                    targetBundleID: source.targetBundleID, isAutomaticDefault: source.isAutomaticDefault)
        }
        let macros = mappings.macros ?? []
        guard validNamesAndIDs(profiles.map { ($0.id.lowercased(), $0.name) }),
              validNamesAndIDs(macros.map { ($0.id, $0.name) }) else { throw Failure.invalidFile }
        return Self(defaults: bindings(mappings.defaults), profiles: profiles, macros: macros)
    }

    private static func bindings(_ values: [String: Device]) -> [Model: Device] {
        Dictionary(uniqueKeysWithValues: Model.allCases.compactMap { model in
            values[model.rawValue].map { (model, $0) }
        })
    }

    private static func validNamesAndIDs(_ entries: [(id: String, name: String)]) -> Bool {
        var ids: Set<String> = []
        return entries.allSatisfy {
            !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && ids.insert($0.id).inserted
        }
    }

    private struct BackupEnvelope: Decodable {
        let mappings: EncodedMappings

        private enum CodingKeys: String, CodingKey { case version, mappings }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let version = try fields.decode(Int.self, forKey: .version)
            guard version == 1 else { throw Failure.unsupportedVersion(version) }
            mappings = try fields.decode(EncodedMappings.self, forKey: .mappings)
        }
    }

    private struct EncodedMappings: Decodable {
        let defaults: [String: Device]
        let profiles: [EncodedProfile]
        let macros: [Macro]?
    }

    private struct EncodedProfile: Decodable {
        let id: String
        let name: String
        let devices: [String: Device]
        let targetBundleID: String?
        let isAutomaticDefault: Bool?
    }

    enum Failure: LocalizedError {
        case invalidFile
        case unsupportedVersion(Int)
        case fileTooLarge

        var errorDescription: String? {
            switch self {
            case .invalidFile: String(localized: "Choose a valid Shuttle OSS backup (.contourshuttle).")
            case .unsupportedVersion(let version): String(localized: "This version of Dial OSS cannot read Shuttle OSS backup version \(version).")
            case .fileTooLarge: String(localized: "The Shuttle OSS backup exceeds 4 MB.")
            }
        }
    }
}
