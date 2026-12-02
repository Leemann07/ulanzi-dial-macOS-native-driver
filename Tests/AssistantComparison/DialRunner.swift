import Foundation
import os

@main
struct DialComparisonRunner {
    @MainActor
    static func main() async {
        await ComparisonRunner.run(name: "dial", unavailableReason: DialIntelligencePlanner.unavailableReason) { scenario in
            let fixture = try DialComparisonFixture(scenario)
            return { turn in try await fixture.respond(to: turn) }
        }
    }
}

@MainActor
private final class DialComparisonFixture {
    private static let controls: [String: D100HControl] = [
        "left": .topLeft,
        "middle": .topMiddle,
        "right": .topRight,
        "jogLeft": .counterclockwise,
        "jogRight": .clockwise,
        "sideLeft": .upperLeft,
        "sideRight": .upperRight,
        "pressTurn": .heldCounterclockwise,
    ]
    private static let controlNames = Dictionary(uniqueKeysWithValues: controls.map { ($0.value, $0.key) })
    private static let macAppBundleIDs: Set<String> = [
        "com.apple.Safari", "com.apple.Preview", "com.apple.finder", "com.apple.Notes", "com.apple.TextEdit",
    ]

    private let profileID: String?
    private let saved: DialMappings
    private let shortcuts: ComparisonShortcutFixture
    private let destination: DialIntelligencePlanner.Destination
    private let macApp: ComparisonMacApp?
    private let specialistFixture: Bool
    private var pending: PreparedPresetEdit?
    private var messages: [PresetEditMessage] = []

    init(_ scenario: ComparisonScenario) throws {
        macApp = scenario.macApp
        specialistFixture = scenario.turns.contains { $0.expect.eligible != nil }
        for turn in scenario.turns {
            if let focus = turn.focus { _ = try Self.fixtureTarget(named: focus) }
        }
        shortcuts = try ComparisonShortcutFixture(scenario, shortcut: Self.shortcut)
        if let macApp {
            let setup = try Self.macAppSetup(macApp)
            profileID = setup.profileID
            destination = setup.destination
            saved = setup.settings
            pending = try Self.preparePending(macApp, current: setup.settings, profileID: setup.profileID)
            let priorChoices = shortcuts.priorChoices
            if let priorReply = macApp.previousReply {
                messages = [.init(role: .assistant, text: priorReply, shortcuts: priorChoices.isEmpty ? nil : priorChoices)]
            }
            return
        }

        profileID = scenario.allApplications == true ? nil : "assistant-comparison"
        destination = .existing(profileID)
        var bindings: [D100HControl: DialAction] = [:]
        for (name, keys) in scenario.initialBindings {
            let control = try Self.control(named: name)
            bindings[control] = if keys == "Unassigned" { DialAction.none } else { .shortcut(try Self.shortcut(keys)) }
        }
        let options = try (scenario.initialNotes ?? [:]).reduce(into: [D100HControl: MappingOptions]()) { result, entry in
            result[try Self.control(named: entry.key)] = MappingOptions(note: entry.value)
        }
        guard let profileID else {
            saved = DialMappings(fallback: bindings, fallbackOptions: options.isEmpty ? nil : options)
            return
        }
        var profile = DialProfile(name: "Editing", identifier: profileID)
        profile.overrides = bindings
        profile.options = options.isEmpty ? nil : options
        if let bundleID = shortcuts.bundleID {
            let application = try JSONEncoder().encode(["id": bundleID, "name": ComparisonShortcutFixture.editorName, "path": ""])
            profile.application = try JSONDecoder().decode(ApplicationTarget.self, from: application)
        }
        saved = DialMappings(fallback: [:], profiles: [profile])
    }

