import AppKit

enum PresetEditTransactionError: LocalizedError {
    case unsupportedVersion, malformedOperation, emptyProposal, unavailableProposal, changedMappings, unableToSave
    case missingProfile(String), duplicateName(String), invalidBinding(String)
    case unavailableTransferSource(String), incompatibleTransfer(String), reservedTransferControl(String), noStagedBinding(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedVersion: String(localized: "This preset edit proposal version is unsupported.")
        case .malformedOperation: String(localized: "A preset edit has missing or incompatible fields.")
        case .emptyProposal: String(localized: "The proposal contains no changes to apply.")
        case .unavailableProposal: String(localized: "This preset edit is no longer staged. Prepare it again.")
        case .changedMappings: String(localized: "Mappings have changed. Review a new proposal before applying the edit.")
        case .unableToSave: String(localized: "Dial OSS couldn’t save the preset edit.")
        case .missingProfile(let id): String(localized: "The preset \(id) is unavailable.")
        case .duplicateName(let name): String(localized: "A preset named \(name) already exists.")
        case .invalidBinding(let trigger): String(localized: "The proposed binding for \(trigger) is invalid.")
        case .unavailableTransferSource(let control): String(localized: "\(control) has no assigned action. Which mapping should I transfer?")
        case .incompatibleTransfer(let control): String(localized: "\(control) cannot use that action or its repeat settings. Which control should receive it?")
        case .reservedTransferControl(let control): String(localized: "Virtual Shuttle uses \(control). Which control should I use instead?")
        case .noStagedBinding(let control): String(localized: "The draft has no change to restore for \(control). Which mapping should I move?")
        }
    }
}

struct PhysicalBindingTransfer {
    enum Kind: String, Codable { case copy, move, swap }

    let kind: Kind
    let profileID: String?
    let source: D100HControl
    let destination: D100HControl
    var restoresSource = false

    static func validate(_ transfers: [Self], in settings: DialMappings, revising prior: PreparedPresetEdit? = nil) throws {
        _ = try PreparedPresetEdit.transferWrites(transfers, from: settings, revising: prior)
    }
}

extension DialIntelligencePlan {
    var proposedChanges: (proposal: PresetEditProposal, transfers: [PhysicalBindingTransfer])? {
        switch self {
        case .proposal(let proposal): (proposal, [])
        case .transfer(let proposal, let transfers): (proposal, transfers)
        case .reply: nil
        }
    }
}

struct PreparedPresetEdit {
    private enum ChangeKey: Equatable {
        case creation(String)
        case name(String)
        case binding(String?, PresetEditTarget)
    }

    private struct Change {
        let key: ChangeKey
        var operation: PresetEditOperation
        var row: PresetEditReview.Row
    }

    fileprivate struct PhysicalBindingWrite {
        enum Value {
            case binding(DialAction, MappingOptions, copiedFrom: D100HControl?)
            case restore
        }

        let profileID: String?
        let control: D100HControl
        let value: Value
    }

    struct TurnDelta: Encodable {
        let profileID: String?
        let profile: String
        let target: String
        let before: String
        let after: String
        let optionsChanged: Bool
    }

    let review: PresetEditReview
    let before: DialMappings
    let after: DialMappings
    private let baseline: DialMappings
    private let changes: [Change]
    let turnDelta: [TurnDelta]

    var createdProfileID: String? {
        changes.lazy.compactMap { change -> String? in
            if case .creation(let id) = change.key { return id }
            return nil
        }.first
    }

    var operations: [PresetEditOperation] { changes.map(\.operation) }

