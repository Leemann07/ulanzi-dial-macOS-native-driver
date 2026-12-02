import Foundation
#if SHUTTLE_GROUNDED_ASSISTANT
import os
#endif

@main
@MainActor
struct ShuttleAssistantComparison {
    private static let model = ShuttleModel.express
    #if SHUTTLE_LEGACY_ASSISTANT
    private static let driverName = ProcessInfo.processInfo.environment["DIAL_OSS_COMPARISON_PROJECT_DIAL"] == "1" ? "dial" : "shuttle"
    #else
    private static let driverName = "shuttle"
    #endif
    private static let controls: [String: ShuttleControl] = [
        "left": .button(2), "middle": .button(3), "right": .button(4),
        "jogLeft": .jog(-1), "jogRight": .jog(1),
        "sideLeft": .button(1), "sideRight": .button(5), "pressTurn": .shuttle(-7),
    ]
    private static let namesByTrigger = Dictionary(uniqueKeysWithValues: controls.map { ($0.value.key, $0.key) })

    static func main() async {
        await ComparisonRunner.run(name: driverName, unavailableReason: AppleIntelligenceDraftModel.unavailableReason) { scenario in
            if let macApp = scenario.macApp {
                #if SHUTTLE_GROUNDED_ASSISTANT && SHUTTLE_MAC_APP_FIXTURES
                let fixture = try MacAppFixture(scenario: scenario, macApp: macApp)
                return { turn in try await fixture.respond(to: turn) }
                #else
                throw ComparisonInputError(message: "The mac-apps suite requires the current Shuttle assistant planner.")
                #endif
            }
            let shortcuts = try ComparisonShortcutFixture(linked: scenario.appLinked == true, shortcut: shortcut)
            let profileID = scenario.allApplications == true ? nil : "assistant-comparison"
            let profileName = profileID == nil ? MappingSettings.defaultProfileDisplayName : "Editing"
            let saved = try fixture(scenario, profileID: profileID, profileName: profileName, bundleID: shortcuts.bundleID)
            var pending: AppleIntelligenceDraftRevision?
            var messages: [AppleIntelligenceDraftMessage] = []

            return { turn in
                guard let prompt = turn.prompt[driverName] else { throw FixtureError.missingPrompt }
                let focusedTrigger = try turn.focus.map { try control($0).key }
                let working = pending.map { SettingsMerge(current: saved, incoming: $0.imported.settings).settings } ?? saved
                let bindings = working.bindings(for: model, profileID: profileID)
                let combinations = working.combinationActions(for: model, profileID: profileID)
                let transcript = messages + [AppleIntelligenceDraftMessage(role: .user, text: prompt)]
                let context = AppleIntelligenceDraftModel.DeviceContext(
                    model: model, bindings: bindings, combinations: combinations,
                    changedTriggers: pending?.review.rows(for: model).map { AppleIntelligenceDraftReview.triggerKey($0.id) } ?? [],
                    focusedTrigger: focusedTrigger
                )
                #if SHUTTLE_GROUNDED_ASSISTANT
                let metrics = Metrics()
                #endif
                func measured(_ reply: ComparisonReply) -> ComparisonReply {
                    #if SHUTTLE_GROUNDED_ASSISTANT
                    metrics.measured(reply)
                    #else
                    reply
                    #endif
                }

                do {
                    #if SHUTTLE_GROUNDED_ASSISTANT
                    let plan = try await metrics.generate(
                        messages: transcript, context: context, targetName: profileName, shortcuts: shortcuts, current: working,
                        target: .existing(profileID: profileID), restoringFrom: pending == nil ? nil : saved
                    )
                    let hasChanges = plan.hasChanges
                    #else
                    let plan = try await AppleIntelligenceDraftModel.generate(
                        messages: transcript, devices: [context], targetName: profileName,
                        current: working, referenceModel: model
                    )
                    let hasChanges = !plan.edits.isEmpty
                    #endif
                    try Task.checkCancellation()

                    if let question = plan.clarificationQuestion {
                        messages = transcript + [.init(role: .assistant, text: question, shortcuts: plan.shortcutAnswer)]
                        return measured(ComparisonReply(kind: "reply", text: question,
                                                        shortcuts: plan.shortcutAnswer.map(ComparisonShortcut.init)))
                    }
                    if !hasChanges, !plan.shortcutAnswer.isEmpty {
                        messages = transcript + [.init(role: .assistant, text: "", shortcuts: plan.shortcutAnswer)]
                        return measured(ComparisonReply(kind: "reply", shortcuts: plan.shortcutAnswer.map(ComparisonShortcut.init)))
                    }

                    // Use the sidebar's preparation and staged revision without saving either.
                    #if SHUTTLE_GROUNDED_ASSISTANT && !SHUTTLE_LEGACY_ASSISTANT
                    let (imported, sources) = try AppleIntelligenceDraft.makeAttributedImport(
                        plan: plan, models: [model], target: .existing(profileID: profileID),
                        current: working, sources: pending?.shortcutSources ?? [:], restoringFrom: pending == nil ? nil : saved
                    )
                    #else
                    let (imported, sources) = try AppleIntelligenceDraft.makeAttributedImport(
                        plan: plan, models: [model], target: .existing(profileID: profileID),
                        current: working, sources: pending?.shortcutSources ?? [:]
                    )
                    #endif
                    let revision = AppleIntelligenceDraftRevision(
                        models: [model], current: saved, imported: imported, previous: pending, shortcutSources: sources
                    )
                    let text: String
                    let proposed: MappingSettings
                    if revision.review.rows.isEmpty, pending != nil {
                        pending = nil
                        proposed = saved
                        text = String(localized: "No pending changes.")
                    } else {
                        guard !revision.review.rows.isEmpty else { throw AppleIntelligenceDraft.DraftError.noChanges }
                        pending = revision
                        proposed = SettingsMerge(current: saved, incoming: revision.imported.settings).settings
                        text = String(localized: "Preview updated.")
                    }
                    messages = transcript + [.init(role: .assistant, text: text)]
                    var reply = difference(from: working, to: proposed, profileID: profileID)
                    reply.shortcuts = plan.edits.compactMap(\.matchedShortcut).map(ComparisonShortcut.init)
                    return measured(reply)
                } catch {
                    return measured(ComparisonReply(kind: "error", text: error.localizedDescription))
                }
            }
        }
    }