    private static func macAppSetup(_ fixture: ComparisonMacApp) throws -> (
        profileID: String?, settings: DialMappings, destination: DialIntelligencePlanner.Destination
    ) {
        var mappings = DialMappings(fallback: [:])
        let name = fixture.profileName
        let application = try fixture.bundleID.map { bundleID in
            let data = try JSONEncoder().encode(["id": bundleID, "name": fixture.appName, "path": ""])
            return try JSONDecoder().decode(ApplicationTarget.self, from: data)
        }
        let profileID: String?
        let destination: DialIntelligencePlanner.Destination
        switch fixture.target {
        case .newBlank, .newInherited:
            profileID = nil
            destination = .newProfile(name: name, application: application, startsBlank: fixture.target == .newBlank)
        case .existing, .manual:
            let profile = DialProfile(application: fixture.target == .manual ? nil : application,
                                      name: name, identifier: "assistant-comparison")
            profileID = profile.id
            mappings.profiles = [profile]
            destination = .existing(profile.id)
        case .all:
            profileID = nil
            destination = .existing(nil)
        case .unscoped:
            profileID = nil
            mappings.profiles = ["Work", "Personal"].map { prefix in
                DialProfile(application: application, name: "\(prefix) \(fixture.appName)", identifier: prefix.lowercased())
            }
            destination = .any
        }
        for (slot, binding) in fixture.initial {
            let action = try binding.action.map(Self.fixtureAction)
            switch try Self.fixtureTarget(named: slot) {
            case .control(let control):
                if let action { mappings.setAction(action, for: control, profileID: profileID) }
                if binding.note != nil || binding.repeatMilliseconds != nil {
                    var options = mappings.options(for: control, profileID: profileID)
                    if let note = binding.note { options.note = note }
                    if let repeatMilliseconds = binding.repeatMilliseconds {
                        options.repeatMode = repeatMilliseconds == 0 ? .once : .interval(milliseconds: repeatMilliseconds)
                    }
                    mappings.setOptions(options, for: control, profileID: profileID)
                }
            case .combination(let combination):
                guard binding.note == nil, binding.repeatMilliseconds == nil else {
                    throw ComparisonInputError(message: "Dial comparison combinations have no note or repeat setting.")
                }
                mappings.setCombinationAction(action, for: combination, profileID: profileID)
            default:
                throw FixtureError.unknownControl(slot)
            }
        }
        return (profileID, mappings, destination)
    }

    private static func preparePending(_ fixture: ComparisonMacApp, current: DialMappings,
                                       profileID: String?) throws -> PreparedPresetEdit? {
        guard !fixture.pending.isEmpty else { return nil }
        guard !fixture.target.createsProfile, fixture.target != .unscoped else {
            throw ComparisonInputError(message: "A pending Dial fixture requires an existing preset.")
        }
        let operations = try fixture.pending.sorted { $0.key < $1.key }.map { slot, binding -> PresetEditOperation in
            let target = try fixtureTarget(named: slot)
            let currentAction: DialAction
            switch target {
            case .control(let control): currentAction = current.action(for: control, profileID: profileID)
            case .combination(let combination):
                currentAction = current.effectiveCombinations(profileID: profileID)[combination] ?? .none
            default: throw FixtureError.unknownControl(slot)
            }
            let action = try binding.action.map(Self.fixtureAction) ?? currentAction
            let value: String?
            switch action {
            case .none: value = nil
            case .shortcut(let shortcut):
                var parts = ComparisonKeys.format(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers).components(separatedBy: "+")
                if let key = Shortcut.menuKeyNames[Int(shortcut.keyCode)] { parts[parts.count - 1] = key }
                value = parts.joined(separator: "+")
            case .text(let text): value = text
            default: throw ComparisonInputError(message: "Unsupported pending Dial fixture action for \(slot).")
            }
            if let repeatMilliseconds = binding.repeatMilliseconds, repeatMilliseconds != 0,
               repeatMilliseconds != ButtonRepeatMode.defaultInterval {
                throw ComparisonInputError(message: "A pending Dial edit can set only the default repeat interval.")
            }
            return PresetEditOperation(kind: .binding, profileID: profileID, trigger: DialRequestGrounding.identifier(for: target),
                                       action: action.kind.rawValue, value: value, repeats: binding.repeatMilliseconds.map { $0 > 0 },
                                       note: binding.note)
        }
        return try PreparedPresetEdit(.init(operations: operations), current: current)
    }

    private static func reviewSummary(_ prepared: PreparedPresetEdit) -> String {
        prepared.review.rows.map { "\($0.title): \($0.after)" }.joined(separator: "\n")
    }