    init(_ proposal: PresetEditProposal, current: DialMappings, verifiedShortcuts: Bool = false,
         revising prior: PreparedPresetEdit? = nil, physicalTransfers: [PhysicalBindingTransfer] = [],
         allowReversion: Bool = false) throws {
        guard proposal.version == PresetEditProposal.currentVersion else { throw PresetEditTransactionError.unsupportedVersion }
        guard proposal.operations.count <= 120 else { throw PresetEditTransactionError.malformedOperation }
        guard prior == nil || prior?.before == current else { throw PresetEditTransactionError.changedMappings }
        before = current
        let snapshot = prior?.after ?? current
        let writes = try Self.transferWrites(physicalTransfers, from: snapshot, revising: prior)
        guard proposal.operations.count + writes.count <= 120 else { throw PresetEditTransactionError.malformedOperation }
        var settings = snapshot
        var baseline = prior?.baseline ?? current
        var changes = prior?.changes ?? []
        var changedTargets: [String?: Set<PresetEditTarget>] = [:]
        var renamedProfiles: Set<String> = []

        func record(_ key: ChangeKey, operation: PresetEditOperation, row: PresetEditReview.Row) {
            let change = Change(key: key, operation: operation, row: row)
            if let index = changes.firstIndex(where: { $0.key == key }) {
                changes[index] = change
            } else {
                changes.append(change)
            }
        }

        for operation in proposal.operations {
            guard operation.model == nil || operation.model == "d100h" else {
                throw PresetEditTransactionError.malformedOperation
            }
            let profile = try operation.profileID.map { id in
                guard let profile = settings.profile(withID: id) else { throw PresetEditTransactionError.missingProfile(id) }
                return profile
            }
            let profileName = profile?.name ?? DialMappings.defaultProfileDisplayName
            switch operation.kind {
            case .createProfile, .duplicateProfile:
                guard let name = try Self.newName(operation.name, in: settings),
                      let id = operation.newProfileID?.uuidString, settings.profile(withID: id) == nil,
                      operation.trigger == nil, operation.repeats == nil, operation.note == nil,
                      operation.matchedShortcut == nil else { throw PresetEditTransactionError.malformedOperation }
                let newProfile: DialProfile
                let title: String
                let startingPoint: String
                if operation.kind == .duplicateProfile {
                    guard operation.value == nil, operation.action == nil else { throw PresetEditTransactionError.malformedOperation }
                    newProfile = settings.detachedProfile(copying: profile?.id, name: name, id: id)
                    title = String(localized: "Duplicate Profile")
                    startingPoint = profileName
                } else {
                    guard profile == nil, operation.action == nil || operation.action == "blank" else {
                        throw PresetEditTransactionError.malformedOperation
                    }
                    let application = try operation.value.map { try Self.application(for: $0) }
                    let blank = operation.action == "blank"
                    newProfile = Self.newProfile(name: name, id: id, application: application, blank: blank)
                    title = String(localized: "Add Profile")
                    startingPoint = blank ? String(localized: "Blank profile") : DialMappings.defaultProfileDisplayName
                }
                settings.profiles.append(newProfile)
                baseline.profiles.append(newProfile)
                let target = newProfile.application?.name ?? String(localized: "Manual Profile")
                record(.creation(id), operation: operation,
                       row: .init(profileID: id, profileName: name, title: title, before: startingPoint, after: target))
            case .renameProfile:
                guard let profile, let index = settings.profiles.firstIndex(where: { $0.id == profile.id }),
                      operation.newProfileID == nil, operation.trigger == nil, operation.action == nil,
                      operation.value == nil, operation.repeats == nil, operation.note == nil, operation.matchedShortcut == nil,
                      renamedProfiles.insert(profile.id).inserted,
                      let name = try Self.newName(operation.name, excluding: profile.id, in: settings)
                else { throw PresetEditTransactionError.malformedOperation }
                if name == profile.name { continue }
                settings.profiles[index].name = name
                let key = ChangeKey.name(profile.id)
                let originalName = baseline.profile(withID: profile.id)?.name ?? profile.name
                if name == originalName {
                    changes.removeAll { $0.key == key }
                } else {
                    record(key, operation: operation,
                           row: .init(profileID: profile.id, profileName: originalName, title: String(localized: "Rename Profile"),
                                      before: originalName, after: name))
                }
            case .binding:
                guard operation.newProfileID == nil, operation.name == nil,
                      let identifier = operation.trigger, identifier.utf8.count <= 120, let target = PresetEditTarget(identifier),
                      changedTargets[profile?.id, default: []].insert(target).inserted,
                      operation.matchedShortcut == nil || (verifiedShortcuts && operation.action == "shortcut")
                else { throw PresetEditTransactionError.malformedOperation }
                let profileID = profile?.id
                let key = ChangeKey.binding(profileID, target)
                let previous = changes.first(where: { $0.key == key })
                let original = settings
                try Self.bind(operation, to: target, profileID: profileID, in: &settings)
                guard original != settings else { continue }

                var netOperation = operation
                let currentValue = Self.bindingValue(target, profileID: profileID, in: settings)
                if let previous {
                    let previousValue = Self.bindingValue(target, profileID: profileID, in: original)
                    if operation.action == "keep" {
                        netOperation.action = previous.operation.action
                        netOperation.value = previous.operation.value
                    }
                    netOperation.note = operation.note ?? previous.operation.note
                    if currentValue.action?.kind == previousValue.action?.kind {
                        netOperation.repeats = operation.repeats ?? previous.operation.repeats
                    }
                    if currentValue.action == previousValue.action {
                        netOperation.matchedShortcut = operation.matchedShortcut ?? previous.operation.matchedShortcut
                        if netOperation.matchedShortcut != nil { netOperation.value = nil }
                    }
                    if Self.restoreRevertedBinding(target, profileID: profileID, operation: netOperation,
                                                    settings: &settings, baseline: baseline) {
                        changes.removeAll { $0.key == key }
                        continue
                    }
                }

                let previousSummary = previous?.row.before ?? Self.summary(target, profileID: profileID, in: original)
                record(key, operation: netOperation,
                       row: .init(profileID: profileID, profileName: profileName, model: "d100h", title: target.title,
                                  before: previousSummary, after: Self.summary(target, profileID: profileID, in: settings),
                                  shortcutSource: netOperation.matchedShortcut))
            }
        }

        for write in writes {
            let profileID = write.profileID
            let control = write.control
            let target = PresetEditTarget.control(control)
            guard changedTargets[profileID, default: []].insert(target).inserted else {
                throw PresetEditTransactionError.malformedOperation
            }
            if settings.effectiveVirtualShuttle(profileID: profileID).trigger.reserves(control) {
                throw PresetEditTransactionError.reservedTransferControl(control.displayName)
            }
            let key = ChangeKey.binding(profileID, target)
            let previous = changes.first { $0.key == key }
            switch write.value {
            case .restore:
                Self.restoreSlot(target, profileID: profileID, in: &settings, from: baseline)
                changes.removeAll { $0.key == key }
            case .binding(let action, let options, let source):
                let value = BindingValue.control(action, options)
                guard Self.bindingValue(target, profileID: profileID, in: settings) != value else { continue }
                if action != settings.action(for: control, profileID: profileID) {
                    settings.setAction(action, for: control, profileID: profileID)
                }
                if options != settings.options(for: control, profileID: profileID) {
                    settings.setOptions(options, for: control, profileID: profileID)
                }
                if previous != nil, value == Self.bindingValue(target, profileID: profileID, in: baseline) {
                    var candidate = settings
                    Self.restoreSlot(target, profileID: profileID, in: &candidate, from: baseline)
                    if Self.bindingValue(target, profileID: profileID, in: candidate) == value {
                        settings = candidate
                        changes.removeAll { $0.key == key }
                        continue
                    }
                }
                let shortcut = source.flatMap { sourceControl in
                    prior?.changes.first { $0.key == .binding(profileID, .control(sourceControl)) }?.operation.matchedShortcut
                }
                let operation = PresetEditOperation(kind: .binding, profileID: profileID, model: "d100h",
                                                    trigger: String(describing: control), action: action.kind.rawValue,
                                                    repeats: options.repeatMode != .once, note: options.note,
                                                    matchedShortcut: shortcut)
                record(key, operation: operation,
                       row: .init(profileID: profileID, profileName: settings.profile(withID: profileID)?.name
                                    ?? DialMappings.defaultProfileDisplayName, model: "d100h", title: target.title,
                                  before: previous?.row.before ?? Self.summary(target, profileID: profileID, in: snapshot),
                                  after: Self.summary(target, profileID: profileID, in: settings), shortcutSource: shortcut))
            }
        }
        guard (current != settings && !changes.isEmpty) || (allowReversion && prior != nil && settings != snapshot) else {
            throw PresetEditTransactionError.emptyProposal
        }
        self.baseline = baseline
        self.changes = changes
        after = settings
        review = PresetEditReview(id: UUID(), rows: changes.map(\.row))
        turnDelta = Self.turnDelta(proposal.operations, transfers: writes, before: snapshot, after: settings)
    }

