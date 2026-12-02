import AppKit
import Foundation

enum ShuttleDiagramControl: Hashable {
    case button(Int), jog(Int), ring(Int)
}

struct ShuttleSettingsImport {
    enum RingMapping: Hashable {
        case pressAndTurn
        case virtualShuttle(VirtualShuttleTrigger?)

        static let defaultSelection: Self = .virtualShuttle(.dialToggle)
    }

    enum SidePosition: String, CaseIterable {
        case upper, lower

        var title: String { rawValue.capitalized }
    }

    struct XpressSides {
        var left: SidePosition = .lower
        var right: SidePosition = .lower
    }

    struct Row: Identifiable {
        let source: String
        let sourceControl: ShuttleDiagramControl?
        let destination: D100HControl
        let action: DialAction
        var note: String? = nil
        var repeatMode: ButtonRepeatMode = .once

        var id: D100HControl { destination }
    }

    struct Issue {
        enum Kind { case skipped, adjusted }

        let source: String
        let message: String
        let kind: Kind
    }

    struct VirtualRow: Identifiable {
        let source: String
        let sourceControl: ShuttleDiagramControl?
        let destination: VirtualShuttleControl
        let binding: VirtualShuttleBinding
        var note: String? = nil

        var id: VirtualShuttleControl { destination }
    }

    struct CombinationRow: Identifiable {
        let source: String
        let destination: ButtonCombination
        let action: DialAction
        let note: String?

        var id: ButtonCombination { destination }
    }

    struct ProfilePreview: Identifiable {
        let id: String?
        let name: String
        let applicationBundleID: String?
        let rows: [Row]
        let issues: [Issue]
        var virtualRows: [VirtualRow] = []
        var combinationRows: [CombinationRow] = []
        var shuttleTrigger: VirtualShuttleTrigger? = nil
    }

    let previews: [ProfilePreview]
    let mappings: DialMappings
    let includesFallback: Bool
    var hasImportableSettings: Bool { includesFallback || !mappings.profiles.isEmpty }

    init(backup: ShuttleSettingsBackup, model: ShuttleSettingsBackup.Model, selectedProfileIDs: Set<String>? = nil,
         includeDefaults: Bool = false, xpressSides: XpressSides = .init(),
         ringMapping: RingMapping = .defaultSelection,
         defaultShuttleTrigger: VirtualShuttleTrigger = .off,
         resolveApplication: (String) -> ApplicationTarget? = ShuttleSettingsImport.installedApplication,
         resolveApplicationURL: @escaping (URL) -> ApplicationTarget? = ApplicationTarget.init(url:)) {
        let selected = backup.profiles.filter { profile in
            profile.devices[model] != nil && (selectedProfileIDs?.contains(profile.id) ?? true)
        }
        let profileIDs = Dictionary(uniqueKeysWithValues: selected.map { ($0.id.lowercased(), $0.id) })
        let translator = Translator(profileIDs: profileIDs, macros: backup.macros,
                                    resolveApplicationURL: resolveApplicationURL)
        let layout = Self.buttonLayout(for: model, xpressSides: xpressSides)
        var layouts: [ImportedLayout] = []
        let sourceDefaults = backup.defaults[model]
        if includeDefaults, let sourceDefaults {
            let combinations = sourceDefaults.combinations ?? [:]
            layouts.append(ImportedLayout(source: nil, keepWhenEmpty: Self.isBlank(sourceDefaults.actions, combinations),
                                          placement: translator.translate(sourceDefaults.actions, combinations: combinations,
                                                                          buttons: layout, ringMapping: ringMapping)))
        }
        for source in selected {
            guard let bindings = source.devices[model] else { continue }
            let combinations = bindings.effectiveCombinations(inheriting: sourceDefaults)
            layouts.append(ImportedLayout(source: source, keepWhenEmpty: Self.isBlank(bindings.actions, combinations),
                                          placement: translator.translate(bindings.actions, combinations: combinations,
                                                                          buttons: layout, ringMapping: ringMapping)))
        }
        let macros = translator.referencedMacros ?? []
        Self.removeUnusableReferences(in: &layouts, macros: macros)
        let macroIDs = Set(layouts.flatMap { $0.placement.actions.compactMap(\.action.macroReference) })
        let referencedMacros = macros.filter { macroIDs.contains($0.id) }
        var previews: [ProfilePreview] = []
        var profiles: [DialProfile] = []
        var applications: [String: [ShuttleSettingsBackup.Profile]] = [:]
        var fallback: Placement?
        var globalShuttle: VirtualShuttleSettings?

        for layout in layouts {
            let source = layout.source
            var placement = layout.placement
            let name = source?.name ?? DialMappings.defaultProfileDisplayName
            let bundleID = source.flatMap { $0.bundleID.isEmpty ? nil : $0.bundleID }
            let inheritedTrigger = globalShuttle?.trigger ?? defaultShuttleTrigger
            let shuttle = placement.virtualShuttle(ringMapping: ringMapping, defaultTrigger: inheritedTrigger)
            previews.append(ProfilePreview(id: source?.id, name: name, applicationBundleID: bundleID,
                                           rows: placement.rows, issues: placement.issues, virtualRows: placement.virtualRows,
                                           combinationRows: placement.combinationRows,
                                           shuttleTrigger: shuttle.trigger ?? inheritedTrigger))
            guard !placement.actions.isEmpty || layout.keepWhenEmpty else { continue }
            guard let source else {
                fallback = placement
                globalShuttle = VirtualShuttleSettings(trigger: shuttle.trigger ?? inheritedTrigger,
                                                       bindings: shuttle.bindings)
                continue
            }
            let application = bundleID.map { id in
                resolveApplication(id) ?? ApplicationTarget(shuttleBundleID: id)
            }
            profiles.append(placement.profile(id: source.id, name: name, application: application, shuttle: shuttle))
            if let bundleID { applications[bundleID.lowercased(), default: []].append(source) }
        }

        let defaultProfiles = applications.compactMapValues { sources in
            (sources.first { $0.isAutomaticDefault == true }
             ?? sources.first { $0.targetBundleID == nil }
             ?? sources.first)?.id
        }
        self.previews = previews
        includesFallback = fallback != nil
        mappings = DialMappings(fallback: fallback?.physicalActions ?? [:], profiles: profiles,
                                fallbackOptions: fallback.flatMap { $0.options.isEmpty ? nil : $0.options },
                                macros: referencedMacros.isEmpty ? nil : referencedMacros,
                                defaultProfiles: defaultProfiles.isEmpty ? nil : defaultProfiles,
                                virtualShuttle: globalShuttle, fallbackCombinations: fallback?.combinationActions)
    }

