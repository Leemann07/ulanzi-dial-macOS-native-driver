import Foundation

enum DialSettingsArchiveError: LocalizedError {
    case invalidFormat
    case unsupportedVersion(Int)
    case invalidProfiles
    case invalidMacros
    case profileMissing
    case fileTooLarge

    var errorDescription: String? {
        switch self {
        case .invalidFormat: String(localized: "Choose a valid Dial OSS settings file.")
        case .unsupportedVersion(let version):
            String(localized: "This version of Dial OSS cannot read settings file version \(version).")
        case .invalidProfiles: String(localized: "Profiles in the file have missing names or invalid identifiers.")
        case .invalidMacros: String(localized: "Macros in the file have missing names, invalid identifiers, or unsupported steps.")
        case .profileMissing: String(localized: "The selected profile is no longer available.")
        case .fileTooLarge: String(localized: "The settings file exceeds 4 MB.")
        }
    }
}

struct DialSettingsArchive: Codable {
    static let fileExtension = "dialoss"
    static let maximumFileBytes = 4 * 1024 * 1024

    enum Scope: Codable, Equatable {
        case allSettings
        case allApplications
        case profile(String)
    }

    struct ImportPlan {
        let mappings: DialMappings
        let importedProfileIDs: Set<String>
        let importedProfiles: [DialProfile]
        let importedMacroCount: Int
        let includesFallback: Bool
        var copiedProfiles = 0
        var copiedMacros = 0
        let clearedReferences: Int

        var hasImportableSettings: Bool {
            includesFallback || !importedProfileIDs.isEmpty || importedMacroCount > 0
        }
    }

    let version: Int
    let scope: Scope
    let mappings: DialMappings

    private init(scope: Scope, mappings: DialMappings) {
        if scope == .allApplications || Self.requiresVersionFour(mappings) {
            version = 4
        } else if Self.requiresVersionThree(mappings) {
            version = 3
        } else {
            version = Self.requiresVersionTwo(mappings) ? 2 : 1
        }
        self.scope = scope
        self.mappings = mappings
    }

    var includesFallback: Bool {
        switch scope {
        case .allSettings, .allApplications: true
        case .profile: false
        }
    }

    var title: String {
        switch scope {
        case .allSettings: String(localized: "All Settings")
        case .allApplications: DialMappings.defaultProfileDisplayName
        case .profile(let id): mappings.profile(withID: id)?.name ?? String(localized: "Application Profile")
        }
    }

    static func allSettings(_ mappings: DialMappings) -> Self {
        Self(scope: .allSettings, mappings: mappings)
    }

    static func currentProfile(_ id: String?, in mappings: DialMappings) throws -> Self {
        let scope: Scope = id.map(Scope.profile) ?? .allApplications
        if let id, mappings.profile(withID: id) == nil { throw DialSettingsArchiveError.profileMissing }

        // Snapshot effective mappings so a named profile works with another Mac’s All Applications settings.
        let export = reachableMappings(from: mappings, profileIDs: id.map { Set([$0]) } ?? [],
                                       includeFallback: id == nil, snapshotProfiles: true)
        return Self(scope: scope, mappings: export)
    }