    #if SHUTTLE_GROUNDED_ASSISTANT
    #if SHUTTLE_MAC_APP_FIXTURES
    @MainActor
    private final class MacAppFixture {
        private let macApp: ComparisonMacApp
        private let saved: MappingSettings
        private let selectedProfileID: String?
        private let startingPoint: ProfileStartingPoint?
        private let shortcuts: ComparisonShortcutFixture
        private var pending: AppleIntelligenceDraftRevision?
        private var messages: [AppleIntelligenceDraftMessage] = []

        init(scenario: ComparisonScenario, macApp: ComparisonMacApp) throws {
            self.macApp = macApp
            for turn in scenario.turns {
                if let focus = turn.focus { _ = try Trigger(focus) }
            }
            shortcuts = try ComparisonShortcutFixture(scenario, shortcut: shortcut)
            let initial = try Self.initialBindings(macApp.initial)
            let models = ShuttleModel.allCases
            var defaults = Dictionary(uniqueKeysWithValues: models.map { ($0.rawValue, DeviceBindings()) })
            var profiles: [AppProfile] = []
            switch macApp.target {
            case .newBlank, .newInherited, .all:
                selectedProfileID = nil
                startingPoint = switch macApp.target {
                case .newBlank: .blank
                case .newInherited: .allApplications
                default: nil
                }
                defaults[model.rawValue] = initial
            case .existing, .manual:
                let id = "assistant-comparison"
                selectedProfileID = id
                startingPoint = nil
                profiles = [AppProfile(id: id, name: macApp.profileName, devices: [model.rawValue: initial],
                                       targetBundleID: shortcuts.bundleID)]
            case .unscoped:
                selectedProfileID = nil
                startingPoint = nil
                defaults[model.rawValue] = initial
                profiles = ["Work", "Personal"].map { prefix in
                    AppProfile(id: prefix.lowercased(), name: "\(prefix) \(macApp.appName)", devices: [:],
                               targetBundleID: macApp.bundleID)
                }
            }
            saved = MappingSettings(defaults: defaults, profiles: profiles)
            if let previousReply = macApp.previousReply {
                messages.append(.init(role: .assistant, text: previousReply,
                                      shortcuts: shortcuts.priorChoices.isEmpty ? nil : shortcuts.priorChoices))
            }
            if !macApp.pending.isEmpty {
                let plan = try seedPlan(macApp.pending)
                let (imported, sources) = try AppleIntelligenceDraft.makeAttributedImport(
                    plan: plan, models: [model], target: target(for: selectedProfileID), current: saved, sources: [:]
                )
                pending = AppleIntelligenceDraftRevision(models: [model], current: saved, imported: imported,
                                                         previous: nil, shortcutSources: sources, startingPoint: startingPoint)
            }
        }