    static func merge(_ mappings: DialMappings, into current: DialMappings, includeFallback: Bool) -> DialSettingsArchive.ImportPlan {
        var incoming = mappings
        if includeFallback {
            incoming.virtualShuttle?.idleMilliseconds = current.virtualShuttle?.idleMilliseconds ?? VirtualShuttleSettings.defaultIdleMilliseconds
            incoming.virtualShuttle?.showsOverlay = current.virtualShuttle?.showsOverlay ?? true
        }
        return DialSettingsArchive.allSettings(incoming).merge(into: current, includeFallback: includeFallback)
    }

    private static func isBlank(_ actions: [String: ShuttleSettingsBackup.Action],
                                _ combinations: [String: ShuttleSettingsBackup.Action]) -> Bool {
        actions.values.allSatisfy { $0.kind == "none" } && combinations.values.allSatisfy { $0.kind == "none" }
    }

    private struct ImportedLayout {
        let source: ShuttleSettingsBackup.Profile?
        let keepWhenEmpty: Bool
        var placement: Placement
    }

    private enum Target: Hashable {
        case profile(String), macro(String)
    }

    private struct DependentRow {
        let layout: Int
        let control: PlacedControl
    }

    private enum PlacedControl: Hashable {
        case physical(D100HControl), virtual(VirtualShuttleControl), combination(ButtonCombination)
    }

    private struct PlacedAction {
        let source: String
        let control: PlacedControl
        let action: DialAction
    }