    private static func reachableMappings(from mappings: DialMappings, profileIDs: Set<String>,
                                          includeFallback: Bool, snapshotProfiles: Bool) -> DialMappings {
        let fallback = includeFallback ? mappings.fallback : [:]
        let fallbackGestures = includeFallback ? mappings.fallbackGestures : nil
        let virtualShuttle = includeFallback ? mappings.virtualShuttle : nil
        let fallbackCombinations = includeFallback ? mappings.fallbackCombinations : nil
        let profilesByID = Dictionary(mappings.profiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let macrosByID = Dictionary((mappings.macros ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var pending = Array(fallback.values)
        pending.append(contentsOf: fallbackGestures?.configuredActions ?? [])
        pending.append(contentsOf: virtualShuttle?.bindings.values.map(\.action) ?? [])
        pending.append(contentsOf: fallbackCombinations?.values ?? [:].values)
        var profiles: [String: DialProfile] = [:]
        var macros: [String: DialMacro] = [:]

        func includeProfile(_ id: String) {
            guard profiles[id] == nil, var profile = profilesByID[id] else { return }
            if snapshotProfiles {
                var options: [D100HControl: MappingOptions] = [:]
                for control in D100HControl.allCases {
                    profile.overrides[control] = mappings.action(for: control, profileID: id)
                    let effective = mappings.options(for: control, profileID: id)
                    if effective != MappingOptions() { options[control] = effective }
                }
                profile.options = options.isEmpty ? nil : options
                profile.gestures = mappings.gestureSnapshot(profileID: id)
                profile.virtualShuttle = mappings.virtualShuttleSnapshot(profileID: id)
                profile.combinations = mappings.combinationSnapshot(profileID: id)
                profile.inheritsCombinations = profile.combinations == nil ? nil : false
            }
            profiles[id] = profile
            pending.append(contentsOf: profile.overrides.values)
            pending.append(contentsOf: profile.gestures?.configuredActions ?? [])
            pending.append(contentsOf: profile.virtualShuttle?.bindings.values.map(\.action) ?? [])
            pending.append(contentsOf: profile.combinations?.values ?? [:].values)
        }

        for id in profileIDs { includeProfile(id) }
        while let action = pending.popLast() {
            switch action {
            case .switchProfile(.profile(let id)):
                includeProfile(id)
            case .macro(let id?):
                guard macros[id] == nil, let macro = macrosByID[id] else { continue }
                macros[id] = macro
                for group in macro.groups { pending.append(contentsOf: group.map(\.action)) }
            default: break
            }
        }

        let referencedMacros = mappings.macros?.compactMap { macros[$0.id] } ?? []
        var result = DialMappings(fallback: fallback, profiles: mappings.profiles.compactMap { profiles[$0.id] },
                                  fallbackOptions: includeFallback ? mappings.fallbackOptions : nil,
                                  macros: referencedMacros.isEmpty ? nil : referencedMacros,
                                  defaultProfiles: mappings.defaultProfiles, fallbackGestures: fallbackGestures,
                                  virtualShuttle: virtualShuttle, fallbackCombinations: fallbackCombinations)
        result.pruneInvalidDefaultProfiles()
        return result
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumFileBytes else { throw DialSettingsArchiveError.fileTooLarge }
        guard let archive = try? JSONDecoder().decode(Self.self, from: data) else {
            throw DialSettingsArchiveError.invalidFormat
        }
        try archive.validate()
        return archive
    }

    func encode() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumFileBytes else { throw DialSettingsArchiveError.fileTooLarge }
        return data
    }

    func replacement() -> ImportPlan? {
        guard scope == .allSettings else { return nil }
        let (resolved, cleared) = Self.removingMissingReferences(from: mappings)
        let settings = Self.removingUnassignedCombinations(from: resolved, inheritingFrom: resolved)
        return ImportPlan(mappings: settings, importedProfileIDs: Set(settings.profiles.map(\.id)),
                          importedProfiles: settings.profiles,
                          importedMacroCount: settings.macros?.count ?? 0, includesFallback: true,
                          clearedReferences: cleared)
    }

    func merge(into current: DialMappings, includeFallback: Bool, selecting profileIDs: Set<String>? = nil) -> ImportPlan {
        let importFallback = includesFallback && includeFallback
        var included = profileIDs.map {
            Self.reachableMappings(from: mappings, profileIDs: $0, includeFallback: importFallback, snapshotProfiles: false)
        } ?? mappings
        if scope != .allSettings {
            // Scoped exports represent complete profiles. Older versions omitted empty trigger banks.
            let snapshot = included
            for index in included.profiles.indices {
                let id = included.profiles[index].id
                included.profiles[index].gestures = snapshot.gestureSnapshot(profileID: id, includeEmpty: true)
                included.profiles[index].virtualShuttle = snapshot.virtualShuttleSnapshot(profileID: id)
                    ?? VirtualShuttleProfile(trigger: .off, inheritsBindings: false)
                included.profiles[index].combinations = snapshot.combinationSnapshot(profileID: id)
                included.profiles[index].inheritsCombinations = false
            }
        }
        if !importFallback {
            included.fallback = [:]
            included.fallbackOptions = nil
            included.fallbackGestures = nil
            included.virtualShuttle = nil
            included.fallbackCombinations = nil
        }
        let (referenced, cleared) = Self.removingMissingReferences(from: included)
        let resolved = Self.removingUnassignedCombinations(
            from: referenced, inheritingFrom: importFallback && version >= 4 ? referenced : current
        )
        let currentReferences = Self.references(in: current)
        let reservedProfiles = Set(current.profiles.map(\.id)).union(currentReferences.profiles)
        let reservedMacros = Set(current.macros?.map(\.id) ?? []).union(currentReferences.macros)
        let profiles = Self.renamedIDs(resolved.profiles.map(\.id), reserving: reservedProfiles)
        let macros = Self.renamedIDs(resolved.macros?.map(\.id) ?? [], reserving: reservedMacros)

        var incoming = Self.transformingActions(in: resolved) { action in
            switch action {
            case .switchProfile(.profile(let id)):
                return .switchProfile(.profile(profiles[id] ?? id))
            case .macro(let id?):
                return .macro(macros[id] ?? id)
            default:
                return action
            }
        }
        for index in incoming.profiles.indices {
            if let renamed = profiles[incoming.profiles[index].id] {
                incoming.profiles[index].identifier = renamed
                incoming.profiles[index].name = String(localized: "\(incoming.profiles[index].name) (Imported)",
                                                       comment: "Name of a profile copied during import.")
            }
        }
        if var importedMacros = incoming.macros {
            for index in importedMacros.indices {
                if let renamed = macros[importedMacros[index].id] {
                    importedMacros[index].id = renamed
                    importedMacros[index].name = String(localized: "\(importedMacros[index].name) (Imported)",
                                                        comment: "Name of a macro copied during import.")
                }
            }
            incoming.macros = importedMacros
        }

        var merged = current
        merged.pruneInvalidDefaultProfiles()
        if importFallback {
            merged.fallback = incoming.fallback
            merged.fallbackOptions = incoming.fallbackOptions
            merged.fallbackGestures = incoming.fallbackGestures
            // Older backups could not represent a virtual shuttle configuration.
            if version >= 3 { merged.virtualShuttle = incoming.virtualShuttle }
            if version >= 4 { merged.fallbackCombinations = incoming.fallbackCombinations }
        }
        let localApplications = Set(current.profiles.compactMap { $0.application?.id.lowercased() })
        var defaults = merged.defaultProfiles ?? [:]
        for (bundleID, profileID) in resolved.defaultProfiles ?? [:] where !localApplications.contains(bundleID) {
            defaults[bundleID] = profiles[profileID] ?? profileID
        }
        merged.defaultProfiles = defaults.isEmpty ? nil : defaults
        merged.profiles.append(contentsOf: incoming.profiles)
        if let macros = incoming.macros, !macros.isEmpty { merged.macros = (merged.macros ?? []) + macros }
        return ImportPlan(mappings: merged, importedProfileIDs: Set(included.profiles.map(\.id)),
                          importedProfiles: incoming.profiles,
                          importedMacroCount: included.macros?.count ?? 0, includesFallback: importFallback,
                          copiedProfiles: profiles.count, copiedMacros: macros.count,
                          clearedReferences: cleared)
    }

    private func validate() throws {
        guard (1...4).contains(version) else { throw DialSettingsArchiveError.unsupportedVersion(version) }
        guard version >= 2 || !Self.requiresVersionTwo(mappings),
              version >= 3 || !Self.requiresVersionThree(mappings),
              version >= 4 || !Self.requiresVersionFour(mappings) else { throw DialSettingsArchiveError.invalidFormat }
        let profiles = mappings.profiles
        if case .profile(let id) = scope {
            guard mappings.fallback.isEmpty, mappings.fallbackOptions?.isEmpty != false,
                  mappings.fallbackGestures?.isEmpty != false, mappings.virtualShuttle == nil,
                  mappings.fallbackCombinations?.isEmpty != false,
                  profiles.contains(where: { $0.id == id }) else { throw DialSettingsArchiveError.invalidFormat }
        }
        guard Self.validGestures(mappings.fallbackGestures), profiles.allSatisfy({ Self.validGestures($0.gestures) }) else {
            throw DialSettingsArchiveError.invalidFormat
        }
        guard Self.validVirtualShuttle(mappings.virtualShuttle?.bindings),
              profiles.allSatisfy({ Self.validVirtualShuttle($0.virtualShuttle?.bindings) }) else {
            throw DialSettingsArchiveError.invalidFormat
        }
        guard Self.validCombinations(mappings.fallbackCombinations),
              profiles.allSatisfy({ Self.validCombinations($0.combinations) }) else { throw DialSettingsArchiveError.invalidFormat }
        guard Self.validNamesAndIdentifiers(profiles.map { ($0.name, $0.id) }) else {
            throw DialSettingsArchiveError.invalidProfiles
        }
        let macros = mappings.macros ?? []
        guard Self.validNamesAndIdentifiers(macros.map { ($0.name, $0.id) }), macros.allSatisfy({ macro in
            macro.groups.allSatisfy { $0.allSatisfy(\.isSupported) }
        }) else { throw DialSettingsArchiveError.invalidMacros }
    }

    private static func validGestures(_ mappings: ButtonGestureMappings?) -> Bool {
        mappings?.keys.allSatisfy(\.supportsHold) ?? true
    }

    private static func validVirtualShuttle(_ bindings: [VirtualShuttleControl: VirtualShuttleBinding]?) -> Bool {
        bindings?.keys.allSatisfy(\.isValid) ?? true
    }

    private static func validCombinations(_ actions: [ButtonCombination: DialAction]?) -> Bool {
        actions?.keys.allSatisfy(\.isValid) ?? true
    }

    private static func requiresVersionFour(_ mappings: DialMappings) -> Bool {
        mappings.fallbackCombinations != nil || mappings.profiles.contains { $0.combinations != nil || $0.inheritsCombinations != nil }
    }

    private static func requiresVersionThree(_ mappings: DialMappings) -> Bool {
        mappings.virtualShuttle != nil || mappings.profiles.contains { $0.virtualShuttle != nil }
    }

    private static func requiresVersionTwo(_ mappings: DialMappings) -> Bool {
        if mappings.fallbackGestures?.isEmpty == false || mappings.profiles.contains(where: {
            $0.gestures?.isEmpty == false || $0.inheritsGestures == false
        }) {
            return true
        }
        func isWebsite(_ action: DialAction) -> Bool { action.kind == .openWebsite }
        return mappings.fallback.values.contains(where: isWebsite)
            || mappings.profiles.contains { $0.overrides.values.contains(where: isWebsite) }
            || mappings.macros?.contains { macro in
                macro.groups.contains { group in group.contains { isWebsite($0.action) } }
            } == true
    }

    private static func validNamesAndIdentifiers(_ entries: [(String, String)]) -> Bool {
        var seen: Set<String> = []
        return entries.allSatisfy { name, id in
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert(id).inserted
        }
    }

    private static func removingMissingReferences(from mappings: DialMappings) -> (DialMappings, Int) {
        let profiles = Set(mappings.profiles.map(\.id))
        let macros = Set(mappings.macros?.map(\.id) ?? [])
        var cleared = 0
        var result = transformingActions(in: mappings) { action in
            switch action {
            case .switchProfile(.profile(let id)) where !profiles.contains(id):
                cleared += 1
                return .none
            case .macro(let id?) where !macros.contains(id):
                cleared += 1
                return .macro(nil)
            default:
                return action
            }
        }
        result.pruneInvalidDefaultProfiles()
        return (result, cleared)
    }

    private static func removingUnassignedCombinations(
        from mappings: DialMappings, inheritingFrom fallback: DialMappings
    ) -> DialMappings {
        var result = mappings
        let assignedFallback = fallback.fallbackCombinations?.filter { fallback.isActionAssigned($0.value) } ?? [:]
        let includedFallback = mappings.fallbackCombinations?.filter { mappings.isActionAssigned($0.value) } ?? [:]
        result.fallbackCombinations = includedFallback.isEmpty ? nil : includedFallback
        for index in result.profiles.indices {
            guard let combinations = mappings.profiles[index].combinations else { continue }
            let inherits = mappings.profiles[index].inheritsCombinations != false
            var assigned: [ButtonCombination: DialAction] = [:]
            for (combination, action) in combinations {
                if mappings.isActionAssigned(action) {
                    assigned[combination] = action
                } else if inherits && assignedFallback[combination] != nil {
                    assigned[combination] = DialAction.none
                }
            }
            result.profiles[index].combinations = assigned.isEmpty ? nil : assigned
        }
        return result
    }

    private static func transformingActions(in mappings: DialMappings, _ transform: (DialAction) -> DialAction) -> DialMappings {
        func virtualBindings(_ bindings: [VirtualShuttleControl: VirtualShuttleBinding]) -> [VirtualShuttleControl: VirtualShuttleBinding] {
            bindings.mapValues { binding in
                var binding = binding
                binding.action = transform(binding.action)
                return binding
            }
        }
        var result = mappings
        result.fallback = mappings.fallback.mapValues(transform)
        result.fallbackGestures = mappings.fallbackGestures?.mapValues { $0.mapValues(transform) }
        result.fallbackCombinations = mappings.fallbackCombinations?.mapValues(transform)
        if let virtualShuttle = mappings.virtualShuttle {
            result.virtualShuttle?.bindings = virtualBindings(virtualShuttle.bindings)
        }
        for index in result.profiles.indices {
            result.profiles[index].overrides = result.profiles[index].overrides.mapValues(transform)
            result.profiles[index].gestures = result.profiles[index].gestures?.mapValues { $0.mapValues(transform) }
            result.profiles[index].combinations = result.profiles[index].combinations?.mapValues(transform)
            if let virtualShuttle = mappings.profiles[index].virtualShuttle {
                result.profiles[index].virtualShuttle?.bindings = virtualBindings(virtualShuttle.bindings)
            }
        }
        if var macros = result.macros {
            for index in macros.indices {
                macros[index].groups = macros[index].groups.map { group in
                    group.map { step in
                        var step = step
                        step.action = transform(step.action)
                        return step
                    }
                }
            }
            result.macros = macros
        }
        return result
    }

    private static func references(in mappings: DialMappings) -> (profiles: Set<String>, macros: Set<String>) {
        var profiles: Set<String> = []
        var macros: Set<String> = []
        func inspect(_ action: DialAction) {
            switch action {
            case .switchProfile(.profile(let id)): profiles.insert(id)
            case .macro(let id?): macros.insert(id)
            default: break
            }
        }
        for action in mappings.fallback.values { inspect(action) }
        for action in mappings.fallbackGestures?.configuredActions ?? [] { inspect(action) }
        for action in mappings.fallbackCombinations?.values ?? [:].values { inspect(action) }
        for binding in mappings.virtualShuttle?.bindings.values ?? [:].values { inspect(binding.action) }
        for profile in mappings.profiles {
            for action in profile.overrides.values { inspect(action) }
            for action in profile.gestures?.configuredActions ?? [] { inspect(action) }
            for action in profile.combinations?.values ?? [:].values { inspect(action) }
            for binding in profile.virtualShuttle?.bindings.values ?? [:].values { inspect(binding.action) }
        }
        for macro in mappings.macros ?? [] {
            for group in macro.groups {
                for step in group { inspect(step.action) }
            }
        }
        return (profiles, macros)
    }

    private static func renamedIDs(_ incoming: [String], reserving existing: Set<String>) -> [String: String] {
        var used = existing.union(incoming)
        var renamed: [String: String] = [:]
        for id in incoming where existing.contains(id) {
            var newID = UUID().uuidString
            while !used.insert(newID).inserted { newID = UUID().uuidString }
            renamed[id] = newID
        }
        return renamed
    }
}