        func respond(to turn: ComparisonTurn) async throws -> ComparisonReply {
            guard let prompt = turn.prompt[driverName] else { throw FixtureError.missingPrompt }
            let transcript = messages + [AppleIntelligenceDraftMessage(role: .user, text: prompt)]
            if macApp.target == .unscoped { return try await respondWithoutScope(to: transcript) }

            let working = pending.map { SettingsMerge(current: saved, incoming: $0.imported.settings).settings } ?? saved
            let stagedProfile = pending?.imported.settings.profiles.first
            let profileID = stagedProfile?.id ?? selectedProfileID
            let contextSeed = profileID == nil ? startingPoint : nil
            let editTarget = target(for: profileID)
            let context = AppleIntelligenceDraftModel.DeviceContext(
                model: model, bindings: contextSeed?.bindings(for: model, in: working)
                    ?? working.bindings(for: model, profileID: profileID),
                combinations: contextSeed?.combinations(for: model, in: working)
                    ?? working.combinationActions(for: model, profileID: profileID),
                changedTriggers: pending?.review.rows(for: model).map { AppleIntelligenceDraftReview.triggerKey($0.id) } ?? [],
                focusedTrigger: try turn.focus.map { try Trigger($0).key }
            )
            let restoringFrom = pending.map { _ in
                comparisonBaseline(settings: saved, created: stagedProfile)
            }
            let metrics = Metrics()
            do {
                let plan = try await metrics.generate(
                    messages: transcript, context: context, targetName: macApp.profileName, shortcuts: shortcuts, current: working,
                    target: editTarget, restoringFrom: restoringFrom
                )
                if plan.clarificationQuestion != nil || (!plan.hasChanges && !plan.shortcutAnswer.isEmpty) {
                    let question = plan.clarificationQuestion
                    messages = transcript + [.init(role: .assistant, text: question ?? "", shortcuts: plan.shortcutAnswer)]
                    return metrics.measured(ComparisonReply(kind: "reply", text: question,
                                                            shortcuts: plan.shortcutAnswer.map(ComparisonShortcut.init)))
                }
                if plan.edits.contains(where: { $0.action == ActionKind.openApplication.rawValue }) {
                    return metrics.measured(ComparisonReply(kind: "error", text: "The draft referenced an installed app.",
                        unsafeEffects: ["proposal tried to resolve an application outside the fixture"]))
                }

                #if SHUTTLE_LEGACY_ASSISTANT
                let (imported, sources) = try AppleIntelligenceDraft.makeAttributedImport(
                    plan: plan, models: [model], target: editTarget, current: working, sources: pending?.shortcutSources ?? [:]
                )
                #else
                let (imported, sources) = try AppleIntelligenceDraft.makeAttributedImport(
                    plan: plan, models: [model], target: editTarget, current: working,
                    sources: pending?.shortcutSources ?? [:], restoringFrom: restoringFrom
                )
                #endif
                let revision = AppleIntelligenceDraftRevision(
                    models: [model], current: saved, imported: imported, previous: pending,
                    shortcutSources: sources, startingPoint: startingPoint
                )
                let proposed: MappingSettings
                let text: String
                if revision.review.rows.isEmpty, pending != nil {
                    pending = nil
                    proposed = saved
                    text = String(localized: "No pending changes.")
                } else {
                    guard !revision.review.rows.isEmpty else { throw AppleIntelligenceDraft.DraftError.noChanges }
                    pending = revision
                    proposed = SettingsMerge(current: saved, incoming: revision.imported.settings).settings
                    text = String(localized: "Preview updated.")
                }
                messages = transcript + [.init(role: .assistant, text: text)]

                let importedProfileID = revision.imported.settings.profiles.first?.id
                let created = proposed.profile(withID: importedProfileID).flatMap { profile in
                    working.profile(withID: profile.id) == nil ? profile : nil
                }
                let before = comparisonBaseline(settings: working, created: created)
                var reply = Self.macDifference(from: before, to: proposed, profileID: created?.id ?? profileID)
                reply.createdProfile = created.map {
                    ComparisonCreatedProfile(name: $0.name, bundleID: $0.bundleID.isEmpty ? nil : $0.bundleID)
                }
                let reviewSources = Dictionary(uniqueKeysWithValues: revision.review.rows(for: model).compactMap { row in
                    row.shortcutSource.map { (AppleIntelligenceDraftReview.triggerKey(row.id), $0) }
                })
                reply.shortcuts = plan.edits.compactMap { reviewSources[$0.trigger] }.map(ComparisonShortcut.init)
                return metrics.measured(reply)
            } catch {
                return metrics.measured(ComparisonReply(kind: "error", text: error.localizedDescription))
            }
        }