    private static func turnDelta(
        _ operations: [PresetEditOperation], transfers: [PhysicalBindingWrite], before: DialMappings, after: DialMappings
    ) -> [TurnDelta] {
        var rows: [TurnDelta] = []
        func append(_ target: PresetEditTarget, id: String?) {
            let old = bindingValue(target, profileID: id, in: before)
            let new = bindingValue(target, profileID: id, in: after)
            guard old != new else { return }
            let optionsChanged: Bool = switch (old, new) {
            case (.control(_, let original), .control(_, let changed)): original != changed
            case (.shuttle(let original), .shuttle(let changed)):
                original.repeats != changed.repeats || original.repeatIntervalMilliseconds != changed.repeatIntervalMilliseconds
                    || original.holdsShortcut != changed.holdsShortcut || original.eventRepetition != changed.eventRepetition
            default: false
            }
            rows.append(.init(profileID: id, profile: after.profile(withID: id)?.name ?? DialMappings.defaultProfileDisplayName,
                              target: DialRequestGrounding.identifier(for: target), before: summary(target, profileID: id, in: before),
                              after: summary(target, profileID: id, in: after), optionsChanged: optionsChanged))
        }
        for operation in operations {
            if let target = operation.trigger.flatMap(PresetEditTarget.init) {
                append(target, id: operation.profileID)
            } else {
                let id = operation.newProfileID?.uuidString ?? operation.profileID
                let old = before.profile(withID: id)?.name ?? ""
                guard let profile = after.profile(withID: id), old != profile.name else { continue }
                let detail = operation.kind == .duplicateProfile
                    ? "Copy from \(before.profile(withID: operation.profileID)?.name ?? DialMappings.defaultProfileDisplayName)"
                    : (profile.application?.id ?? "")
                rows.append(.init(profileID: id, profile: profile.name, target: operation.kind.rawValue, before: old,
                                  after: detail.isEmpty ? profile.name : "\(profile.name) [\(detail)]", optionsChanged: false))
            }
        }
        for write in transfers {
            append(.control(write.control), id: write.profileID)
        }
        return rows
    }