    private static func removeUnusableReferences(in layouts: inout [ImportedLayout], macros: [DialMacro]) {
        var unavailable = layouts.compactMap { layout -> Target? in
            guard layout.placement.actions.isEmpty, !layout.keepWhenEmpty,
                  let id = layout.source?.id else { return nil }
            return .profile(id)
        }
        guard !unavailable.isEmpty else { return }

        // Follow reverse references once so long chains of switches do not repeatedly retranslate profiles.
        var dependents: [Target: [DependentRow]] = [:]
        for (index, layout) in layouts.enumerated() {
            for row in layout.placement.actions {
                let target = row.action.profileReference.map(Target.profile) ?? row.action.macroReference.map(Target.macro)
                if let target { dependents[target, default: []].append(DependentRow(layout: index, control: row.control)) }
            }
        }
        var macrosByProfile: [String: [Target]] = [:]
        for macro in macros {
            let targets = Set(macro.groups.flatMap { $0.compactMap(\.action.profileReference) })
            for id in targets { macrosByProfile[id, default: []].append(.macro(macro.id)) }
        }

        var remaining = layouts.map { $0.placement.actions.count }
        var removed = Array(repeating: Set<PlacedControl>(), count: layouts.count)
        var visited: Set<Target> = []
        while let target = unavailable.popLast() {
            guard visited.insert(target).inserted else { continue }
            if case .profile(let id) = target { unavailable.append(contentsOf: macrosByProfile[id] ?? []) }
            for dependent in dependents[target] ?? [] {
                let index = dependent.layout
                guard removed[index].insert(dependent.control).inserted else { continue }
                remaining[index] -= 1
                if remaining[index] == 0, !layouts[index].keepWhenEmpty, let id = layouts[index].source?.id {
                    unavailable.append(.profile(id))
                }
            }
        }
        for index in layouts.indices where !removed[index].isEmpty {
            let controls = removed[index]
            let placement = layouts[index].placement
            let skippedRows = placement.actions.filter { controls.contains($0.control) }
            let skippedSources = Set(skippedRows.map(\.source))
            layouts[index].placement.issues.removeAll { $0.kind == .adjusted && skippedSources.contains($0.source) }
            for row in skippedRows {
                let message = row.action.kind == .macro
                    ? String(localized: "The macro switches to a profile with no importable mappings.")
                    : String(localized: "The target profile has no importable mappings.")
                layouts[index].placement.issues.append(Issue(source: row.source, message: message, kind: .skipped))
                if case .physical(let control) = row.control { layouts[index].placement.options.removeValue(forKey: control) }
            }
            layouts[index].placement.rows.removeAll { controls.contains(.physical($0.destination)) }
            layouts[index].placement.virtualRows.removeAll { controls.contains(.virtual($0.destination)) }
            layouts[index].placement.combinationRows.removeAll { controls.contains(.combination($0.destination)) }
        }
    }