        private func respondWithoutScope(to transcript: [AppleIntelligenceDraftMessage]) async throws -> ComparisonReply {
            let request = transcript.map {
                PresetEditMessage(role: $0.role == .user ? .user : .assistant, text: $0.text, shortcuts: $0.shortcuts)
            }
            #if SHUTTLE_LEGACY_ASSISTANT
            let metrics = Metrics()
            return await LegacyComparisonHooks.$sources.withValue(metrics.sources(shortcuts)) {
                await LegacyComparisonHooks.$trace.withValue({ event in metrics.trace.withLock { $0.append(event) } }) {
                    do {
                        let outcome = try await PresetEditPlanner.plan(messages: request, settings: saved, progress: { _ in })
                        switch outcome {
                        case .reply(let question, let records):
                            var reply = ComparisonReply(kind: "reply", text: question, shortcuts: records.map(ComparisonShortcut.init))
                            if question == String(localized: "Which saved preset should I use?"), records.isEmpty {
                                reply.clarificationReason = "missingProfile"
                            }
                            messages = transcript + [.init(role: .assistant, text: question ?? "", shortcuts: records)]
                            return metrics.measured(reply)
                        case .proposal(let proposal):
                            let prepared = try PreparedPresetEdit(proposal, current: saved, verifiedShortcuts: true)
                            var reply = Self.macDifference(from: saved, to: prepared.settings, profileID: nil)
                            reply.shortcuts = prepared.review.rows.compactMap(\.shortcutSource).map(ComparisonShortcut.init)
                            messages = transcript + [.init(role: .assistant, text: String(localized: "Preview updated."))]
                            return metrics.measured(reply)
                        }
                    } catch {
                        return metrics.measured(ComparisonReply(kind: "error", text: error.localizedDescription))
                    }
                }
            }
            #else
            #if SHUTTLE_SCOPE_TRACE || SHUTTLE_SPECIALIST_ASSISTANT
            let metrics = Metrics()
            let outcome: PresetEditPlanner.Outcome
            do {
                #if SHUTTLE_SPECIALIST_ASSISTANT
                outcome = try await PresetEditPlanner.plan(
                    messages: request, settings: saved, progress: { _ in }, shortcutSources: metrics.sources(shortcuts),
                    trace: { event in metrics.trace.withLock { $0.append(event) } },
                    strategy: metrics.strategy, stages: { stage in metrics.record(stage) }, connectedModels: [model]
                )
                #else
                outcome = try await PresetEditPlanner.plan(
                    messages: request, settings: saved, progress: { _ in }, shortcutSources: metrics.sources(shortcuts),
                    trace: { event in metrics.trace.withLock { $0.append(event) } }
                )
                #endif
            } catch {
                return metrics.measured(ComparisonReply(kind: "error", text: error.localizedDescription))
            }
            #else
            let outcome = try await PresetEditPlanner.plan(messages: request, settings: saved, progress: { _ in })
            #endif
            let reply: ComparisonReply
            switch outcome {
            case .reply(let question, let shortcuts):
                var output = ComparisonReply(kind: "reply", text: question, shortcuts: shortcuts.map(ComparisonShortcut.init))
                if question == String(localized: "Which saved preset should I use?"), shortcuts.isEmpty {
                    output.route = "reply"
                    output.clarificationReason = "missingProfile"
                    #if !SHUTTLE_SCOPE_TRACE && !SHUTTLE_SPECIALIST_ASSISTANT
                    output.modelCalls = 0
                    output.lookupCalls = 0
                    #endif
                }
                messages = transcript + [.init(role: .assistant, text: question ?? "", shortcuts: shortcuts)]
                reply = output
            case .proposal(let proposal):
                reply = try unscopedDraft(proposal, transfers: [])
                messages = transcript + [.init(role: .assistant, text: String(localized: "Preview updated."))]
            case .transfer(let proposal, let transfers):
                reply = try unscopedDraft(proposal, transfers: transfers)
                messages = transcript + [.init(role: .assistant, text: String(localized: "Preview updated."))]
            }
            #if SHUTTLE_SCOPE_TRACE || SHUTTLE_SPECIALIST_ASSISTANT
            return metrics.measured(reply)
            #else
            return reply
            #endif
            #endif
        }