    fileprivate static func transferWrites(_ transfers: [PhysicalBindingTransfer], from snapshot: DialMappings,
                                           revising prior: PreparedPresetEdit?) throws -> [PhysicalBindingWrite] {
        guard let first = transfers.first else { return [] }
        let profileID = first.profileID
        guard transfers.count <= 120, transfers.allSatisfy({ $0.profileID == profileID }) else {
            throw PresetEditTransactionError.malformedOperation
        }
        if let profileID, snapshot.profile(withID: profileID) == nil {
            throw PresetEditTransactionError.missingProfile(profileID)
        }
        let reservation = snapshot.effectiveVirtualShuttle(profileID: profileID).trigger
        var written: Set<D100HControl> = []
        var writes: [PhysicalBindingWrite] = []

        func append(_ value: PhysicalBindingWrite.Value, to control: D100HControl) throws {
            guard written.insert(control).inserted else { throw PresetEditTransactionError.malformedOperation }
            writes.append(.init(profileID: profileID, control: control, value: value))
        }

        func transfer(_ source: D100HControl, to destination: D100HControl) throws {
            let action = snapshot.action(for: source, profileID: profileID)
            let options = snapshot.options(for: source, profileID: profileID)
            if action != .none, !snapshot.isActionAssigned(action) {
                throw PresetEditTransactionError.unavailableTransferSource(source.displayName)
            }
            let compatibleRepeat: Bool = switch options.repeatMode {
            case .once: true
            case .hold: destination.supportsHold && action.supportsHold
            case .interval: destination.supportsHold && action.supportsInterval
            }
            guard compatibleRepeat, action.kind != .smoothScroll || destination.isRotation,
                  action.kind != .modifierHold || source.supportsHold == destination.supportsHold else {
                throw PresetEditTransactionError.incompatibleTransfer(destination.displayName)
            }
            try append(.binding(action, options, copiedFrom: source), to: destination)
        }

        for binding in transfers {
            let source = binding.source
            let destination = binding.destination
            guard source != destination, !binding.restoresSource || binding.kind == .move else {
                throw PresetEditTransactionError.malformedOperation
            }
            if let reserved = [source, destination].first(where: reservation.reserves) {
                throw PresetEditTransactionError.reservedTransferControl(reserved.displayName)
            }
            let assigned = snapshot.isActionAssigned(snapshot.action(for: source, profileID: profileID))
            let canSwapWithBlank = binding.kind == .swap &&
                snapshot.isActionAssigned(snapshot.action(for: destination, profileID: profileID))
            guard assigned || canSwapWithBlank else {
                throw PresetEditTransactionError.unavailableTransferSource(source.displayName)
            }
            try transfer(source, to: destination)
            switch binding.kind {
            case .copy:
                break
            case .move where binding.restoresSource:
                let key = ChangeKey.binding(profileID, .control(source))
                guard prior?.after == snapshot, prior?.changes.contains(where: { $0.key == key }) == true else {
                    throw PresetEditTransactionError.noStagedBinding(source.displayName)
                }
                try append(.restore, to: source)
            case .move:
                try append(.binding(.none, MappingOptions(), copiedFrom: nil), to: source)
            case .swap:
                try transfer(destination, to: source)
            }
        }
        return writes
    }

    private enum BindingValue: Equatable {
        case control(DialAction, MappingOptions)
        case gesture(DialAction)
        case combination(DialAction)
        case shuttle(VirtualShuttleBinding)
        case activation(VirtualShuttleTrigger)