    private static func installedApplication(_ id: String) -> ApplicationTarget? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
              let application = ApplicationTarget(url: url),
              application.id.caseInsensitiveCompare(id) == .orderedSame else { return nil }
        return application
    }

    private static func buttonLayout(for model: ShuttleSettingsBackup.Model, xpressSides: XpressSides) -> [Int: D100HControl] {
        switch model {
        case .express:
            [1: xpressSides.left == .upper ? .upperLeft : .lowerLeft, 2: .topLeft, 3: .topMiddle, 4: .topRight,
             5: xpressSides.right == .upper ? .upperRight : .lowerRight]
        case .proV1:
            [5: .upperLeft, 6: .topLeft, 7: .topMiddle, 8: .topRight,
             9: .upperRight, 10: .lowerLeft, 11: .lowerRight]
        case .proV2:
            [5: .upperLeft, 6: .topLeft, 7: .topMiddle, 8: .topRight,
             9: .upperRight, 14: .lowerLeft, 15: .lowerRight]
        }
    }

    private struct Placement {
        var rows: [Row] = []
        var virtualRows: [VirtualRow] = []
        var combinationRows: [CombinationRow] = []
        var issues: [Issue] = []
        var options: [D100HControl: MappingOptions] = [:]

        var actions: [PlacedAction] {
            rows.map { PlacedAction(source: $0.source, control: .physical($0.destination), action: $0.action) }
                + virtualRows.map { PlacedAction(source: $0.source, control: .virtual($0.destination), action: $0.binding.action) }
                + combinationRows.map { PlacedAction(source: $0.source, control: .combination($0.destination), action: $0.action) }
        }

        var physicalActions: [D100HControl: DialAction] {
            Dictionary(uniqueKeysWithValues: rows.map { ($0.destination, $0.action) })
        }

        var combinationActions: [ButtonCombination: DialAction] {
            Dictionary(uniqueKeysWithValues: combinationRows.map { ($0.destination, $0.action) })
        }

        mutating func virtualShuttle(ringMapping: RingMapping, defaultTrigger: VirtualShuttleTrigger) -> VirtualShuttleProfile {
            guard case .virtualShuttle(let trigger) = ringMapping, !virtualRows.isEmpty else {
                // These source layouts are complete. A missing ring bank should not pick up
                // a trigger or detent actions from a different device's All Applications layout.
                return .init(trigger: .off, inheritsBindings: false)
            }

            let effective = trigger ?? defaultTrigger
            if let row = rows.first(where: { effective.reserves($0.destination) }) {
                issues.append(Issue(source: row.source,
                                    message: String(localized: "\(row.destination.displayName) activates Virtual Shuttle. Its imported action is available if you change the trigger."),
                                    kind: .adjusted))
            }
            for row in combinationRows where effective.reserves(row.destination) {
                issues.append(Issue(source: row.source,
                                    message: String(localized: "This combination uses the Virtual Shuttle activation control. Its imported action is available if you change the trigger."),
                                    kind: .adjusted))
            }
            let bindings = Dictionary(uniqueKeysWithValues: virtualRows.map { ($0.destination, $0.binding) })
            return VirtualShuttleProfile(trigger: trigger, bindings: bindings, inheritsBindings: false)
        }

        func profile(id: String, name: String, application: ApplicationTarget?, shuttle: VirtualShuttleProfile) -> DialProfile {
            var overrides = Dictionary(uniqueKeysWithValues: D100HControl.allCases.map { ($0, DialAction.none) })
            for row in rows { overrides[row.destination] = row.action }
            return DialProfile(application: application, name: name, overrides: overrides,
                               options: options.isEmpty ? nil : options, identifier: id, virtualShuttle: shuttle,
                               combinations: combinationRows.isEmpty ? nil : combinationActions,
                               inheritsCombinations: false, inheritsGestures: false)
        }
    }

    private struct ConversionError: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    private enum Control: Equatable {
        case button(Int), jog(Int), position(Int), transition(from: Int, to: Int), unknown(String)

        init(_ key: String) {
            if key == "jog-left" { self = .jog(-1) }
            else if key == "jog-right" { self = .jog(1) }
            else if key.hasPrefix("button-"), let index = Int(key.dropFirst(7)), index > 0, key == "button-\(index)" {
                self = .button(index)
            } else if key.hasPrefix("shuttle-"), let position = Int(key.dropFirst(8)),
                      (-7...7).contains(position), key == "shuttle-\(position)" {
                self = .position(position)
            } else if key.hasPrefix("shuttle-transition:") {
                let parts = key.split(separator: ":", omittingEmptySubsequences: false)
                if parts.count == 3, let from = Int(parts[1]), let to = Int(parts[2]), from != to,
                   (-7...7).contains(from), (-7...7).contains(to), key == "shuttle-transition:\(from):\(to)" {
                    self = .transition(from: from, to: to)
                } else { self = .unknown(key) }
            } else { self = .unknown(key) }
        }

        var title: String {
            switch self {
            case .button(let number): String(localized: "Button \(number)")
            case .jog(let direction):
                direction < 0 ? String(localized: "Jog Counterclockwise") : String(localized: "Jog Clockwise")
            case .position(let position): String(localized: "Shuttle \(Self.detent(position))")
            case .transition(let from, let to): String(localized: "Shuttle \(Self.detent(from)) → \(Self.detent(to))")
            case .unknown(let key): key
            }
        }

        var diagramControl: ShuttleDiagramControl? {
            switch self {
            case .button(let number): .button(number)
            case .jog(let direction): .jog(direction)
            case .position(let position) where position != 0: .ring(position.signum())
            case .transition(let from, let to): .ring((to == 0 ? from : to).signum())
            default: nil
            }
        }

        private static func detent(_ position: Int) -> String {
            if position == 0 { return String(localized: "Center", comment: "Center position of a shuttle ring.") }
            return position < 0 ? String(localized: "Left \(-position)") : String(localized: "Right \(position)")
        }

        var supportsHold: Bool {
            switch self {
            case .button: true
            case .position(let position): position != 0
            default: false
            }
        }
    }

    private final class Translator {
        typealias Action = ShuttleSettingsBackup.Action

        private let profileIDs: [String: String]
        private let macros: [ShuttleSettingsBackup.Macro]
        private let macrosByID: [String: ShuttleSettingsBackup.Macro]
        private let resolveApplicationURL: (URL) -> ApplicationTarget?
        private var converted: [String: Result<DialMacro, ConversionError>] = [:]

        init(profileIDs: [String: String], macros: [ShuttleSettingsBackup.Macro],
             resolveApplicationURL: @escaping (URL) -> ApplicationTarget?) {
            self.profileIDs = profileIDs
            self.macros = macros
            macrosByID = Dictionary(macros.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.resolveApplicationURL = resolveApplicationURL
        }

        var referencedMacros: [DialMacro]? {
            let result = macros.compactMap { try? converted[$0.id]?.get() }
            return result.isEmpty ? nil : result
        }

        func translate(_ bindings: [String: Action], combinations: [String: Action],
                       buttons: [Int: D100HControl], ringMapping: RingMapping) -> Placement {
            var result = Placement()
            var consumed: Set<String> = []
            for (key, action) in bindings where action.kind != "none" {
                let control = Control(key)
                switch control {
                case .button(let number):
                    if let destination = buttons[number] {
                        assign(action, from: control, to: destination, in: &result)
                        consumed.insert(key)
                    }
                case .jog(let direction):
                    assign(action, from: control, to: direction < 0 ? .counterclockwise : .clockwise, in: &result)
                    consumed.insert(key)
                case .position(let position) where ringMapping != .pressAndTurn:
                    assignVirtual(action, from: control, to: .zone(position), in: &result)
                    consumed.insert(key)
                case .transition(let from, let to) where ringMapping != .pressAndTurn:
                    assignVirtual(action, from: control, to: .transition(from: from, to: to), in: &result)
                    consumed.insert(key)
                default: break
                }
            }
            for direction in ringMapping == .pressAndTurn ? [-1, 1] : [] {
                let target: D100HControl = direction < 0 ? .heldCounterclockwise : .heldClockwise
                let transition = "shuttle-transition:0:\(direction)"
                if let action = bindings[transition], action.kind != "none" {
                    assign(action, from: .transition(from: 0, to: direction), to: target, in: &result)
                    consumed.insert(transition)
                    continue
                }
                let first = "shuttle-\(direction)"
                let positions = (1...7).map { "shuttle-\(direction * $0)" }.filter { key in
                    bindings[key].map { $0.kind != "none" } ?? false
                }
                guard let action = bindings[first], action.kind != "none" else { continue }
                let source = Control.position(direction)
                let smooth = action.usesSmoothRingScroll
                if positions.count > 1 {
                    guard !smooth || positions.count == 7,
                          let firstAction = try? convert(action, smoothRingScroll: smooth),
                          positions.allSatisfy({ key in
                              guard let candidate = bindings[key], candidate.usesSmoothRingScroll == smooth,
                                    candidate.holdsShortcut == action.holdsShortcut else { return false }
                              return (try? convert(candidate, smoothRingScroll: smooth)) == firstAction
                          }) else { continue }
                } else if smooth {
                    continue
                }
                if assign(action, from: source, to: target, smoothRingScroll: smooth, in: &result) {
                    consumed.formUnion(positions)
                    let message = smooth
                        ? String(localized: "Continuous ring scrolling becomes smooth scrolling per press-and-turn step.")
                        : String(localized: "The ring assignment runs once per press-and-turn step.")
                    result.issues.append(Issue(source: source.title, message: message, kind: .adjusted))
                } else {
                    consumed.insert(first)
                }
            }
            for (key, action) in bindings where action.kind != "none" && !consumed.contains(key) {
                let control = Control(key)
                let reason: String
                switch control {
                case .button: reason = String(localized: "This Shuttle button has no equivalent in the D100H layout.")
                case .position(0): reason = String(localized: "Center has no matching D100H input.")
                case .position, .transition: reason = String(localized: "This ring assignment has no separate D100H input.")
                default: reason = String(localized: "This Shuttle control has no matching D100H input.")
                }
                result.issues.append(Issue(source: control.title, message: reason, kind: .skipped))
            }
            for (key, action) in combinations.sorted(by: { $0.key < $1.key }) where action.kind != "none" {
                assignCombination(key, action: action, buttons: buttons, in: &result)
            }
            result.rows.sort { $0.destination.rawValue < $1.destination.rawValue }
            result.virtualRows.sort { $0.source.localizedStandardCompare($1.source) == .orderedAscending }
            result.issues.sort { $0.source.localizedStandardCompare($1.source) == .orderedAscending }
            return result
        }

        private func assignCombination(_ key: String, action: Action, buttons: [Int: D100HControl],
                                       in result: inout Placement) {
            let parts = key.split(separator: "|", omittingEmptySubsequences: false)
            let numbers = parts.first?.split(separator: "+", omittingEmptySubsequences: false) ?? []
            let sourceButtons = numbers.compactMap { Int($0) }
            guard parts.count <= 2, !numbers.isEmpty, sourceButtons.count == numbers.count,
                  sourceButtons == Array(Set(sourceButtons)).sorted(),
                  numbers.map(String.init) == sourceButtons.map(String.init) else {
                result.issues.append(Issue(source: String(key.prefix(100)),
                                           message: String(localized: "This Shuttle combination is unreadable."), kind: .skipped))
                return
            }
            let wheel = parts.count == 2 ? Control(String(parts[1])) : nil
            let source = (sourceButtons.map { Control.button($0).title } + [wheel?.title].compactMap { $0 })
                .joined(separator: String(localized: " + ", comment: "Separator between controls in a button combination."))
            let mappedButtons = sourceButtons.compactMap { buttons[$0] }
            let dial: D100HControl?
            switch wheel {
            case nil: dial = nil
            case .jog(let direction): dial = direction < 0 ? .counterclockwise : .clockwise
            default:
                result.issues.append(Issue(source: source,
                                           message: String(localized: "This combination needs the independent Shuttle ring."), kind: .skipped))
                return
            }
            let combination = ButtonCombination(buttons: Set(mappedButtons), dial: dial)
            guard mappedButtons.count == sourceButtons.count, combination.isValid else {
                result.issues.append(Issue(source: source,
                                           message: String(localized: "This Shuttle combination has no equivalent in the D100H layout."), kind: .skipped))
                return
            }
            do throws(ConversionError) {
                let translated = try convert(action)
                if case .modifierHold = translated {
                    throw ConversionError(String(localized: "A Dial OSS combination cannot hold modifier keys."))
                }
                if case .macro(let id?) = translated { try importMacro(id) }
                result.combinationRows.append(CombinationRow(source: source, destination: combination,
                                                              action: translated, note: action.note))
                if action.hasExplicitRepeat {
                    result.issues.append(Issue(source: source,
                                                message: String(localized: "The imported combination runs its action once."), kind: .adjusted))
                }
            } catch {
                result.issues.append(Issue(source: source, message: error.message, kind: .skipped))
            }
        }

        private func assignVirtual(_ action: Action, from control: Control, to destination: VirtualShuttleControl, in result: inout Placement) {
            do throws(ConversionError) {
                let canRepeat = destination.defaultRepeatMilliseconds != nil
                let translated = try convert(action, smoothRingScroll: canRepeat && action.usesSmoothRingScroll)
                if case .modifierHold = translated, !canRepeat {
                    throw ConversionError(String(localized: "A modifier hold needs a noncenter shuttle zone."))
                }
                if case .macro(let id?) = translated { try importMacro(id) }
                var binding = VirtualShuttleBinding(action: translated, note: action.note)
                if action.holdsShortcut, canRepeat {
                    binding.holdsShortcut = true
                } else if canRepeat, binding.canRepeat, action.repeatsWhileHeld {
                    binding.repeats = true
                    if let interval = action.repeatIntervalMilliseconds ?? action.legacyRepeatInterval {
                        binding.repeatIntervalMilliseconds = importInterval(interval, from: control, in: &result)
                    }
                } else if !canRepeat, binding.canRepeat, let count = action.legacyRepeatCount, count > 1 {
                    let interval = action.repeatIntervalMilliseconds ?? action.legacyRepeatInterval ?? 0
                    let timing = VirtualShuttleEventRepetition(count: count, intervalMilliseconds: interval,
                                                              startDelayMilliseconds: max(action.legacyStartDelay ?? 0, 0))
                    binding.eventRepetition = .init(count: timing.repetitions, intervalMilliseconds: timing.interval,
                                                    startDelayMilliseconds: timing.startDelay)
                    if timing != binding.eventRepetition {
                        result.issues.append(Issue(source: control.title,
                            message: String(localized: "The repeat count or timing was adjusted to fit Dial OSS limits."), kind: .adjusted))
                    }
                } else if action.hasExplicitRepeat {
                    result.issues.append(Issue(source: control.title,
                        message: String(localized: "The original repetition does not apply to this mapping in Dial OSS."), kind: .adjusted))
                }
                result.virtualRows.append(VirtualRow(source: control.title, sourceControl: control.diagramControl,
                                                     destination: destination, binding: binding, note: action.note))
            } catch {
                result.issues.append(Issue(source: control.title, message: error.message, kind: .skipped))
            }
        }

        @discardableResult
        private func assign(_ action: Action, from control: Control, to destination: D100HControl,
                            smoothRingScroll: Bool = false, in result: inout Placement) -> Bool {
            do throws(ConversionError) {
                let translated = try convert(action, smoothRingScroll: smoothRingScroll)
                if case .macro(let id?) = translated { try importMacro(id) }
                if case .modifierHold = translated, control.supportsHold != destination.supportsHold {
                    throw ConversionError(String(localized: "The D100H control cannot preserve this modifier hold."))
                }
                var options = MappingOptions(note: action.note ?? "")
                if control.supportsHold, action.repeatsWhileHeld {
                    if action.holdsShortcut {
                        guard destination.supportsHold else {
                            throw ConversionError(String(localized: "This shortcut needs a control that can stay held down."))
                        }
                        options.repeatMode = .hold
                    } else if let interval = action.repeatIntervalMilliseconds ?? action.legacyRepeatInterval, translated.supportsInterval,
                              destination.supportsHold {
                        options.repeatMode = .interval(milliseconds: importInterval(interval, from: control, in: &result))
                    }
                }
                if options.repeatMode == .once, action.hasExplicitRepeat, !smoothRingScroll {
                    result.issues.append(Issue(source: control.title,
                        message: String(localized: "The original repetition does not apply to this mapping in Dial OSS."), kind: .adjusted))
                }
                if case .switchProfile(let target) = translated, target == .nextForApp || target == .previousForApp {
                    result.issues.append(Issue(source: control.title,
                        message: String(localized: "Dial OSS cycles application profiles by name."), kind: .adjusted))
                }
                result.rows.append(Row(source: control.title, sourceControl: control.diagramControl,
                                       destination: destination, action: translated, note: action.note,
                                       repeatMode: options.repeatMode))
                if options != MappingOptions() { result.options[destination] = options }
                return true
            } catch {
                result.issues.append(Issue(source: control.title, message: error.message, kind: .skipped))
                return false
            }
        }

        private func importInterval(_ interval: Int, from control: Control, in result: inout Placement) -> Int {
            let range = ButtonRepeatMode.intervalRange
            let milliseconds = min(max(interval, range.lowerBound), range.upperBound)
            if milliseconds != interval {
                result.issues.append(Issue(source: control.title,
                    message: String(localized: "The repeat interval was adjusted to \(milliseconds) ms."), kind: .adjusted))
            }
            return milliseconds
        }

        private func convert(_ action: Action, smoothRingScroll: Bool = false) throws(ConversionError) -> DialAction {
            if let field = action.malformedFields.first {
                throw ConversionError(String(localized: "Invalid Shuttle action field “\(field)”."))
            }
            let modifiers = action.modifierFlags.map(KeyboardModifiers.init(rawValue:))?.actionValue
            switch action.kind {
            case "none": return .none
            case "shortcut":
                guard let shortcut = action.shortcut else { throw ConversionError(String(localized: "The shortcut has no recorded key.")) }
                let label = shortcut.keyLabel.flatMap { $0.isEmpty ? nil : $0 } ?? "Key \(shortcut.keyCode)"
                let flags = KeyboardModifiers(rawValue: shortcut.modifiers).flags.rawValue
                return .shortcut(Shortcut(keyCode: shortcut.keyCode, modifiers: flags, keyName: label))
            case "scroll":
                guard let direction = ScrollDirection(rawValue: action.scrollDirection) else {
                    throw ConversionError(String(localized: "This scroll direction is unsupported."))
                }
                if smoothRingScroll { return .smoothScroll(direction, pixels: 48, modifiers: modifiers) }
                return .scroll(direction, lines: min(max(action.scrollLines, 1), 200), modifiers: modifiers)
            case "mouse":
                let clicks: [String: MouseClick] = [
                    "leftClick": .left, "rightClick": .right, "middleClick": .middle, "fourthClick": .fourth,
                    "fifthClick": .fifth, "doubleClick": .double, "tripleClick": .triple, "rightDoubleClick": .rightDouble,
                    "clickLock": .leftLock, "rightClickLock": .rightLock,
                ]
                guard let click = action.mouseAction.flatMap({ clicks[$0] }) else {
                    throw ConversionError(String(localized: "This mouse action is unsupported."))
                }
                return .mouse(click, modifiers: modifiers)
            case "modifier":
                guard let modifiers else { throw ConversionError(String(localized: "No supported modifier keys are assigned.")) }
                return .modifierHold(modifiers)
            case "system":
                guard let name = action.systemAction else { throw ConversionError(String(localized: "No system control is assigned.")) }
                let media: [String: MediaKey] = [
                    "volumeUp": .volumeUp, "volumeDown": .volumeDown, "mute": .mute, "playPause": .playPause,
                    "nextTrack": .next, "previousTrack": .previous,
                ]
                if let key = media[name] { return .media(key) }
                guard let system = SystemCommand(rawValue: name) else { throw ConversionError(String(localized: "This system control is unsupported.")) }
                return .system(system)
            case "typeText":
                guard let text = action.text, !text.isEmpty else { throw ConversionError(String(localized: "No text is assigned.")) }
                return .text(text)
            case "openApplication":
                guard let path = action.applicationPath, path.hasPrefix("/"), !path.contains("\0") else {
                    throw ConversionError(String(localized: "An installed macOS application is required."))
                }
                let url = URL(fileURLWithPath: path)
                guard url.pathExtension.caseInsensitiveCompare("app") == .orderedSame,
                      let application = resolveApplicationURL(url) else {
                    throw ConversionError(String(localized: "The application to open is unavailable."))
                }
                return .openApp(application)
            case "openWebsite":
                guard let address = action.websiteAddress, let url = DialAction.websiteURL(from: address) else {
                    throw ConversionError(String(localized: "The website needs a valid HTTP or HTTPS address."))
                }
                return .openWebsite(url.absoluteString)
            case "switchProfile":
                if let target = action.profileTarget {
                    if target.isEmpty { return .switchProfile(.automatic) }
                    guard let id = profileIDs[target.lowercased()] else {
                        throw ConversionError(String(localized: "The target profile is missing from this import."))
                    }
                    return .switchProfile(.profile(id))
                }
                return .switchProfile((action.profileSwitchDirection ?? 1) < 0 ? .previousForApp : .nextForApp)
            case "macro":
                guard let id = action.macroID, !id.isEmpty else { throw ConversionError(String(localized: "No macro is assigned.")) }
                return .macro(id)
            case "":
                throw ConversionError(String(localized: "This Shuttle action is unreadable."))
            default:
                throw ConversionError(String(localized: "Unsupported Shuttle action \(action.kind.prefix(100))."))
            }
        }

        private func importMacro(_ id: String) throws(ConversionError) {
            if let cached = converted[id] { _ = try cached.get(); return }
            guard let macro = macrosByID[id], !macro.groups.isEmpty else { throw ConversionError(String(localized: "The macro is missing or empty.")) }
            do {
                let groups = try macro.groups.enumerated().map { index, group throws(ConversionError) in
                    try group.enumerated().map { offset, step throws(ConversionError) in
                        do throws(ConversionError) {
                            return try convertStep(step)
                        } catch {
                            throw ConversionError(String(localized: "Macro “\(macro.name.prefix(100))”, group \(index + 1), step \(offset + 1) · \(error.message)"))
                        }
                    }
                }
                converted[id] = .success(DialMacro(id: id, name: macro.name, groups: groups))
            } catch {
                converted[id] = .failure(error)
                throw error
            }
        }

        private func convertStep(_ step: ShuttleSettingsBackup.Step) throws(ConversionError) -> MacroStep {
            let action = try convert(step.action)
            var result = MacroStep(action: action)
            guard result.isSupported else { throw ConversionError(String(localized: "This action cannot run inside a Dial OSS macro.")) }
            let delay = max(step.delayMilliseconds ?? 0, 0)
            let count = action.supportsInterval ? max(step.action.legacyRepeatCount ?? 1, 1) : 1
            let repeatInterval = max((step.action.legacyRepeatDelay ?? 0) / count, 0)
            guard MacroStep.delayRange.contains(delay), MacroStep.repetitionRange.contains(count),
                  count == 1 || MacroStep.delayRange.contains(repeatInterval) else {
                throw ConversionError(String(localized: "The macro delay or repeat count exceeds Dial OSS limits."))
            }
            result.delayMilliseconds = delay
            result.repeatCount = count
            result.repeatIntervalMilliseconds = count == 1 ? 0 : repeatInterval
            return result
        }
    }
}

private extension ShuttleSettingsBackup.Action {
    var usesSmoothRingScroll: Bool {
        kind == "scroll" && smoothShuttleScroll == true && repeatsWhileHeld && repeatIntervalMilliseconds == nil
    }

    var holdsShortcut: Bool { kind == "shortcut" && repeatsWhileHeld && legacyRepeatCount == -1 }

    var legacyRepeatInterval: Int? {
        guard let delay = legacyRepeatDelay, delay > 0 else { return nil }
        return max(1, delay / max(legacyRepeatCount ?? 1, 1))
    }

    var hasExplicitRepeat: Bool {
        (legacyRepeatCount ?? 1) > 1 || (repeatsWhileHeld &&
            (holdsShortcut || repeatIntervalMilliseconds != nil || legacyRepeatInterval != nil))
    }
}

private extension DialAction {
    var profileReference: String? {
        if case .switchProfile(.profile(let id)) = self { return id }
        return nil
    }

    var macroReference: String? {
        if case .macro(let id) = self { return id }
        return nil
    }
}

private extension ApplicationTarget {
    init(shuttleBundleID: String) {
        id = shuttleBundleID
        name = shuttleBundleID
        path = ""
    }
}