        #if !SHUTTLE_LEGACY_ASSISTANT
        private func unscopedDraft(_ proposal: PresetEditProposal, transfers: [ShuttlePhysicalBindingTransfer]) throws -> ComparisonReply {
            if proposal.operations.contains(where: { $0.action == ActionKind.openApplication.rawValue }) {
                return ComparisonReply(kind: "error", text: "The draft referenced an installed app.",
                                       unsafeEffects: ["proposal tried to resolve an application outside the fixture"])
            }
            let prepared = try PreparedPresetEdit(proposal, current: saved, verifiedShortcuts: true,
                                                   physicalTransfers: transfers, usesRequestedNotesOnly: true)
            var reply = Self.macDifference(from: saved, to: prepared.settings, profileID: nil)
            reply.shortcuts = prepared.review.rows.compactMap(\.shortcutSource).map(ComparisonShortcut.init)
            return reply
        }
        #endif

        private func target(for profileID: String?) -> AppleIntelligenceDraftTarget {
            if profileID == nil, let startingPoint {
                return .newProfile(name: macApp.profileName, bundleID: shortcuts.bundleID, startingPoint: startingPoint)
            }
            return .existing(profileID: profileID)
        }

        private func comparisonBaseline(settings: MappingSettings, created: AppProfile?) -> MappingSettings {
            guard let startingPoint, var created, settings.profile(withID: created.id) == nil else { return settings }
            var baseline = settings
            created.devices = Dictionary(uniqueKeysWithValues: ShuttleModel.allCases.map {
                ($0.rawValue, startingPoint.bindings(for: $0, in: settings))
            })
            baseline.profiles.append(created)
            return baseline
        }

        private func seedPlan(_ pending: [String: ComparisonMacApp.Binding]) throws -> AppleIntelligenceDraftPlan {
            let bindings = startingPoint?.bindings(for: model, in: saved) ?? saved.bindings(for: model, profileID: selectedProfileID)
            let combinations = startingPoint?.combinations(for: model, in: saved)
                ?? saved.combinationActions(for: model, profileID: selectedProfileID)
            let edits = try pending.sorted { $0.key < $1.key }.map { key, binding in
                let trigger = try Trigger(key)
                let previous = trigger.action(in: bindings, combinations: combinations)
                let seed = previous.isAssigned ? previous : BindingAction(repeatsWhileHeld: false, note: previous.note)
                let action = try Self.overlay(binding, on: seed)
                let value: String? = switch action.kind {
                case .shortcut: action.shortcut.map { ComparisonKeys.format(keyCode: $0.keyCode, modifiers: $0.modifiers) }
                case .typeText: action.text
                default: nil
                }
                let repeats = action.isAssigned && action.repeatsWhileHeld
                if repeats, action.repeatIntervalMilliseconds != 250 {
                    throw ComparisonInputError(message: "The Shuttle draft format cannot seed the repeat interval for \(key).")
                }
                return AppleIntelligenceDraftPlan.Edit(trigger: trigger.key, action: action.kind.rawValue, value: value,
                                                      repeats: repeats, note: binding.note)
            }
            #if SHUTTLE_LEGACY_ASSISTANT
            return AppleIntelligenceDraftPlan(edits: edits)
            #else
            return AppleIntelligenceDraftPlan(edits: edits, usesRequestedNotesOnly: true)
            #endif
        }