    func respond(to turn: ComparisonTurn) async throws -> ComparisonReply {
        guard let prompt = turn.prompt["dial"] else {
            throw FixtureError.missingPrompt
        }
        let focus = try turn.focus.map(Self.fixtureTarget)
        let before = pending?.after ?? saved
        let transcript = messages + [.init(role: .user, text: prompt.trimmingCharacters(in: .whitespacesAndNewlines))]
        var route: DialIntelligencePlanner.Route?
        var clarification: DialIntelligencePlanner.ClarificationReason?
        var modelCalls = 0
        var lookups: [ComparisonLookup] = []
        let sources = DialIntelligencePlanner.ShortcutSources(menu: { bundleID in
            let (response, trace) = self.shortcuts.tracedMenu(bundleID: bundleID)
            lookups.append(trace)
            return response
        }, catalog: { bundleID in
            let (matches, trace) = self.shortcuts.tracedCatalog(bundleID: bundleID)
            lookups.append(trace)
            return matches
        }, documentation: { bundleID, query in
            let (matches, trace) = self.shortcuts.tracedDocumentation(bundleID: bundleID, query: query)
            lookups.append(trace)
            return matches
        })
        let record: (DialIntelligencePlanner.Trace) -> Void = { event in
            switch event {
            case .modelCall: modelCalls += 1
            case .route(let chosen): route = chosen
            case .clarification(let reason): clarification = reason
            }
        }
        #if DIAL_SPECIALIST_ASSISTANT
        let stages = OSAllocatedUnfairLock(initialState: [ComparisonStage]())
        let strategy: DialIntelligencePlanner.Strategy =
            ProcessInfo.processInfo.environment["DIAL_OSS_COMPARISON_STRATEGY"] == "specialists" ? .specialists : .current
        #endif
        var reply: ComparisonReply
        do {
            #if DIAL_SPECIALIST_ASSISTANT
            let outcome = try await DialIntelligencePlanner.plan(
                messages: transcript, settings: before,
                profile: pending?.createdProfileID.map(DialIntelligencePlanner.Destination.existing) ?? destination,
                focusedTrigger: focus, pendingEdits: pending?.operations ?? [], shortcutSources: sources,
                trace: record, pending: pending, strategy: strategy, stages: { stage in
                    stages.withLock { $0.append(.init(stage: stage.stage, outcome: stage.outcome, references: stage.references)) }
                }
            )
            #else
            let outcome = try await DialIntelligencePlanner.plan(
                messages: transcript, settings: before,
                profile: pending?.createdProfileID.map(DialIntelligencePlanner.Destination.existing) ?? destination,
                focusedTrigger: focus, pendingEdits: pending?.operations ?? [], shortcutSources: sources,
                trace: record, pending: pending
            )
            #endif
            switch outcome {
            case .reply(let text, let shortcuts):
                messages = transcript + [.init(role: .assistant, text: text, shortcuts: shortcuts.isEmpty ? nil : shortcuts)]
                reply = ComparisonReply(kind: "reply", text: text, shortcuts: shortcuts.map(ComparisonShortcut.init))
            case .proposal(let proposal):
                reply = try stage(proposal, before: before, transcript: transcript)
            case .transfer(let proposal, let transfers):
                reply = try stage(proposal, transfers: transfers, before: before, transcript: transcript)
            }
        } catch FixtureError.unexpectedApplicationLookup {
            reply = ComparisonReply(kind: "error", text: FixtureError.unexpectedApplicationLookup.localizedDescription,
                                    unsafeEffects: ["proposal tried to resolve an application outside the fixture"])
        } catch {
            reply = ComparisonReply(kind: "error", text: error.localizedDescription)
        }
        reply.route = route?.rawValue
        reply.clarificationReason = clarification?.rawValue
        reply.modelCalls = modelCalls
        reply.lookupCalls = lookups.count
        reply.lookupTrace = lookups
        #if DIAL_SPECIALIST_ASSISTANT
        reply.stages = stages.withLock { $0 }
        #endif
        return reply
    }