        var action: DialAction? {
            switch self {
            case .control(let action, _), .gesture(let action), .combination(let action): action
            case .shuttle(let binding): binding.action
            case .activation: nil
            }
        }
    }

    private static func bindingValue(_ target: PresetEditTarget, profileID: String?, in settings: DialMappings) -> BindingValue {
        switch target {
        case .control(let control):
            .control(settings.action(for: control, profileID: profileID), settings.options(for: control, profileID: profileID))
        case .gesture(let control, let gesture):
            .gesture(settings.gestureAction(for: gesture, control: control, profileID: profileID))
        case .combination(let combination):
            .combination(settings.effectiveCombinations(profileID: profileID)[combination] ?? DialAction.none)
        case .shuttle(let control):
            .shuttle(settings.effectiveVirtualShuttle(profileID: profileID).bindings[control] ?? VirtualShuttleBinding())
        case .activation:
            .activation(settings.effectiveVirtualShuttle(profileID: profileID).trigger)
        }
    }

    /// Returning to the original effective action restores the original raw slot so an inherited
    /// binding continues to follow its fallback after the draft is applied.
    private static func restoreRevertedBinding(_ target: PresetEditTarget, profileID: String?,
                                               operation: PresetEditOperation, settings: inout DialMappings,
                                               baseline: DialMappings) -> Bool {
        let before = bindingValue(target, profileID: profileID, in: baseline)
        let after = bindingValue(target, profileID: profileID, in: settings)
        var candidate = settings
        restoreSlot(target, profileID: profileID, in: &candidate, from: baseline)
        let restored = bindingValue(target, profileID: profileID, in: candidate)
        switch (before, after) {
        case (.control(let originalAction, _), .control(let action, let currentOptions))
            where originalAction == action:
            guard case .control(let control) = target, case .control(let restoredAction, let restoredOptions) = restored,
                  restoredAction == action else { return false }
            var options = restoredOptions
            if operation.note != nil { options.note = currentOptions.note }
            if operation.repeats != nil { options.repeatMode = currentOptions.repeatMode }
            if options != restoredOptions {
                candidate.setOptions(options, for: control, profileID: profileID)
                settings = candidate
                return false
            }
        case (.shuttle(let originalBinding), .shuttle(let binding))
            where originalBinding.action == binding.action && operation.repeats == nil:
            guard restored.action == binding.action else { return false }
        case (.activation, .activation) where operation.value == "inherit":
            guard baseline.profile(withID: profileID)?.virtualShuttle?.trigger == nil else { return false }
        default:
            guard before == after, restored == after else { return false }
        }
        settings = candidate
        return true
    }

    private static func restoreSlot(_ target: PresetEditTarget, profileID: String?, in settings: inout DialMappings,
                                    from baseline: DialMappings) {
        if let profileID {
            guard let index = settings.profiles.firstIndex(where: { $0.id == profileID }),
                  let original = baseline.profile(withID: profileID) else { return }
            var profile = settings.profiles[index]
            switch target {
            case .control(let control):
                profile.overrides[control] = original.overrides[control]
                profile.options = restored(profile.options, from: original.options, at: control)
            case .gesture(let control, let gesture):
                profile.gestures = restoredGestures(profile.gestures, from: original.gestures, control: control, gesture: gesture)
            case .combination(let combination):
                profile.combinations = restored(profile.combinations, from: original.combinations, at: combination)
            case .shuttle(let control):
                var shuttle = profile.virtualShuttle ?? VirtualShuttleProfile()
                shuttle.bindings[control] = original.virtualShuttle?.bindings[control]
                profile.virtualShuttle = original.virtualShuttle == nil && shuttle == VirtualShuttleProfile() ? nil : shuttle
            case .activation:
                var shuttle = profile.virtualShuttle ?? VirtualShuttleProfile()
                shuttle.trigger = original.virtualShuttle?.trigger
                profile.virtualShuttle = original.virtualShuttle == nil && shuttle == VirtualShuttleProfile() ? nil : shuttle
            }
            settings.profiles[index] = profile
            return
        }

        switch target {
        case .control(let control):
            settings.fallback[control] = baseline.fallback[control]
            settings.fallbackOptions = restored(settings.fallbackOptions, from: baseline.fallbackOptions, at: control)
        case .gesture(let control, let gesture):
            settings.fallbackGestures = restoredGestures(settings.fallbackGestures, from: baseline.fallbackGestures,
                                                         control: control, gesture: gesture)
        case .combination(let combination):
            settings.fallbackCombinations = restored(settings.fallbackCombinations, from: baseline.fallbackCombinations, at: combination)
        case .shuttle(let control):
            var shuttle = settings.virtualShuttle ?? VirtualShuttleSettings()
            shuttle.bindings[control] = baseline.virtualShuttle?.bindings[control]
            settings.virtualShuttle = baseline.virtualShuttle == nil && shuttle == VirtualShuttleSettings() ? nil : shuttle
        case .activation:
            var shuttle = settings.virtualShuttle ?? VirtualShuttleSettings()
            shuttle.trigger = baseline.virtualShuttle?.trigger ?? .off
            settings.virtualShuttle = baseline.virtualShuttle == nil && shuttle == VirtualShuttleSettings() ? nil : shuttle
        }
    }