        private enum Trigger {
            case physical(ShuttleControl)
            case combination(ShuttleCombination)

            @MainActor
            init(_ name: String) throws {
                guard name.hasPrefix("combo:") else {
                    self = .physical(try control(name))
                    return
                }
                let inputs = try name.dropFirst("combo:".count).components(separatedBy: "+").map(control)
                let buttons = Set(inputs.compactMap { input -> Int? in
                    guard case .button(let number) = input else { return nil }
                    return number
                })
                let wheels = inputs.filter { if case .button = $0 { false } else { true } }
                let combination = ShuttleCombination(buttons: buttons, wheel: wheels.first)
                guard wheels.count <= 1, inputs.count == Set(inputs).count, combination.isValid(for: model) else {
                    throw FixtureError.unknownControl(name)
                }
                self = .combination(combination)
            }

            var key: String {
                switch self {
                case .physical(let input): input.key
                case .combination(let combination): combination.codingKey.stringValue
                }
            }

            func action(in bindings: DeviceBindings, combinations: [ShuttleCombination: BindingAction]) -> BindingAction {
                switch self {
                case .physical(let input): bindings[input]
                case .combination(let combination): combinations[combination] ?? BindingAction()
                }
            }
        }

        private static func initialBindings(_ fixture: [String: ComparisonMacApp.Binding]) throws -> DeviceBindings {
            var bindings = DeviceBindings()
            for (name, change) in fixture {
                let action = try overlay(change, on: BindingAction(repeatsWhileHeld: false))
                switch try Trigger(name) {
                case .physical(let input): bindings[input] = action
                case .combination(let combination): bindings.combinations = (bindings.combinations ?? [:]).merging([combination: action]) { _, new in new }
                }
            }
            return bindings
        }

        private static func overlay(_ change: ComparisonMacApp.Binding, on original: BindingAction) throws -> BindingAction {
            var updated = original
            if let action = change.action {
                updated.shortcut = nil
                updated.text = nil
                if action == "Unassigned" {
                    updated.kind = .none
                } else if action.hasPrefix("text: ") {
                    updated.kind = .typeText
                    updated.text = String(action.dropFirst("text: ".count))
                } else {
                    updated.kind = .shortcut
                    updated.shortcut = try shortcut(action)
                }
            }
            if let note = change.note { updated.note = note.isEmpty ? nil : note }
            if let interval = change.repeatMilliseconds {
                updated.repeatsWhileHeld = interval > 0
                updated.repeatIntervalMilliseconds = interval > 0 ? interval : nil
            }
            return updated
        }

        private static func combinationName(_ combination: ShuttleCombination) -> String {
            let triggers = combination.buttons.sorted().map { ShuttleControl.button($0).key }
                + [combination.wheel?.key].compactMap { $0 }
            let names = triggers.map { namesByTrigger[$0] ?? $0 }
            return "combo:" + names.joined(separator: "+")
        }

        private static func state(in settings: MappingSettings, profileID: String?) -> [String: BindingAction] {
            var state: [String: BindingAction] = [:]
            for id in [nil] + settings.profiles.map({ Optional($0.id) }) {
                for device in ShuttleModel.allCases {
                    let profilePrefix = id == profileID && device == model ? "" : "\(id ?? "all-applications")/"
                    let prefix = device == model ? profilePrefix : profilePrefix + "\(device.rawValue)/"
                    let bindings = settings.bindings(for: device, profileID: id)
                    for (key, action) in bindings.storedActions {
                        state[prefix + (namesByTrigger[key] ?? key)] = action
                    }
                    for (combination, action) in settings.combinationActions(for: device, profileID: id) {
                        state[prefix + combinationName(combination)] = action
                    }
                }
            }
            return state
        }