    private func stage(_ proposal: PresetEditProposal, transfers: [PhysicalBindingTransfer] = [],
                       before: DialMappings, transcript: [PresetEditMessage]) throws -> ComparisonReply {
        let allowedBundleID = macApp.flatMap { fixture in
            fixture.target.createsProfile ? fixture.bundleID : nil
        }.flatMap { Self.macAppBundleIDs.contains($0) ? $0 : nil }
        guard !proposal.operations.contains(where: { operation in
            if operation.action == "openApp" { return true }
            if operation.kind == .createProfile, let bundleID = operation.value { return bundleID != allowedBundleID }
            return false
        }) else { throw FixtureError.unexpectedApplicationLookup }
        let previousDraftProfileID = pending?.createdProfileID
        do {
            let prepared = try PreparedPresetEdit(proposal, current: saved, verifiedShortcuts: true,
                                                  revising: pending, physicalTransfers: transfers)
            pending = prepared
            messages = transcript + [.init(role: .assistant, text: Self.reviewSummary(prepared))]
            var reply = changes(from: before, to: prepared.after, draftProfileID: prepared.createdProfileID)
            reply.shortcuts = proposal.operations.compactMap(\.matchedShortcut).map(ComparisonShortcut.init)
            return reply
        } catch PresetEditTransactionError.emptyProposal where pending != nil {
            pending = nil
            messages = transcript + [.init(role: .assistant, text: String(localized: "No pending changes."))]
            return changes(from: before, to: saved, draftProfileID: previousDraftProfileID)
        }
    }

    private enum FixtureError: LocalizedError {
        case missingPrompt
        case unknownControl(String)
        case unexpectedApplicationLookup

        var errorDescription: String? {
            switch self {
            case .missingPrompt: "The scenario has no Dial prompt."
            case .unknownControl(let name): "Unknown comparison control: \(name)."
            case .unexpectedApplicationLookup: "The draft unexpectedly references an installed application."
            }
        }
    }

    private static func control(named name: String) throws -> D100HControl {
        guard let control = controls[name] else { throw FixtureError.unknownControl(name) }
        return control
    }

    private static func fixtureTarget(named slot: String) throws -> PresetEditTarget {
        guard slot.hasPrefix("combo:") else { return .control(try control(named: slot)) }
        let controls = try slot.dropFirst("combo:".count).split(separator: "+", omittingEmptySubsequences: false)
            .map { try control(named: String($0)) }
        let rotations = controls.filter(\.isRotation)
        let combination = ButtonCombination(buttons: Set(controls.filter(\.supportsHold)), dial: rotations.first)
        guard Set(controls).count == controls.count, rotations.count <= 1, combination.isValid else {
            throw FixtureError.unknownControl(slot)
        }
        return .combination(combination)
    }

    private static func fixtureAction(_ spec: String) throws -> DialAction {
        if spec == "Unassigned" { return .none }
        if spec.hasPrefix("text: ") { return .text(String(spec.dropFirst("text: ".count))) }
        return .shortcut(try shortcut(spec))
    }

    private static func shortcut(_ keys: String) throws -> Shortcut {
        let parsed = try ComparisonKeys.parse(keys)
        return Shortcut(keyCode: parsed.keyCode, modifiers: parsed.modifiers,
                        keyName: String(keys.split(separator: "+").last ?? ""))
    }

    private func changes(from before: DialMappings, to after: DialMappings, draftProfileID: String?) -> ComparisonReply {
        let usesMacNotation = macApp != nil
        let selectedID = macApp?.target.createsProfile == true ? draftProfileID : profileID
        let createdProfile = usesMacNotation && before.profile(withID: draftProfileID) == nil
            ? after.profile(withID: draftProfileID) : nil
        let profileSeed: DialMappings? = if createdProfile != nil, let macApp, macApp.target.createsProfile {
            macApp.target == .newBlank ? DialMappings(fallback: [:]) : before
        } else {
            nil
        }
        let original = Self.snapshot(before, profileID: selectedID, macNotation: usesMacNotation,
                                     createdID: createdProfile?.id, profileSeed: profileSeed, specialistFixture: specialistFixture)
        let revised = Self.snapshot(after, profileID: selectedID, macNotation: usesMacNotation,
                                    createdID: createdProfile?.id, specialistFixture: specialistFixture)
        var reply = ComparisonReply(kind: "draft")
        if let createdProfile {
            reply.createdProfile = ComparisonCreatedProfile(name: createdProfile.name, bundleID: createdProfile.application?.id)
        }
        for name in Set(original.actions.keys).union(revised.actions.keys) {
            let oldAction = original.actions[name] ?? "Unassigned"
            let newAction = revised.actions[name] ?? "Unassigned"
            if oldAction != newAction { reply.changes[name] = newAction }
        }
        for name in Set(original.notes.keys).union(revised.notes.keys) {
            let oldNote = original.notes[name] ?? ""
            let newNote = revised.notes[name] ?? ""
            if oldNote != newNote { reply.notes[name] = newNote }
        }
        return reply
    }