    private static func restored<Key, Value>(_ dictionary: [Key: Value]?, from baseline: [Key: Value]?,
                                             at key: Key) -> [Key: Value]? {
        var restored = dictionary ?? [:]
        restored[key] = baseline?[key]
        return restored.isEmpty && baseline == nil ? nil : restored
    }

    private static func restoredGestures(_ gestures: ButtonGestureMappings?, from baseline: ButtonGestureMappings?,
                                         control: D100HControl, gesture: ButtonGesture) -> ButtonGestureMappings? {
        var restoredGestures = gestures ?? [:]
        restoredGestures[control] = restored(restoredGestures[control], from: baseline?[control], at: gesture)
        return restoredGestures.isEmpty && baseline == nil ? nil : restoredGestures
    }

    private static func newName(_ input: String?, excluding id: String? = nil, in settings: DialMappings) throws -> String? {
        guard let name = input?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, name.count <= 180, name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        guard !settings.profiles.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            throw PresetEditTransactionError.duplicateName(name)
        }
        return name
    }

    private static func application(for bundleID: String) throws -> ApplicationTarget {
        guard AppShortcutLookup.isValidBundleID(bundleID), !SharedDriverSettings.ownsBundleID(bundleID),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              let application = ApplicationTarget(url: url) else {
            throw PresetEditTransactionError.malformedOperation
        }
        return application
    }

    private static func newProfile(name: String, id: String, application: ApplicationTarget?, blank: Bool) -> DialProfile {
        var profile = DialProfile(application: application, name: name, identifier: id)
        guard blank else { return profile }
        profile.overrides = Dictionary(uniqueKeysWithValues: D100HControl.allCases.map { ($0, DialAction.none) })
        profile.options = Dictionary(uniqueKeysWithValues: D100HControl.allCases.map { ($0, MappingOptions()) })
        profile.gestures = Dictionary(uniqueKeysWithValues: D100HControl.allCases.filter(\.supportsHold).map { control in
            (control, Dictionary(uniqueKeysWithValues: ButtonGesture.allCases.map { ($0, DialAction.none) }))
        })
        profile.inheritsCombinations = false
        profile.virtualShuttle = .init(trigger: .off, bindings: Dictionary(uniqueKeysWithValues:
            VirtualShuttleControl.allControls.map { ($0, VirtualShuttleBinding()) }))
        return profile
    }

    private static func bind(_ operation: PresetEditOperation, to target: PresetEditTarget,
                             profileID: String?, in settings: inout DialMappings) throws {
        let invalid = PresetEditTransactionError.invalidBinding(target.title)
        if target == .activation {
            guard operation.action == "trigger", let value = operation.value,
                  operation.repeats == nil, operation.note == nil,
                  value == "inherit" || VirtualShuttleTrigger(rawValue: value) != nil,
                  profileID != nil || value != "inherit" else { throw invalid }
            let trigger = VirtualShuttleTrigger(rawValue: value)
            if let profileID, let index = settings.profiles.firstIndex(where: { $0.id == profileID }) {
                var configuration = settings.profiles[index].virtualShuttle ?? VirtualShuttleProfile()
                configuration.trigger = trigger
                settings.profiles[index].virtualShuttle = configuration == VirtualShuttleProfile() ? nil : configuration
            } else {
                var configuration = settings.virtualShuttle ?? VirtualShuttleSettings()
                configuration.trigger = trigger ?? .off
                settings.virtualShuttle = configuration == VirtualShuttleSettings() ? nil : configuration
            }
            return
        }

        let requestedAction: DialAction?
        if operation.action == "keep" {
            guard operation.value == nil, operation.matchedShortcut == nil,
                  operation.note != nil || operation.repeats != nil else { throw invalid }
            requestedAction = bindingValue(target, profileID: profileID, in: settings).action
        } else {
            requestedAction = try action(for: operation, in: settings)
        }
        guard let action = requestedAction,
              operation.note.map({ $0.count <= 1_000 }) != false else { throw invalid }
        switch target {
        case .activation:
            throw invalid
        case .control(let control):
            guard action.kind != .smoothScroll || control.isRotation,
                  operation.repeats != true || (control.supportsHold && action.supportsInterval) else { throw invalid }
            let previous = settings.action(for: control, profileID: profileID)
            if previous != action { settings.setAction(action, for: control, profileID: profileID) }
            let current = settings.options(for: control, profileID: profileID)
            var options = current
            if let repeats = operation.repeats {
                options.repeatMode = repeats ? .interval(milliseconds: ButtonRepeatMode.defaultInterval) : .once
            }
            if let note = operation.note { options.note = note }
            if options != current { settings.setOptions(options, for: control, profileID: profileID) }
        case .gesture(let control, let gesture):
            guard operation.repeats == nil, operation.note == nil, action.kind != .smoothScroll else { throw invalid }
            if settings.gestureAction(for: gesture, control: control, profileID: profileID) != action {
                settings.setGestureAction(action, for: gesture, control: control, profileID: profileID)
            }
        case .combination(let combination):
            guard operation.repeats == nil, operation.note == nil, action.kind != .smoothScroll else { throw invalid }
            if settings.effectiveCombinations(profileID: profileID)[combination] ?? DialAction.none != action {
                settings.setCombinationAction(action, for: combination, profileID: profileID)
            }
        case .shuttle(let control):
            guard operation.note == nil else { throw invalid }
            let previous = settings.effectiveVirtualShuttle(profileID: profileID).bindings[control] ?? VirtualShuttleBinding()
            var binding = previous
            if action.kind != previous.action.kind {
                binding.repeats = false
                binding.repeatIntervalMilliseconds = nil
                binding.holdsShortcut = nil
                binding.eventRepetition = nil
            }
            binding.action = action
            if let repeats = operation.repeats {
                guard !repeats || (control.defaultRepeatMilliseconds != nil && binding.canRepeat) else { throw invalid }
                binding.repeats = repeats
                binding.holdsShortcut = nil
                binding.eventRepetition = nil
            }
            guard binding != previous else { return }
            if let profileID, let index = settings.profiles.firstIndex(where: { $0.id == profileID }) {
                var configuration = settings.profiles[index].virtualShuttle ?? VirtualShuttleProfile()
                configuration.bindings[control] = binding
                settings.profiles[index].virtualShuttle = configuration
            } else {
                var configuration = settings.virtualShuttle ?? VirtualShuttleSettings()
                configuration.bindings[control] = binding == VirtualShuttleBinding() ? nil : binding
                settings.virtualShuttle = configuration
            }
        }
    }

    private static func action(for operation: PresetEditOperation, in settings: DialMappings) throws -> DialAction? {
        let value = operation.value ?? ""
        guard value.utf8.count <= 16_384 else { return nil }
        switch operation.action {
        case "none", "clear":
            return value.isEmpty ? DialAction.none : nil
        case "shortcut":
            let keyboard = DocumentedShortcutKeyboard(layout: AppShortcutKeyboardLayout.current())
            return (operation.matchedShortcut?.shortcut ?? keyboard.parse(value)).map(DialAction.shortcut)
        case "scroll", "smoothScroll":
            let parts = value.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, let direction = ScrollDirection(rawValue: String(parts[0])),
                  let amount = Int(parts[1]) else { return nil }
            if operation.action == "scroll" { return (1...200).contains(amount) ? .scroll(direction, lines: amount) : nil }
            return (1...2_000).contains(amount) ? .smoothScroll(direction, pixels: amount) : nil
        case "mouse": return MouseClick(rawValue: value).map { .mouse($0) }
        case "media": return MediaKey(rawValue: value).map(DialAction.media)
        case "system": return SystemCommand(rawValue: value).map(DialAction.system)
        case "text": return value.isEmpty ? nil : .text(value)
        case "openApp": return .openApp(try application(for: value))
        case "openWebsite", "website":
            return DialAction.websiteURL(from: value) == nil ? nil : .openWebsite(value)
        case "modifierHold", "modifier":
            let parts = value.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            let flags: [Substring: KeyboardModifiers] = ["command": .command, "control": .control, "option": .option, "shift": .shift]
            let selected = parts.compactMap { flags[$0] }
            guard !selected.isEmpty, selected.count == parts.count else { return nil }
            return .modifierHold(selected.reduce(into: KeyboardModifiers()) { $0.formUnion($1) })
        case "macro":
            let macros = settings.macros ?? []
            if let macro = macros.first(where: { $0.id == value }) { return .macro(macro.id) }
            let matches = macros.filter { $0.name == value }
            return matches.count == 1 ? .macro(matches.first?.id) : nil
        case "switchProfile":
            let targets: [String: ProfileSwitchTarget] = ["next": .next, "previous": .previous, "automatic": .automatic,
                                                          "nextForApp": .nextForApp, "previousForApp": .previousForApp]
            if let target = targets[value] { return .switchProfile(target) }
            if let profile = settings.profile(withID: value) { return .switchProfile(.profile(profile.id)) }
            let matches = settings.profiles.filter { $0.name == value }
            return matches.count == 1 ? matches.first.map { .switchProfile(.profile($0.id)) } : nil
        default: return nil
        }
    }

    private static func summary(_ target: PresetEditTarget, profileID: String?, in settings: DialMappings) -> String {
        switch target {
        case .control(let control):
            let action = settings.action(for: control, profileID: profileID)
            let options = settings.options(for: control, profileID: profileID)
            let repetition: String? = switch options.repeatMode {
            case .once: nil
            case .hold: String(localized: "Hold Key Down")
            case .interval(let interval): String(localized: "Repeat every \(interval) ms")
            }
            return [settings.actionTitle(for: action), repetition, options.note.isEmpty ? nil : options.note]
                .compactMap { $0 }.joined(separator: " · ")
        case .gesture(let control, let gesture):
            return settings.actionTitle(for: settings.gestureAction(for: gesture, control: control, profileID: profileID))
        case .combination(let combination):
            return settings.actionTitle(for: settings.effectiveCombinations(profileID: profileID)[combination] ?? .none)
        case .shuttle(let control):
            let binding = settings.effectiveVirtualShuttle(profileID: profileID).bindings[control] ?? VirtualShuttleBinding()
            let title = settings.actionTitle(for: binding.action)
            return binding.repetitionSummary(for: control).map { String(localized: "\(title) · \($0)") } ?? title
        case .activation:
            return settings.effectiveVirtualShuttle(profileID: profileID).trigger.title
        }
    }
}