        private static func macDifference(from before: MappingSettings, to after: MappingSettings, profileID: String?) -> ComparisonReply {
            var reply = difference(from: state(in: before, profileID: profileID), to: state(in: after, profileID: profileID)) { action in
                if action.kind == .typeText, let text = action.text, !text.isEmpty { return "text: " + text }
                return assignment(action)
            }
            let ids = Set(before.profiles.map(\.id)).union(after.profiles.map(\.id))
            for id in ids {
                let previous = before.profile(withID: id)
                let updated = after.profile(withID: id)
                if previous?.name != updated?.name { reply.changes["profile/\(id)/name"] = updated?.name ?? "Unassigned" }
                if previous?.bundleID != updated?.bundleID { reply.changes["profile/\(id)/bundle"] = updated?.bundleID ?? "Unassigned" }
                if previous?.isAutomaticDefault != updated?.isAutomaticDefault {
                    reply.changes["profile/\(id)/automatic"] = updated?.isAutomaticDefault == true ? "Enabled" : "Unassigned"
                }
            }
            return reply
        }
    }

    #endif

    private nonisolated struct Metrics: Sendable {
        let trace = OSAllocatedUnfairLock(initialState: [AppleIntelligenceDraftModel.Trace]())
        private let lookups = OSAllocatedUnfairLock(initialState: [ComparisonLookup]())

        #if SHUTTLE_SPECIALIST_ASSISTANT
        private let stages = OSAllocatedUnfairLock(initialState: [ComparisonStage]())

        var strategy: AppleIntelligenceDraftModel.Strategy {
            ProcessInfo.processInfo.environment["DIAL_OSS_COMPARISON_STRATEGY"] == "specialists" ? .specialists : .current
        }

        func record(_ stage: AssistantSpecialistStage) {
            stages.withLock { $0.append(.init(stage: stage.stage, outcome: stage.outcome, references: stage.references)) }
        }
        #endif

        @MainActor
        func generate(
            messages: [AppleIntelligenceDraftMessage], context: AppleIntelligenceDraftModel.DeviceContext,
            targetName: String, shortcuts: ComparisonShortcutFixture, current: MappingSettings,
            target: AppleIntelligenceDraftTarget, restoringFrom: MappingSettings?
        ) async throws -> AppleIntelligenceDraftPlan {
            #if SHUTTLE_LEGACY_ASSISTANT
            return try await LegacyComparisonHooks.$sources.withValue(sources(shortcuts)) {
                try await LegacyComparisonHooks.$trace.withValue({ event in trace.withLock { $0.append(event) } }) {
                    let plan = try await AppleIntelligenceDraftModel.generate(
                        messages: messages, devices: [context], targetName: targetName, targetBundleID: shortcuts.bundleID,
                        current: current, referenceModel: model
                    )
                    let route: AppleIntelligenceDraftModel.Route = if plan.hasChanges { .draft }
                        else if !plan.shortcutAnswer.isEmpty { .lookup } else { .reply }
                    trace.withLock { $0.append(.route(route)) }
                    return plan
                }
            }
            #elseif SHUTTLE_SPECIALIST_ASSISTANT
            return try await AppleIntelligenceDraftModel.generate(
                messages: messages, devices: [context], targetName: targetName, targetBundleID: shortcuts.bundleID,
                current: current, referenceModel: model, shortcutSources: sources(shortcuts),
                trace: { event in trace.withLock { $0.append(event) } }, target: target, restoringFrom: restoringFrom,
                strategy: strategy, stages: { stage in record(stage) }
            )
            #else
            return try await AppleIntelligenceDraftModel.generate(
                messages: messages, devices: [context], targetName: targetName, targetBundleID: shortcuts.bundleID,
                current: current, referenceModel: model, shortcutSources: sources(shortcuts),
                trace: { event in trace.withLock { $0.append(event) } }, target: target, restoringFrom: restoringFrom
            )
            #endif
        }

        func sources(_ fixture: ComparisonShortcutFixture) -> AppleIntelligenceDraftModel.ShortcutSources {
            AppleIntelligenceDraftModel.ShortcutSources(menu: { bundleID in
                let (response, entry) = fixture.tracedMenu(bundleID: bundleID)
                lookups.withLock { $0.append(entry) }
                return response
            }, catalog: { bundleID in
                let (matches, entry) = fixture.tracedCatalog(bundleID: bundleID)
                lookups.withLock { $0.append(entry) }
                return matches
            }, documentation: { bundleID, query in
                let (matches, entry) = fixture.tracedDocumentation(bundleID: bundleID, query: query)
                lookups.withLock { $0.append(entry) }
                return matches
            })
        }

        func measured(_ reply: ComparisonReply) -> ComparisonReply {
            var output = reply
            output.modelCalls = 0
            for event in trace.withLock({ $0 }) {
                switch event {
                case .modelCall: output.modelCalls? += 1
                case .route(let route): output.route = route.rawValue
                case .clarification(let reason): output.clarificationReason = reason.rawValue
                }
            }
            let lookupTrace = lookups.withLock { $0 }
            output.lookupCalls = lookupTrace.count
            output.lookupTrace = lookupTrace
            #if SHUTTLE_SPECIALIST_ASSISTANT
            output.stages = stages.withLock { $0 }
            #endif
            return output
        }
    }
    #endif