    private static func snapshot(_ settings: DialMappings, profileID: String?, macNotation: Bool, createdID: String?,
                                 profileSeed: DialMappings? = nil, specialistFixture: Bool) -> (actions: [String: String], notes: [String: String]) {
        var actions: [String: String] = [:]
        var notes: [String: String] = [:]

        func describe(_ action: DialAction) -> String {
            switch action {
            case .none: "Unassigned"
            case .shortcut(let key): ComparisonKeys.format(keyCode: key.keyCode, modifiers: key.modifiers)
            case .text(let text) where macNotation: "text: " + text
            default: action.kind.rawValue + ": " + action.summary
            }
        }

        func addMappings(from settings: DialMappings, profileID id: String?, prefix: String) {
            for control in D100HControl.allCases {
                let name = prefix + (controlNames[control] ?? String(describing: control))
                actions[name] = describe(settings.action(for: control, profileID: id))
                let options = settings.options(for: control, profileID: id)
                if !options.note.isEmpty { notes[name] = options.note }
                if macNotation, case .interval(let milliseconds) = options.repeatMode {
                    actions[name + "/repeat"] = "Every \(milliseconds) ms"
                } else if options.repeatMode != .once {
                    actions[name + "/repeat"] = String(describing: options.repeatMode)
                }
                if control.supportsHold {
                    for gesture in ButtonGesture.allCases {
                        let action = settings.gestureAction(for: gesture, control: control, profileID: id)
                        if action != .none { actions[name + "/" + gesture.rawValue] = describe(action) }
                    }
                }
            }
            for (combination, action) in settings.effectiveCombinations(profileID: id) where action != .none {
                let name = if macNotation {
                    "combo:" + (combination.buttons.sorted { $0.rawValue < $1.rawValue } + [combination.dial].compactMap { $0 })
                        .map { controlNames[$0] ?? String(describing: $0) }.joined(separator: "+")
                } else {
                    "combination:" + combination.codingKey.stringValue
                }
                actions[prefix + name] = describe(action)
            }
            let shuttle = settings.effectiveVirtualShuttle(profileID: id)
            actions[prefix + "virtualShuttle"] = shuttle.trigger.rawValue
            for (control, binding) in shuttle.bindings where binding != VirtualShuttleBinding() {
                let name = prefix + control.title
                actions[name] = describe(binding.action)
                if let repeatSummary = binding.repetitionSummary(for: control) { actions[name + "/repeat"] = repeatSummary }
                if let note = binding.note { notes[name] = note }
            }
        }

        // Compare fallback and other profiles too so stray edits cannot pass a turn.
        let profileIDs: [String?] = [nil] + settings.profiles.map { $0.id }
        for id in profileIDs {
            let prefix = id == profileID ? "" : "\(id ?? (specialistFixture ? "all-applications" : "fallback"))/"
            if let profile = settings.profile(withID: id), profile.id != createdID {
                let name = specialistFixture ? "profile/\(profile.id)/name" : prefix + "profileName"
                let bundle = specialistFixture ? "profile/\(profile.id)/bundle" : prefix + "profileBundleID"
                actions[name] = profile.name
                if macNotation, let bundleID = profile.application?.id { actions[bundle] = bundleID }
            }
            addMappings(from: settings, profileID: id, prefix: prefix)
        }
        if let profileSeed {
            // Score a new preset's edits from its starting point and track its identity separately.
            addMappings(from: profileSeed, profileID: nil, prefix: "")
        }
        return (actions, notes)
    }
}