struct PresetEditJournal: Codable {
    struct Entry: Codable {
        let receipt: PresetEditReceipt
        let before: DialMappings
        let after: DialMappings
        var applied = true
    }

    var entries: [Entry] = []

    mutating func append(_ entry: Entry) {
        entries.append(entry)
        if entries.count > 20 { entries.removeFirst(entries.count - 20) }
    }
}

/// Keep the settings keys at the root for the driver and older app builds.
struct PresetEditStorage: Codable {
    let mappings: DialMappings
    let journal: PresetEditJournal

    private enum CodingKeys: String, CodingKey { case presetEditJournal }

    init(mappings: DialMappings, journal: PresetEditJournal) {
        self.mappings = mappings
        self.journal = journal
    }

    init(from decoder: Decoder) throws {
        mappings = try DialMappings(from: decoder)
        let metadata = try decoder.container(keyedBy: CodingKeys.self)
        journal = (try? metadata.decodeIfPresent(PresetEditJournal.self, forKey: .presetEditJournal)) ?? PresetEditJournal()
    }

    func encode(to encoder: Encoder) throws {
        try mappings.encode(to: encoder)
        if !journal.entries.isEmpty {
            var metadata = encoder.container(keyedBy: CodingKeys.self)
            try metadata.encode(journal, forKey: .presetEditJournal)
        }
    }
}

extension DialMappings {
    func detachedProfile(copying profileID: String?, name: String, id: String) -> DialProfile {
        let actions = Dictionary(uniqueKeysWithValues: D100HControl.allCases.map { ($0, action(for: $0, profileID: profileID)) })
        let options: [D100HControl: MappingOptions] = Dictionary(
            uniqueKeysWithValues: D100HControl.allCases.compactMap { control in
                let mappingOptions = self.options(for: control, profileID: profileID)
                return mappingOptions == MappingOptions() ? nil : (control, mappingOptions)
            }
        )
        let combinations = combinationSnapshot(profileID: profileID)
        return DialProfile(application: profile(withID: profileID)?.application, name: name, overrides: actions,
                           options: options.isEmpty ? nil : options, identifier: id, gestures: gestureSnapshot(profileID: profileID),
                           virtualShuttle: virtualShuttleSnapshot(profileID: profileID), combinations: combinations,
                           inheritsCombinations: combinations == nil ? nil : false)
    }
}