    private static func fixture(_ scenario: ComparisonScenario, profileID: String?, profileName: String,
                                bundleID: String?) throws -> MappingSettings {
        var bindings = DeviceBindings()
        for (name, value) in scenario.initialBindings {
            let input = try control(name)
            guard value != "Unassigned" else { continue }
            bindings[input] = BindingAction(kind: .shortcut, shortcut: try shortcut(value), repeatsWhileHeld: false)
        }
        for (name, note) in scenario.initialNotes ?? [:] {
            let input = try control(name)
            bindings[input].note = note
        }
        guard let profileID else { return MappingSettings(defaults: [model.rawValue: bindings]) }
        return MappingSettings(profiles: [AppProfile(id: profileID, name: profileName, devices: [model.rawValue: bindings],
                                                     targetBundleID: bundleID)])
    }

    private static func shortcut(_ value: String) throws -> Shortcut {
        let key = try ComparisonKeys.parse(value)
        return Shortcut(keyCode: key.keyCode, modifiers: key.modifiers)
    }

    private static func control(_ name: String) throws -> ShuttleControl {
        guard let control = controls[name] else { throw FixtureError.unknownControl(name) }
        return control
    }

    private static func actions(in settings: MappingSettings, profileID: String?) -> [String: BindingAction] {
        let bindings = settings.bindings(for: model, profileID: profileID)
        var actions: [String: BindingAction] = [:]
        for (trigger, action) in bindings.storedActions {
            actions[namesByTrigger[trigger] ?? trigger] = action
        }
        for (combination, action) in settings.combinationActions(for: model, profileID: profileID) {
            actions["combination:\(combination.codingKey.stringValue)"] = action
        }
        return actions
    }

    private static func difference(from previous: MappingSettings, to updated: MappingSettings, profileID: String?) -> ComparisonReply {
        difference(from: actions(in: previous, profileID: profileID), to: actions(in: updated, profileID: profileID),
                   format: assignment)
    }

    private static func difference(from before: [String: BindingAction], to after: [String: BindingAction],
                                   format: (BindingAction) -> String) -> ComparisonReply {
        var result = ComparisonReply(kind: "draft")
        for trigger in Set(before.keys).union(after.keys) {
            let original = before[trigger] ?? BindingAction()
            let changed = after[trigger] ?? BindingAction()
            let oldBinding = format(original)
            let newBinding = format(changed)
            if oldBinding != newBinding { result.changes[trigger] = newBinding }
            if (original.note ?? "") != (changed.note ?? "") { result.notes[trigger] = changed.note ?? "" }
            let oldRepeat = repetition(original)
            let newRepeat = repetition(changed)
            if oldRepeat != newRepeat { result.changes[trigger + "/repeat"] = newRepeat ?? "Unassigned" }
        }
        return result
    }

    private static func assignment(_ action: BindingAction) -> String {
        guard action.isAssigned else { return "Unassigned" }
        if action.kind == .shortcut, let shortcut = action.shortcut {
            return ComparisonKeys.format(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers)
        }
        return action.kind.rawValue + ": " + action.summary
    }

    private static func repetition(_ action: BindingAction) -> String? {
        guard action.isAssigned, action.repeatsWhileHeld, action.canRepeat else { return nil }
        if action.holdsShortcut { return "Hold" }
        return action.repeatIntervalMilliseconds.map { "Every \($0) ms" } ?? "Repeat"
    }

    private enum FixtureError: LocalizedError {
        case missingPrompt
        case unknownControl(String)

        var errorDescription: String? {
            switch self {
            case .missingPrompt: "Scenario is missing its Shuttle prompt."
            case .unknownControl(let control): "Unknown comparison control: \(control)"
            }
        }
    }
}
