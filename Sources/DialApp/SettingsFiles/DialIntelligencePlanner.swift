import Foundation

#if canImport(FoundationModels) && arch(arm64)
import FoundationModels
#endif

struct AppleIntelligenceDraftActivity: Equatable, Sendable {
    typealias Reporter = @Sendable (Self) async -> Void

    enum Stage: Equatable, Sendable {
        case readingPreset, readingMenus, interpreting, lookingUpShortcuts, readingHelp
        case planning, checkingBindings, reviewing, revising, preparingPreview

        var title: String {
            switch self {
            case .readingPreset: String(localized: "Reading preset")
            case .readingMenus: String(localized: "Reading app menus")
            case .interpreting: String(localized: "Interpreting request")
            case .lookingUpShortcuts: String(localized: "Checking shortcuts")
            case .readingHelp: String(localized: "Searching bundled Help")
            case .planning: String(localized: "Planning changes")
            case .checkingBindings: String(localized: "Checking bindings")
            case .reviewing: String(localized: "Reviewing changes")
            case .revising: String(localized: "Revising draft")
            case .preparingPreview: String(localized: "Preparing Preview")
            }
        }
    }

    let stage: Stage
    let detail: String?

    init(_ stage: Stage, detail: String? = nil) {
        self.stage = stage
        self.detail = detail
    }
}

enum DialIntelligencePlan {
    case proposal(PresetEditProposal)
    case transfer(PresetEditProposal, [PhysicalBindingTransfer])
    case reply(String, [AppShortcutMatch])
}

struct AssistantSpecialistStage: Codable, Equatable, Sendable {
    let stage: String
    let outcome: String
    let references: [String]
}

@MainActor
enum DialIntelligencePlanner {
    enum Strategy: String {
        case current, specialists

        static var configured: Self {
            UserDefaults.standard.string(forKey: "DialOSSAssistantPlanner").flatMap(Self.init(rawValue:)) ?? .current
        }
    }

    enum Destination {
        case any
        case existing(String?)
        case newProfile(name: String, application: ApplicationTarget?, startsBlank: Bool)
    }

    struct ShortcutSources {
        let menu: (String) async -> DriverResponse
        let catalog: (String) async -> [AppShortcutMatch]
        let documentation: (String, String) async -> [AppShortcutMatch]

        static var live: Self {
            Self(menu: AppShortcutLookup.menuShortcuts,
                 catalog: AppShortcutDocumentation.catalog,
                 documentation: AppShortcutDocumentation.lookUp)
        }
    }

    enum Route: String, Equatable {
        case literalEdit, draft, transfer, lookup, reply
    }

    enum ClarificationReason: String, Equatable, Codable {
        case missingControl, missingAction, missingProfile, incompatibleControl, ambiguousShortcut, missingApp, unverifiedShortcut
    }

    enum Trace: Equatable {
        case modelCall
        case route(Route)
        case clarification(ClarificationReason)
    }

    struct ModelRequest {
        let context: String
        let conversation: String
        let request: String
    }

    typealias Model = @MainActor (ModelRequest) async throws -> GeneratedDraft

    struct Scope {
        let token: String
        let id: String?
        let name: String
        let bundleID: String?
    }

    static var unavailableReason: String? {
        #if arch(arm64) && canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible:
                    return String(localized: "Drafting requires a Mac that supports Apple Intelligence.")
                case .appleIntelligenceNotEnabled:
                    return String(localized: "Turn on Apple Intelligence in System Settings to draft a preset.")
                case .modelNotReady:
                    return String(localized: "The on-device model is getting ready. Try again in a few minutes.")
                @unknown default:
                    return String(localized: "The on-device Apple Intelligence model is unavailable.")
                }
            }
        }
        #endif
        #if arch(x86_64)
        return unsupportedIntelMessage
        #else
        return String(localized: "Drafting with Apple Intelligence requires macOS 26 or later and an Apple silicon Mac.")
        #endif
    }

    private static var unsupportedIntelMessage: String {
        String(localized: "Apple Intelligence is unavailable on Intel Macs.")
    }

    static func plan(
        messages: [PresetEditMessage],
        settings: DialMappings,
        profile: Destination = .any,
        focusedTrigger: PresetEditTarget? = nil,
        pendingEdits: [PresetEditOperation] = [],
        progress: ((PresetEditStage) async -> Void)? = nil,
        activity: AppleIntelligenceDraftActivity.Reporter? = nil,
        shortcutSources: ShortcutSources = .live,
        model: Model? = nil,
        trace: ((Trace) -> Void)? = nil,
        pending: PreparedPresetEdit? = nil,
        specialistModel: DialAssistantSpecialists.Model? = nil,
        strategy: Strategy = .configured,
        stages: ((AssistantSpecialistStage) -> Void)? = nil
    ) async throws -> DialIntelligencePlan {
        if strategy == .specialists {
            return try await DialAssistantSpecialists.plan(
                messages: messages, settings: settings, destination: profile, focus: focusedTrigger,
                pendingEdits: pendingEdits, pending: pending, sources: shortcutSources, model: specialistModel,
                progress: progress, activity: activity, trace: trace, stages: stages
            )
        }
        await progress?(.readingPresets)
        await activity?(.init(.readingPreset))
        let requests = messages.filter { $0.role == .user }.suffix(4).map(\.text)
        let latest = requests.last ?? ""
        if asksToSkipShortcutLookup(latest) {
            trace?(.route(.reply))
            return .reply(String(localized: "I’ll skip the shortcut lookup."), [])
        }
        let scope = try scope(for: profile, settings: settings)
        let grounding = DialRequestGrounding(request: latest, focus: focusedTrigger)
        let asksAppShortcuts = !asksAboutMappings(latest) && (grounding.allowsLookup
            || (!grounding.hasLiteralKey && grounding.mentionedControls.isEmpty && asksNegativeShortcutQuestion(latest)))
        if grounding.negatesRequestedEdit, grounding.hasEditEvidence, !asksAppShortcuts {
            trace?(.route(.reply))
            return unchangedMappingsReply()
        }
        let editScopes: [Scope]
        let lookupScopes: [Scope]
        let previousChoices: [AppShortcutMatch]
        let mayEditSelectedProfiles: Bool
        if case .any = profile {
            let selection = requests.reversed().lazy.map { profilesMentioned(in: $0, from: scope.profiles, settings: settings) }
                .first { !$0.profiles.isEmpty }
            lookupScopes = selection?.profiles ?? []
            mayEditSelectedProfiles = !(selection?.ambiguous ?? false) && (selection != nil || scope.profiles.count == 1)
            if !asksAppShortcuts, !mayEditSelectedProfiles,
               grounding.hasEditEvidence || grounding.explicitEdits(profileID: nil) != nil {
                trace?(.route(.reply))
                return clarification(.missingProfile, trace: trace)
            }
            editScopes = Array((selection?.profiles ?? scope.profiles).prefix(19))
            previousChoices = shortcutBundleIDs(in: lookupScopes).count == 1 ? messages.dropLast().last?.shortcuts ?? [] : []
        } else {
            mayEditSelectedProfiles = true
            editScopes = scope.profiles
            lookupScopes = scope.profiles
            previousChoices = messages.dropLast().last?.shortcuts ?? []
        }
        let localRequest = editScopes.count == 1
            ? editScopes.first.map { requestWithoutProfileQualifier(latest, scope: $0, settings: settings) } ?? latest
            : latest
        let localGrounding = localRequest == latest ? grounding : DialRequestGrounding(request: localRequest, focus: focusedTrigger)
        try Task.checkCancellation()
        if editScopes.count == 1, let target = editScopes.first {
            let starting = scope.creation.map { [$0] } ?? []
            if target.id == nil, let edit = standardShortcutEdit(localRequest, grounding: localGrounding) {
                trace?(.route(.literalEdit))
                if let reply = reservedBindingReply([edit], settings: settings, trace: trace) { return reply }
                await progress?(.reviewing)
                await activity?(.init(.checkingBindings))
                return .proposal(PresetEditProposal(operations: [edit]))
            }
            let shuttle: VirtualShuttleTrigger = scope.creation?.action == "blank" ? .off
                : settings.effectiveVirtualShuttle(profileID: target.id).trigger
            if let explicit = explicitHeldTurn(localRequest, profileID: target.id, shuttle: shuttle) {
                await activity?(.init(.interpreting))
                if case .proposal(let proposal) = explicit {
                    trace?(.route(.literalEdit))
                    await progress?(.reviewing)
                    await activity?(.init(.checkingBindings, detail: String(localized: "Checking one proposed binding.")))
                    return .proposal(PresetEditProposal(operations: starting + proposal.operations))
                }
                trace?(.route(.reply))
                trace?(.clarification(.incompatibleControl))
                return explicit
            }
            if (messages.count == 1 || !pendingEdits.isEmpty),
               let activation = PresetEditTarget.explicitActivation(in: localRequest) {
                trace?(.route(.literalEdit))
                await activity?(.init(.interpreting))
                await progress?(.reviewing)
                await activity?(.init(.checkingBindings, detail: String(localized: "Checking Virtual Shuttle activation.")))
                let edit = PresetEditOperation(kind: .binding, profileID: target.id, trigger: "virtualShuttle",
                                               action: "trigger", value: activation.rawValue)
                return .proposal(PresetEditProposal(operations: starting + [edit]))
            }
            if localGrounding.explicitShortcutChoice == nil, let edits = localGrounding.explicitEdits(profileID: target.id)
                ?? contextualShortcutBinding(localGrounding, request: localRequest, profile: target, pendingEdits: pendingEdits).map({ [$0] }),
               !edits.isEmpty {
                trace?(.route(.literalEdit))
                await progress?(.reviewing)
                await activity?(.init(.checkingBindings))
                if let reply = reservedBindingReply(starting + edits, settings: settings, trace: trace) { return reply }
                return .proposal(PresetEditProposal(operations: starting + edits))
            }
            var explicitTransfers = localGrounding.explicitTransfers(profileID: target.id)
            if explicitTransfers == nil, scope.creation == nil {
                switch localGrounding.describedTransfer(profileID: target.id, settings: settings, focus: focusedTrigger) {
                case .transfer(let transfer):
                    explicitTransfers = [transfer]
                case .clarification(let question):
                    trace?(.route(.reply))
                    trace?(.clarification(.missingControl))
                    return .reply(question, [])
                case nil:
                    break
                }
            }
            if let transfers = explicitTransfers ?? contextualTransfer(localGrounding, profile: target, pending: pending,
                                                                        pendingEdits: pendingEdits).map({ [$0] }) {
                trace?(.route(.transfer))
                if let reply = invalidTransfersReply(transfers, settings: settings, pending: pending, trace: trace) {
                    return reply
                }
                await progress?(.reviewing)
                await activity?(.init(.checkingBindings))
                return .transfer(PresetEditProposal(operations: starting), transfers)
            }
        }
        if asksForShortcutOverview(localRequest) {
            trace?(.route(.lookup))
            return try await answerShortcutQuestion(.overview(topic: nil), scopes: lookupScopes, sources: shortcutSources,
                                                    progress: progress, activity: activity, trace: trace)
        }
        if let command = explicitShortcutQuestion(localRequest), localGrounding.mentionedControls.isEmpty, !asksAboutMappings(latest) {
            trace?(.route(.lookup))
            return try await answerShortcutQuestion(.lookup(command: command, alternate: nil), scopes: lookupScopes,
                                                    sources: shortcutSources, progress: progress, activity: activity, trace: trace)
        }
        if asksAppShortcuts, shortcutBundleIDs(in: lookupScopes).count != 1 {
            trace?(.route(.lookup))
            return try await answerShortcutQuestion(.overview(topic: nil), scopes: lookupScopes, sources: shortcutSources,
                                                    progress: progress, activity: activity, trace: trace)
        }
        if editScopes.count == 1, let target = editScopes.first, let bundleID = target.bundleID,
           let explicit = explicitShortcutBinding(localRequest, grounding: localGrounding, focus: focusedTrigger,
                                                  previousChoices: previousChoices) {
            trace?(.route(.draft))
            let starting = scope.creation.map { [$0] } ?? []
            var operation = PresetEditOperation(kind: .binding, profileID: target.id,
                                                trigger: identifier(for: explicit.target), action: "shortcut", note: explicit.note)
            if let reply = reservedBindingReply(starting + [operation], settings: settings, trace: trace) { return reply }
            await progress?(.lookingUpShortcuts)
            guard let menu = try await readShortcutMenus([bundleID], sources: shortcutSources, activity: activity).first else {
                return clarification(.missingApp, trace: trace)
            }
            switch try await resolveShortcutBinding(explicit.binding, menu: menu, sources: shortcutSources,
                                                    activity: activity, trace: trace) {
            case .match(let match):
                operation.matchedShortcut = match
                await progress?(.reviewing)
                await activity?(.init(.reviewing))
                return .proposal(PresetEditProposal(operations: starting + [operation]))
            case .reply(let reply):
                return reply
            }
        }
        if grounding.hasEditEvidence, grounding.hasLiteralKey, grounding.mentionedControls.isEmpty,
           !latest.contains(#/(?i)\b(?:zone|transition|detent|virtual shuttle)\b/#) {
            trace?(.route(.reply))
            return clarification(.missingControl, trace: trace)
        }
        if grounding.hasEditEvidence, !grounding.mentionedControls.isEmpty, !grounding.hasLiteralKey,
           latest.contains(#/(?i)\b(?:different|new|another) (?:keyboard )?shortcut[.!?]?\s*$/#) {
            trace?(.route(.reply))
            trace?(.clarification(.missingAction))
            return .reply(String(localized: "Which shortcut should the control send?"), [])
        }

        if model == nil, let reason = unavailableReason { throw IntelligenceDraftError.unavailable(reason) }
        await activity?(.init(.interpreting))
        let conversation = messages.dropLast().suffix(4).map { "\($0.role.rawValue): \($0.text.prefix(240))" }
            .joined(separator: "\n")
        let context = mappingContext(scopes: editScopes, settings: settings, previousChoices: previousChoices,
                                     startingEdit: scope.creation, focusedTrigger: focusedTrigger,
                                     pendingEdits: pendingEdits, latestRequest: latest)
        let input = ModelRequest(context: context, conversation: conversation, request: latest)
        await progress?(.planning)
        await activity?(.init(pendingEdits.isEmpty ? .planning : .revising))
        let transferKind = grounding.transferIntent
        trace?(.modelCall)
        let draft: GeneratedDraft
        if let model {
            draft = try await model(input)
        } else {
            #if canImport(FoundationModels) && arch(arm64)
            if #available(macOS 26, *) {
                let intents = modelIntents(for: latest, grounding: grounding, transferKind: transferKind,
                                           asksAppShortcuts: asksAppShortcuts)
                draft = try await infer(input, scopes: editScopes, shortcutCount: previousChoices.count, intents: intents)
            } else {
                throw IntelligenceDraftError.generationFailed
            }
            #else
            throw IntelligenceDraftError.generationFailed
            #endif
        }
        try Task.checkCancellation()

        switch draft.kind {
        case .reply:
            if asksAppShortcuts {
                trace?(.route(.lookup))
                return try await answerShortcutQuestion(.overview(topic: latest), scopes: lookupScopes, sources: shortcutSources,
                                                        progress: progress, activity: activity, trace: trace,
                                                        relevantTo: latest)
            }
            trace?(.route(.reply))
            if draft.missing == .missingProfile, editScopes.count == 1, grounding.hasEditEvidence {
                return clarification(grounding.mentionedControls.isEmpty ? .missingControl : .missingAction, trace: trace)
            }
            if let reason = draft.missing { trace?(.clarification(reason)) }
            let answer = draft.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !answer.isEmpty { return .reply(answer, []) }
            return clarification(draft.missing ?? .missingAction, trace: draft.missing == nil ? trace : nil)
        case .lookup:
            guard asksAppShortcuts else {
                trace?(.route(.reply))
                return clarification(grounding.mentionedControls.isEmpty ? .missingControl : .missingAction, trace: trace)
            }
            trace?(.route(.lookup))
            let lookup = draft.lookup
            let question: ShortcutQuestion
            if let command = lookup?.command, AppShortcutLookup.isValidQuery(command),
               shortcutTitle(command, describes: latest),
               lookup?.evidence.map(grounding.containsEvidence) != false {
                question = .lookup(command: command, alternate: lookup?.alternateMenuTitle)
            } else {
                let topic = lookup?.topic.flatMap { grounding.containsEvidence($0) ? $0 : nil }
                question = .overview(topic: topic ?? latest)
            }
            return try await answerShortcutQuestion(question, scopes: lookupScopes, sources: shortcutSources,
                                                    progress: progress, activity: activity, trace: trace,
                                                    relevantTo: latest)
        case .edit, .transfer:
            if grounding.negatesRequestedEdit {
                trace?(.route(.reply))
                return unchangedMappingsReply()
            }
            guard mayEditSelectedProfiles else {
                trace?(.route(.reply))
                return clarification(.missingProfile, trace: trace)
            }
            trace?(.route(draft.kind == .transfer ? .transfer : .draft))
            let result = try await proposal(for: draft, scopes: editScopes, startingEdit: scope.creation,
                                            focusedTrigger: focusedTrigger, grounding: grounding, request: latest,
                                            transferKind: transferKind, previousChoices: previousChoices, sources: shortcutSources,
                                            settings: settings, pending: pending, progress: progress, activity: activity, trace: trace)
            if case .reply = result { return result }
            await progress?(.reviewing)
            await activity?(.init(.reviewing))
            return result
        }
    }

    private static func contextualShortcutBinding(
        _ grounding: DialRequestGrounding, request: String, profile: Scope, pendingEdits: [PresetEditOperation]
    ) -> PresetEditOperation? {
        guard let target = grounding.sameShortcutDestination else { return nil }
        let sources = pendingEdits.filter { edit in
            edit.kind == .binding && edit.profileID == profile.id && edit.action == "shortcut"
        }
        guard sources.count == 1, let source = sources.first, source.trigger != identifier(for: target) else { return nil }
        return .init(kind: .binding, profileID: profile.id, trigger: identifier(for: target), action: "shortcut",
                     value: source.value, note: AssistantRequestSyntax.instructionAndNote(request).note,
                     matchedShortcut: source.matchedShortcut)
    }

    private static func contextualTransfer(
        _ grounding: DialRequestGrounding, profile: Scope, pending: PreparedPresetEdit?, pendingEdits: [PresetEditOperation]
    ) -> PhysicalBindingTransfer? {
        guard !grounding.hasLiteralKey, grounding.referencesSameAssignment || grounding.asksToRestoreSource else { return nil }
        let sources = Set(pendingEdits.compactMap { edit -> D100HControl? in
            guard edit.kind == .binding, edit.profileID == profile.id, edit.action != "none",
                  let trigger = edit.trigger, case .control(let control) = PresetEditTarget(trigger) else { return nil }
            return control
        })
        guard sources.count == 1, let source = sources.first else { return nil }
        if grounding.asksToRestoreSource, grounding.referencesOppositeDirection,
           pending != nil, grounding.mentionedControls.isEmpty {
            let opposite: D100HControl
            switch source {
            case .clockwise: opposite = .counterclockwise
            case .counterclockwise: opposite = .clockwise
            case .heldClockwise: opposite = .heldCounterclockwise
            case .heldCounterclockwise: opposite = .heldClockwise
            default: return nil
            }
            return PhysicalBindingTransfer(kind: .move, profileID: profile.id, source: source,
                                           destination: opposite, restoresSource: true)
        }
        guard grounding.referencesSameAssignment, !grounding.referencesSameShortcutOnly else { return nil }
        let destinations = Set(grounding.mentionedControls.compactMap { target -> D100HControl? in
            if case .control(let control) = target, control != source { return control }
            return nil
        })
        guard destinations.count == 1, let destination = destinations.first else { return nil }
        return PhysicalBindingTransfer(kind: .copy, profileID: profile.id, source: source, destination: destination)
    }

    private static func invalidTransfersReply(
        _ transfers: [PhysicalBindingTransfer], settings: DialMappings, pending: PreparedPresetEdit?,
        trace: ((Trace) -> Void)?
    ) -> DialIntelligencePlan? {
        do {
            try PhysicalBindingTransfer.validate(transfers, in: settings, revising: pending)
            return nil
        } catch {
            let reason: ClarificationReason
            if case PresetEditTransactionError.unavailableTransferSource = error { reason = .missingAction }
            else { reason = .incompatibleControl }
            trace?(.clarification(reason))
            return .reply(error.localizedDescription, [])
        }
    }

    static func reservedBindingReply(
        _ edits: [PresetEditOperation], settings: DialMappings, trace: ((Trace) -> Void)?
    ) -> DialIntelligencePlan? {
        for edit in edits where edit.kind == .binding {
            guard let input = edit.trigger.flatMap(PresetEditTarget.init) else { continue }
            let explicitTrigger = edits.last {
                $0.profileID == edit.profileID && $0.trigger == "virtualShuttle"
            }?.value.flatMap(VirtualShuttleTrigger.init(rawValue:))
            let blank = edits.contains {
                $0.kind == .createProfile && $0.newProfileID?.uuidString == edit.profileID && $0.action == "blank"
            }
            let trigger = explicitTrigger ?? (blank ? .off : settings.effectiveVirtualShuttle(profileID: edit.profileID).trigger)
            let reserved = switch input {
            case .control(let control), .gesture(let control, _): trigger.reserves(control)
            case .combination(let combination): trigger.reserves(combination)
            case .activation, .shuttle: false
            }
            if reserved {
                trace?(.clarification(.incompatibleControl))
                return .reply(String(localized: "Virtual Shuttle uses \(input.title). Choose another control or change the Virtual Shuttle trigger."), [])
            }
        }
        return nil
    }

    private static func clarification(_ reason: ClarificationReason, trace: ((Trace) -> Void)?) -> DialIntelligencePlan {
        trace?(.clarification(reason))
        let message = switch reason {
        case .missingControl: String(localized: "Which control should I change?")
        case .missingAction: String(localized: "What should the control do?")
        case .missingProfile: String(localized: "Which profile should I use?")
        case .incompatibleControl: String(localized: "This control can’t use the requested binding. Which control should I use?")
        case .ambiguousShortcut: String(localized: "I found several shortcuts for that command. Which option should I use?")
        case .missingApp: String(localized: "Select a profile linked to an application to look up its shortcuts.")
        case .unverifiedShortcut: String(localized: "I couldn’t verify that shortcut. Which keys should the control send?")
        }
        return .reply(message, [])
    }

    private static func unchangedMappingsReply() -> DialIntelligencePlan {
        .reply(String(localized: "I’ll leave those mappings as they are."), [])
    }

    static func scope(
        for destination: Destination, settings: DialMappings
    ) throws -> (profiles: [Scope], creation: PresetEditOperation?) {
        let fallback = Scope(token: "all", id: nil, name: DialMappings.defaultProfileDisplayName, bundleID: nil)
        switch destination {
        case .existing(nil):
            return ([fallback], nil)
        case .existing(let id):
            guard let profile = settings.profile(withID: id) else { throw IntelligenceDraftError.missingProfile }
            return ([.init(token: "p1", id: profile.id, name: profile.name, bundleID: profile.application?.id)], nil)
        case .newProfile(let name, let application, let startsBlank):
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 160 else { throw IntelligenceDraftError.invalidProfileName }
            let id = UUID()
            let creation = PresetEditOperation(kind: .createProfile, name: name, action: startsBlank ? "blank" : nil,
                                               value: application?.id, newProfileID: id)
            return ([.init(token: "new", id: id.uuidString, name: name, bundleID: application?.id)], creation)
        case .any:
            let profiles = settings.profiles.enumerated().map { index, profile in
                Scope(token: "p\(index + 1)", id: profile.id, name: profile.name, bundleID: profile.application?.id)
            }
            return ([fallback] + profiles, nil)
        }
    }

    private static func mentioned(_ scope: Scope, in request: String, settings: DialMappings) -> Bool {
        profilesMentioned(in: request, from: [scope], settings: settings).profiles.count == 1
    }

    private static func profileNames(_ scope: Scope) -> [String] {
        guard scope.id != nil else { return [scope.name, DialMappings.fallbackProfileName, "All Apps", "Toutes les applications", "Toutes les apps"] }
        return [scope.name, scope.id == scope.bundleID ? nil : scope.id, scope.token].compactMap { $0 }
    }

    private static func appNames(_ scope: Scope, settings: DialMappings) -> [String] {
        [scope.bundleID, settings.profile(withID: scope.id)?.application?.name].compactMap { $0 }
    }

    static func profilesMentioned(in request: String, from scopes: [Scope], settings: DialMappings)
        -> (profiles: [Scope], ambiguous: Bool) {
        struct Mention {
            let token: String
            let range: NSRange
            let specific: Bool
        }
        let instruction = AssistantRequestSyntax.instructionAndNote(request).instruction
        let trimmed = AssistantRequestSyntax.removingClosingPunctuation(instruction)
        let quotedProfileNames = AssistantRequestSyntax.quotedRanges(in: instruction).compactMap { range -> String? in
            let leadingText = AssistantRequestSyntax.unquotedText(String(instruction[..<range.lowerBound]))
            let isQualifier = leadingText.contains(#/(?i)\b(?:profile|profil|in|dans)\s+$/#)
            guard isQualifier || String(instruction[range]) == trimmed else { return nil }
            return AssistantRequestSyntax.operand(instruction[range])
        }
        let profileReferences = ([AssistantRequestSyntax.unquotedText(instruction)] + quotedProfileNames).joined(separator: "\n")
        let normalized = profileReferences.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let requestRange = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
        var mentions: [Mention] = []
        for scope in scopes {
            let names = profileNames(scope).map { ($0, true) } + appNames(scope, settings: settings).map { ($0, false) }
            for (name, specific) in names where !name.isEmpty {
                let name = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
                let escaped = NSRegularExpression.escapedPattern(for: name)
                guard let pattern = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])"# + escaped + #"(?![\p{L}\p{N}])"#) else { continue }
                for match in pattern.matches(in: normalized, range: requestRange) {
                    mentions.append(.init(token: scope.token, range: match.range, specific: specific))
                }
            }
        }
        // An explicit profile name takes precedence over the application name inside it.
        let visible = mentions.filter { mention in
            !mentions.contains { other in
                other.range != mention.range && NSIntersectionRange(other.range, mention.range) == mention.range
                    || other.range == mention.range && other.specific && !mention.specific
            }
        }
        let tokens = Set(visible.map(\.token))
        let ambiguous = Dictionary(grouping: visible, by: \.range).values.contains { Set($0.map(\.token)).count > 1 }
        return (scopes.filter { tokens.contains($0.token) }, ambiguous)
    }

    static func requestWithoutProfileQualifier(_ request: String, scope: Scope, settings: DialMappings) -> String {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = profileNames(scope) + appNames(scope, settings: settings)
        func isProfileName(_ qualifier: Substring) -> Bool {
            let name = qualifier.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'‘’«»").union(.whitespaces))
            return names.contains { $0.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        }
        if let match = text.wholeMatch(of: #/(?i)(?:in|for|dans|pour)\s+(?:(?:the|le)\s+)?(?:(?:profile|profil)\s+)?([^,]+?)(?:\s+(?:profile|profil))?,\s*(.+)/#),
           isProfileName(match.1) {
            return String(match.2)
        }
        if let match = text.wholeMatch(of: #/(?i)(.+)\s+(?:in|for|dans|pour)\s+(?:(?:the|le)\s+)?(?:(?:profile|profil)\s+)?(.+?)(?:\s+(?:profile|profil))?[.?!]?/#),
           isProfileName(match.2) {
            return String(match.1) + (text.hasSuffix("?") ? "?" : "")
        }
        return request
    }

    private struct ShortcutMenu {
        let bundleID: String
        let response: DriverResponse
    }

    enum ShortcutQuestion {
        case overview(topic: String?)
        case lookup(command: String, alternate: String?)
    }

    static func asksForShortcutOverview(_ request: String) -> Bool {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        if request.wholeMatch(of: #/(?i)(?:[^,?!;\n]+,\s*)?(?:(?:what|which) (?:keyboard )?shortcuts (?:does [^?.!;\n]+ have|can you verify for [^?.!;\n]+|are (?:available|listed) in [^?.!;\n]+)|quels raccourcis(?: clavier)? (?:propose [^?.!;\n]+|peux-tu v[ée]rifier pour [^?.!;\n]+|sont disponibles dans [^?.!;\n]+))[?.]?/#) != nil {
            return true
        }
        return request.wholeMatch(of: #/(?i)(?:list (?:the )?(?:keyboard )?shortcuts(?: for [^?.!;,\n]+)?|liste (?:les )?raccourcis(?: clavier)?(?: (?:de|pour) [^?.!;,\n]+)?)[?.]?/#) != nil
    }

    private static func asksAboutMappings(_ request: String) -> Bool {
        request.contains(#/(?i)\b(?:(?:my|our|current|selected|mes|nos)\s+(?:mappings|bindings|affectations|assignations)|(?:currently |already )?(?:mapped|bound|assigned) to|(?:d[ée]jà )?(?:mapp[ée]s?|affect[ée]s?|assign[ée]s?) (?:[àa]|sur))\b/#)
    }

    static func asksToSkipShortcutLookup(_ request: String) -> Bool {
        let instruction = AssistantRequestSyntax.unquotedText(request).trimmingCharacters(in: .whitespacesAndNewlines)
        guard instruction.contains(#/(?i)\b(?:shortcuts?|raccourcis?)\b/#) else { return false }
        return instruction.contains(#/(?i)^(?:please,?\s+)?(?:do not|don['’]t|never)\s+(?:look up|search for|check|find|verify)\b/#)
            || instruction.contains(#/(?i)^(?:s['’]il (?:te|vous) pla[iî]t,?\s+)?(?:ne\s+(?:cherche|cherchez|recherche|recherchez|v[ée]rifie|v[ée]rifiez|fais|faites)\s+(?:pas|jamais)|[ée]vite(?:z)? de\s+(?:chercher|rechercher|v[ée]rifier))\b/#)
    }

    private static func asksNegativeShortcutQuestion(_ request: String) -> Bool {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        return request.contains(#/(?i)^(?:(?:what|which) (?:keyboard )?shortcut (?:doesn['’]t|does not|won['’]t|will not)|quel raccourci(?: clavier)? n(?:e\s+|['’]))/#)
    }

    private static func shortcutBundleIDs(in scopes: [Scope]) -> [String] {
        var bundles: Set<String> = []
        return Array(scopes.compactMap(\.bundleID).filter { bundles.insert($0.lowercased()).inserted }.prefix(2))
    }

    private static func readShortcutMenus(
        _ bundleIDs: [String], sources: ShortcutSources, activity: AppleIntelligenceDraftActivity.Reporter?
    ) async throws -> [ShortcutMenu] {
        var menus: [ShortcutMenu] = []
        for bundleID in bundleIDs {
            try Task.checkCancellation()
            await activity?(.init(.readingMenus))
            let response = await sources.menu(bundleID)
            try Task.checkCancellation()
            if let activity {
                let detail = switch response.appMenuShortcuts?.count ?? 0 {
                case 0: response.error ?? String(localized: "No menu shortcuts were found.")
                case 1: String(localized: "Found one shortcut in the app menus.")
                case let count: String(localized: "Found \(count) shortcuts in the app menus.")
                }
                await activity(.init(.readingMenus, detail: detail))
            }
            menus.append(.init(bundleID: bundleID, response: response))
        }
        return menus
    }

    private static func discoverShortcuts(
        in menu: ShortcutMenu, terms: [String], sources: ShortcutSources, activity: AppleIntelligenceDraftActivity.Reporter?
    ) async throws -> [AppShortcutMatch] {
        try Task.checkCancellation()
        await activity?(.init(.lookingUpShortcuts))
        let result = await AppShortcutLookup.discover(bundleID: menu.bundleID, terms: terms, live: { _ in menu.response },
                                                      documentation: { bundleID in
            await activity?(.init(.readingHelp))
            return await sources.catalog(bundleID)
        })
        try Task.checkCancellation()
        let detail = switch result.matches.count {
        case 0: String(localized: "No shortcuts found.")
        case 1: String(localized: "Found one shortcut.")
        case let count: String(localized: "Found \(count) shortcut options.")
        }
        await activity?(.init(.lookingUpShortcuts, detail: detail))
        return result.matches
    }

    private static func lookUpShortcut(
        in menu: ShortcutMenu, command: String, alternate: String?, sources: ShortcutSources,
        activity: AppleIntelligenceDraftActivity.Reporter?, exactTitle: Bool = false, relevantTo request: String? = nil
    ) async throws -> [AppShortcutMatch] {
        try Task.checkCancellation()
        await activity?(.init(.lookingUpShortcuts))
        let alternate = alternate.flatMap {
            AppShortcutLookup.isValidQuery($0) && command.caseInsensitiveCompare($0) != .orderedSame ? $0 : nil
        }
        let live: (String) async -> DriverResponse = { _ in
            var response = menu.response
            let titles = [command, alternate].compactMap { $0 }
            response.appMenuShortcuts = response.appMenuShortcuts?.filter { match in
                if exactTitle, !titles.contains(where: { shortcutTitle(match, matches: $0) }) { return false }
                if let request, !shortcutTitle(match.command, describes: request) { return false }
                return true
            }
            return response
        }
        let documentation: (String, String) async -> [AppShortcutMatch] = { bundleID, query in
            await activity?(.init(.readingHelp, detail: query))
            let matches = await sources.documentation(bundleID, query)
            return matches.filter { match in
                if exactTitle, !shortcutTitle(match, matches: query) { return false }
                if let request, !shortcutTitle(match.command, describes: request) { return false }
                return true
            }
        }
        let result = if let alternate {
            await AppShortcutLookup.lookUp(bundleID: menu.bundleID, queries: [command, alternate],
                                           live: live, documentation: documentation)
        } else {
            await AppShortcutLookup.lookUp(bundleID: menu.bundleID, query: command, live: live, documentation: documentation)
        }
        try Task.checkCancellation()
        let detail: String
        switch result.matches.count {
        case 0:
            detail = String(localized: "No shortcut found for “\(command)”.")
        case 1:
            let match = result.matches[0]
            detail = switch match.source.kind {
            case .liveMenu: String(localized: "App menu · \(match.command) · \(match.shortcut.label)")
            case .bundledHelp: String(localized: "App Help · \(match.command) · \(match.shortcut.label)")
            case .standardMacOS: String(localized: "Standard macOS shortcut · \(match.command) · \(match.shortcut.label)")
            }
        default:
            detail = String(localized: "Found \(result.matches.count) shortcut matches for “\(command)”.")
        }
        await activity?(.init(.lookingUpShortcuts, detail: detail))
        return result.matches
    }

    private static func shortcutTitle(_ match: AppShortcutMatch, matches query: String) -> Bool {
        func words(_ text: String) -> [String] {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        }
        let requested = words(query)
        let title = words(match.command)
        let path = (match.menuPath ?? []).flatMap(words)
        return requested == title || requested == path + title || requested == title + path
    }

    private static func answerShortcutQuestion(
        _ question: ShortcutQuestion, scopes: [Scope], sources: ShortcutSources,
        progress: ((PresetEditStage) async -> Void)?, activity: AppleIntelligenceDraftActivity.Reporter?,
        trace: ((Trace) -> Void)?, relevantTo request: String? = nil
    ) async throws -> DialIntelligencePlan {
        let bundleIDs = shortcutBundleIDs(in: scopes)
        guard !bundleIDs.isEmpty else { return clarification(.missingApp, trace: trace) }
        guard bundleIDs.count == 1 else {
            trace?(.clarification(.missingProfile))
            return .reply(String(localized: "Which application would you like to see shortcuts for?"), [])
        }
        await progress?(.lookingUpShortcuts)
        guard let menu = try await readShortcutMenus(bundleIDs, sources: sources, activity: activity).first else {
            return clarification(.missingApp, trace: trace)
        }
        let candidates: [AppShortcutMatch]
        switch question {
        case .overview(let topic):
            let terms = topic.map(shortcutTerms) ?? []
            candidates = try await discoverShortcuts(in: menu, terms: terms, sources: sources, activity: activity)
        case .lookup(let command, let alternate):
            let alternate = alternate.flatMap { title -> String? in
                if let request, !shortcutTitle(title, describes: request) { return nil }
                return title
            }
            candidates = try await lookUpShortcut(in: menu, command: command, alternate: alternate,
                                                  sources: sources, activity: activity, relevantTo: request)
        }
        let matches = request.map { request in candidates.filter { shortcutTitle($0.command, describes: request) } } ?? candidates
        if case .lookup = question, hasDistinctShortcuts(matches) { trace?(.clarification(.ambiguousShortcut)) }
        if matches.isEmpty { trace?(.clarification(.unverifiedShortcut)) }
        return shortcutReply(question, matches: matches, menuStatus: menu.response.error)
    }

    private static func shortcutTitle(_ title: String, describes request: String) -> Bool {
        let title = Set(shortcutTerms(title))
        let action = request.firstMatch(of: #/(?i)\b(?:shortcut|raccourci)\s+(?:for|to|that|which|pour|qui)\s+([^?!;\n]+)/#)
        let intent = action.map { String($0.1) } ?? request
        return !title.isEmpty && title.isSubset(of: Set(shortcutTerms(intent)))
    }

    private static func shortcutTerms(_ text: String) -> [String] {
        let text = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacing(#/\b(?:bring up|display|afficher|affiche)\b/#, with: "show")
        let ignored: Set<String> = ["can", "check", "could", "does", "field", "find", "how", "key", "keys", "keyboard", "open",
                                    "shortcut", "shortcuts", "that", "the", "this", "verify", "what", "which", "would", "you",
                                    "barre", "clavier", "dans", "est", "ferme", "ouvrir", "peux", "pour", "quel", "quels",
                                    "raccourci", "raccourcis", "une", "verifier"]
        let words = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return words.filter { $0.count > 2 && !ignored.contains($0) }.map { word in
            if ["address", "adresse"].contains(word) { return "location" }
            if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss") { return String(word.dropLast()) }
            return word
        }
    }

    static func shortcutReply(_ question: ShortcutQuestion, matches: [AppShortcutMatch],
                              menuStatus: String?) -> DialIntelligencePlan {
        if !matches.isEmpty { return .reply("", Array(matches.prefix(6))) }
        let message = switch question {
        case .overview: String(localized: "I couldn’t find any shortcuts for this app.")
        case .lookup(let command, _): String(localized: "I couldn’t verify a shortcut for “\(command)”.")
        }
        return .reply([message, menuStatus].compactMap { $0 }.joined(separator: " "), [])
    }

    private static func hasDistinctShortcuts(_ matches: [AppShortcutMatch]) -> Bool {
        guard let first = matches.first?.shortcut else { return false }
        return matches.dropFirst().contains { $0.shortcut.keyCode != first.keyCode || $0.shortcut.modifiers != first.modifiers }
    }

    private enum ShortcutBinding {
        case named(String, alternate: String?)
        case previous(AppShortcutMatch)
    }

    private enum ShortcutBindingResolution {
        case match(AppShortcutMatch)
        case reply(DialIntelligencePlan)
    }

    private static func explicitShortcutQuestion(_ request: String) -> String? {
        var text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        let quotedRanges = AssistantRequestSyntax.quotedRanges(in: text)
        if let mark = text.indices.first(where: { index in
            text[index] == "?" && !quotedRanges.contains(where: { $0.contains(index) })
        }) {
            let remainder = text[text.index(after: mark)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard remainder.isEmpty || asksForAllShortcutMatches(remainder) else { return nil }
            text = String(text[...mark])
        }
        if let quoted = text.firstMatch(of: #/(?i)\b(?:shortcut|raccourci)\s+(?:(?:for|to|pour|de)\s+)?["“‘«]([^"”’»\r\n]+)["”’»]/#) {
            return commandName(String(quoted.1))
        }
        guard let question = text.wholeMatch(of: #/(?i)(?:(?:what(?:['’]s| is) (?:the )?|which |any |is there (?:a|any) )(?:keyboard )?shortcut (?:for|to|opens)|(?:(?:quel est|c['’]est quoi) le|(?:y a(?:-t-il)?|est-ce qu['’]il y a) un) raccourci(?: clavier)? (?:pour|de)|welches tastenkürzel (?:für|öffnet)|¿?cuál es el atajo (?:para|de))\s+([^.?;!\r\n]+?)\s*[?.]?/#)
        else { return nil }
        return commandName(String(question.1))
    }

    private static func asksForAllShortcutMatches(_ request: String) -> Bool {
        request.wholeMatch(of: #/(?i)(?:if there(?: is| are|['’]s) (?:more than one|several|two),\s*)?(?:show|list) (?:me )?(?:both|all(?: of them)?|(?:all )?(?:the )?(?:matches|options))(?: if there(?: is| are|['’]s) (?:more than one|several|two))?[.!]?/#) != nil
            || request.wholeMatch(of: #/(?i)(?:s['’]il y en a (?:plusieurs|deux),\s*)?(?:montre|affiche)(?:-les(?:-moi)?(?: tous)?|(?:-moi)? (?:les deux|tous(?: les (?:raccourcis|résultats))?))(?: s['’]il y en a (?:plusieurs|deux))?[.!]?/#) != nil
    }

    private static func explicitShortcutBinding(
        _ request: String, grounding: DialRequestGrounding, focus: PresetEditTarget?, previousChoices: [AppShortcutMatch],
        allowingStandardCommands: Bool = false
    ) -> (target: PresetEditTarget, binding: ShortcutBinding, note: String?)? {
        if let choice = grounding.explicitShortcutChoice, choice.option > 0, choice.option <= previousChoices.count {
            return (choice.target, .previous(previousChoices[choice.option - 1]), choice.note)
        }
        if let assignment = grounding.explicitAppCommandBinding, let command = commandName(assignment.command) {
            return (assignment.target, .named(command, alternate: nil), assignment.note)
        }
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let mapping = text.wholeMatch(of: #/(?i)(?:please )?(?:map|bind|assign|set)\s+([^.?!,;\r\n]+?)\s+to\s+([^.?!,;\r\n]+)[.!]?/#)
        else { return nil }
        let first = String(mapping.1)
        let second = String(mapping.2).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!")))
        if let option = optionReference(first), option > 0, option <= previousChoices.count,
           let target = explicitPhysicalTarget(second, focus: focus) {
            return (target, .previous(previousChoices[option - 1]), nil)
        }
        guard let target = explicitPhysicalTarget(first, focus: focus) else { return nil }
        if let option = optionReference(second), option > 0, option <= previousChoices.count {
            return (target, .previous(previousChoices[option - 1]), nil)
        }
        guard let command = commandName(second) else { return nil }
        if allowingStandardCommands, StandardMacOSShortcuts.titles.contains(where: {
            AppShortcutLookup.words(in: $0) == AppShortcutLookup.words(in: command)
        }) {
            return (target, .named(command, alternate: nil), nil)
        }
        let action = DialRequestGrounding(request: command, focus: nil)
        let quoted = second.contains(#/^["“'‘«].+["”'’»]$/#)
        let named = quoted || second.contains(#/(?i)\scommand$/#)
        guard !action.referencesSameAssignment, !action.referencesOppositeDirection,
              named || !action.hasEditEvidence, action.mentionedControls.isEmpty,
              action.shortcut(command) == nil,
              named || command.split(whereSeparator: \.isWhitespace).count >= 2,
              !command.contains(#/(?i)\b(?:option [0-9]+|(?:new|different|another) (?:keyboard )?shortcut|call it|label it|name it|leave|keep|with repeat)\b/#),
              named || !command.contains(#/(?i)^(?:none|unassigned|scroll(?:ing)?|smooth scroll|type|insert text|hold|press|send|open(?: (?:app|website))?|switch profiles?|run(?: (?:a |the )?macro)?)(?:\b|$)/#),
              !command.contains(#/(?:https?:\/\/|[⌘⌃⌥⇧]|(?:cmd|command|option|control|ctrl|shift)\s*\+)/#)
        else { return nil }
        return (target, .named(command, alternate: nil), nil)
    }

    private static func explicitPhysicalTarget(_ text: String, focus: PresetEditTarget?) -> PresetEditTarget? {
        DialRequestGrounding(request: text, focus: focus).explicitPhysicalControl
    }

    static func standardShortcutEdit(_ request: String, grounding: DialRequestGrounding) -> PresetEditOperation? {
        guard !grounding.negatesRequestedEdit, !grounding.hasLiteralKey,
              let assignment = explicitShortcutBinding(request, grounding: grounding, focus: nil, previousChoices: [],
                                                       allowingStandardCommands: true),
              case .named(let title, _) = assignment.binding,
              let match = standardShortcut(named: title, alternate: nil) else { return nil }
        return .init(kind: .binding, trigger: identifier(for: assignment.target), action: "shortcut",
                     note: assignment.note ?? grounding.requestedNote, matchedShortcut: match)
    }

    private static func standardShortcut(named command: String, alternate: String?) -> AppShortcutMatch? {
        let matches = StandardMacOSShortcuts.matches()
        return matches.first { StandardMacOSShortcuts.isTitle(command, of: $0) }
            ?? alternate.flatMap { title in matches.first { StandardMacOSShortcuts.isTitle(title, of: $0) } }
    }

    private static func commandName(_ value: String) -> String? {
        let punctuation = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?\u{22}“”'‘’«»"))
        let command = value.trimmingCharacters(in: punctuation)
            .replacing(#/(?i)^the\s+/#, with: "")
            .replacing(#/(?i)\s+command$/#, with: "")
            .trimmingCharacters(in: punctuation)
        return AppShortcutLookup.isValidQuery(command) ? command : nil
    }

    private static func resolveShortcutBinding(
        _ binding: ShortcutBinding, menu: ShortcutMenu, sources: ShortcutSources,
        activity: AppleIntelligenceDraftActivity.Reporter?, trace: ((Trace) -> Void)?
    ) async throws -> ShortcutBindingResolution {
        let command: String
        let alternate: String?
        let previous: AppShortcutMatch?
        switch binding {
        case .named(let name, let title):
            command = name
            alternate = title
            previous = nil
        case .previous(let option):
            command = option.command
            alternate = nil
            previous = option
        }
        let matches = try await lookUpShortcut(in: menu, command: command, alternate: alternate,
                                               sources: sources, activity: activity, exactTitle: true)
        if let previous {
            guard let verified = matches.first(where: { sameShortcut($0, previous) }) else {
                return .reply(clarification(.unverifiedShortcut, trace: trace))
            }
            return .match(verified)
        }
        guard let match = matches.first else { return .reply(clarification(.unverifiedShortcut, trace: trace)) }
        if hasDistinctShortcuts(matches) {
            trace?(.clarification(.ambiguousShortcut))
            return .reply(.reply(String(localized: "I found several shortcuts for that command. Which option should I use?"),
                                 Array(matches.prefix(6))))
        }
        return .match(match)
    }

    private static func sameShortcut(_ lhs: AppShortcutMatch, _ rhs: AppShortcutMatch) -> Bool {
        lhs.command == rhs.command && lhs.menuPath == rhs.menuPath && lhs.shortcut == rhs.shortcut
    }

    private static func mappingContext(scopes: [Scope], settings: DialMappings, previousChoices: [AppShortcutMatch],
                                       startingEdit: PresetEditOperation?, focusedTrigger: PresetEditTarget?,
                                       pendingEdits: [PresetEditOperation], latestRequest: String) -> String {
        var rows = [
            "Controls: " + D100HControl.allCases.map { "\($0)=\($0.displayName)" }.joined(separator: ", "),
            "Profiles: " + scopes.map { "\($0.token)=\($0.name.prefix(80))\($0.bundleID.map { " [\($0)]" } ?? "")" }
                .joined(separator: ", "),
        ]
        if scopes.count == 1, let scope = scopes.first {
            rows.append("Selected profile: \(scope.name.prefix(80)) (\(scope.token)). Keep this profile unless the user asks to duplicate it.")
            if scope.id == nil {
                rows.append("All Applications is the shared mapping profile and needs no linked app. Standard macOS commands: "
                            + StandardMacOSShortcuts.titles.joined(separator: ", ") + ".")
            }
        }
        if let focusedTrigger {
            rows.append("Preview selection: \(identifier(for: focusedTrigger))=\(focusedTrigger.title)")
        }
        let changes = pendingEdits.filter { $0.kind == .binding }
        if !changes.isEmpty { rows.append("[staged] means pending review.") }
        let grounding = DialRequestGrounding(request: latestRequest, focus: focusedTrigger)
        let relevant = scopes.filter { scope in
            scopes.count == 1 || changes.contains { $0.profileID == scope.id }
                || mentioned(scope, in: latestRequest, settings: settings)
        }
        for scope in relevant.prefix(3) {
            if startingEdit?.action == "blank" {
                rows.append("\(scope.token) has no assigned controls.")
                continue
            }
            let changed = changes.filter { $0.profileID == scope.id }.compactMap { $0.trigger.flatMap(PresetEditTarget.init) }
            let requested = grounding.mentionedControls.filter { !changed.contains($0) }
            let details = mappingDetails(settings: settings, profileID: scope.id, focus: focusedTrigger,
                                         changed: changed, request: latestRequest, referenced: requested)
            if !details.isEmpty {
                rows.append("\(scope.token) bindings:" + details.prefix(18).joined())
            }
        }
        if let macros = settings.macros, !macros.isEmpty, latestRequest.localizedCaseInsensitiveContains("macro") {
            rows.append("Macros: " + macros.prefix(12).map { String($0.name.prefix(60)) }.joined(separator: ", "))
        }
        for (index, shortcut) in previousChoices.prefix(6).enumerated() {
            rows.append("Previous option \(index + 1): \(shortcut.command.prefix(80)) · \(shortcut.shortcut.label)")
        }
        return rows.joined(separator: "\n")
    }

    static func mappingDetails(settings: DialMappings, profileID: String?, focus: PresetEditTarget?,
                               changed: [PresetEditTarget], request: String, referenced: [PresetEditTarget] = []) -> [String] {
        let shuttle = settings.effectiveVirtualShuttle(profileID: profileID)
        let combinations = settings.effectiveCombinations(profileID: profileID)
        let physical = D100HControl.allCases.map(PresetEditTarget.control)
        let gestures = D100HControl.allCases.filter(\.supportsHold).flatMap { control in
            ButtonGesture.allCases.map { PresetEditTarget.gesture(control, $0) }
        }
        let chords = combinations.keys.sorted { $0.codingKey.stringValue < $1.codingKey.stringValue }
            .map(PresetEditTarget.combination)
        let wheel = VirtualShuttleControl.allControls.filter { shuttle.bindings[$0] != nil }.map(PresetEditTarget.shuttle)
        let prioritized = [focus].compactMap { $0 } + changed + referenced
        let priorities = Set(prioritized)
        let staged = Set(changed)
        let targets = physical + gestures + chords + [.activation] + wheel
        var visited: Set<PresetEditTarget> = []
        var matches: [String] = []
        var remaining: [String] = []
        for target in prioritized + targets where visited.insert(target).inserted {
            let key = identifier(for: target)
            let prefix = staged.contains(target) ? " [staged]" : ""
            let action: DialAction
            var note: String? = nil
            switch target {
            case .control(let control):
                action = settings.action(for: control, profileID: profileID)
                note = settings.options(for: control, profileID: profileID).note
            case .gesture(let control, let gesture):
                action = settings.gestureAction(for: gesture, control: control, profileID: profileID)
            case .combination(let combination):
                action = combinations[combination] ?? .none
            case .shuttle(let control):
                action = shuttle.bindings[control]?.action ?? .none
            case .activation:
                matches.append("\n\(key)\(prefix): \(shuttle.trigger.rawValue)")
                continue
            }
            let requested = priorities.contains(target) || request.localizedStandardContains(key)
                || request.localizedStandardContains(target.title)
                || note.map { !$0.isEmpty && request.localizedStandardContains($0) } == true
            guard requested || settings.isActionAssigned(action) else { continue }
            let caption = note.flatMap { $0.isEmpty ? nil : " (\($0.prefix(50)))" } ?? ""
            let row = "\n\(key)\(prefix): \(settings.actionTitle(for: action).prefix(75))\(caption)"
            if requested { matches.append(row) } else { remaining.append(row) }
        }
        return matches + remaining
    }

    static func identifier(for target: PresetEditTarget) -> String {
        switch target {
        case .control(let control): "\(control)"
        case .gesture(let control, let gesture): "gesture:\(control):\(gesture.rawValue)"
        case .combination(let combination): "combination:\(combination.codingKey.stringValue)"
        case .shuttle(.zone(let position)): "zone:\(position)"
        case .shuttle(.transition(let from, let to)): "transition:\(from):\(to)"
        case .activation: "virtualShuttle"
        }
    }

    // An explicit button, direction, and key already describe a complete native combination.
    static func explicitHeldTurn(
        _ request: String, profileID: String?, shuttle: VirtualShuttleTrigger
    ) -> DialIntelligencePlan? {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = request.wholeMatch(of: #/(?i)while i hold ([^,\r\n]+),\s*make (?:a )?(clockwise|counterclockwise) turn send ([^\r\n]+)/#)
        else { return nil }

        let buttonName = match.1.trimmingCharacters(in: .whitespaces)
        guard let button = D100HControl.allCases.first(where: {
            $0.supportsHold && ($0.displayName.localizedCaseInsensitiveCompare(buttonName) == .orderedSame
                || String(describing: $0).caseInsensitiveCompare(buttonName) == .orderedSame)
        }) else { return nil }

        let keys = match.3.trimmingCharacters(in: .whitespaces)
        let keyboard = DocumentedShortcutKeyboard(layout: AppShortcutKeyboardLayout.current())
        let shortcutValue: String
        if keyboard.parse(keys) != nil {
            shortcutValue = keys
        } else if keys.hasSuffix("."), keyboard.parse(String(keys.dropLast())) != nil {
            shortcutValue = String(keys.dropLast())
        } else {
            return nil
        }

        let turn: D100HControl = match.2.lowercased() == "clockwise" ? .clockwise : .counterclockwise
        let combination = ButtonCombination(buttons: [button], dial: turn)
        if shuttle.reserves(combination) {
            return .reply(String(localized: "\(button.displayName) activates Virtual Shuttle in this profile. Choose another button or change the Virtual Shuttle trigger to use this combination."), [])
        }
        let edit = PresetEditOperation(kind: .binding, profileID: profileID,
                                       trigger: identifier(for: .combination(combination)),
                                       action: "shortcut", value: shortcutValue)
        return .proposal(PresetEditProposal(operations: [edit]))
    }

    static func requestWithPreviewFocus(_ request: String, focus: PresetEditTarget?) -> String {
        guard let focus,
              let reference = request.prefixMatch(of: #/(?i)(\s*(?:please\s+)?(?:set|change|map|bind|assign|use|make|clear|unassign)\s+)(?:this(?:\s+selected)?|the(?:\s+currently)?\s+selected)\s+(?:button|control|input|dial|position|transition|combination)\b/#)
        else { return request }
        return "\(reference.1)\(identifier(for: focus)) (\(focus.title))\(request[reference.range.upperBound...])"
    }

    struct GeneratedDraft: Decodable {
        enum Kind: String, CaseIterable, Decodable { case edit, transfer, lookup, reply }
        let kind: Kind
        let edits: [GeneratedEdit]?
        let transfers: [GeneratedTransfer]?
        let lookup: GeneratedLookup?
        let message: String?
        let missing: ClarificationReason?
    }

    struct GeneratedEdit: Decodable {
        struct Action: Decodable {
            let kind: String
            let value: String?
            let evidence: String?
            let alternateMenuTitle: String?
            let direction: ScrollDirection?
            let amount: Int?
            let shortcut: Int?
        }

        let profile: String?
        let control: String?
        let targetEvidence: String?
        let customTrigger: String?
        let action: Action?
        let activation: String?
        let note: String?
        let repeats: Bool?
    }

    struct GeneratedTransfer: Decodable {
        let kind: PhysicalBindingTransfer.Kind
        let profile: String?
        let source: String
        let sourceEvidence: String?
        let destination: String
        let destinationEvidence: String?
    }

    struct GeneratedLookup: Decodable {
        let command: String?
        let evidence: String?
        let alternateMenuTitle: String?
        let topic: String?
    }

    private static func modelIntents(
        for request: String, grounding: DialRequestGrounding, transferKind: PhysicalBindingTransfer.Kind?, asksAppShortcuts: Bool
    ) -> [GeneratedDraft.Kind] {
        if asksAppShortcuts { return [.lookup] }
        if transferKind != nil, !grounding.hasLiteralKey { return [.transfer, .reply] }
        if grounding.hasEditEvidence || profileAction(in: request) != nil {
            return transferKind == nil ? [.edit, .reply] : [.edit, .transfer, .reply]
        }
        return GeneratedDraft.Kind.allCases
    }

    #if canImport(FoundationModels) && arch(arm64)
    @available(macOS 26, *)
    private static func infer(
        _ input: ModelRequest, scopes: [Scope], shortcutCount: Int, intents: [GeneratedDraft.Kind]
    ) async throws -> GeneratedDraft {
        let allowsDuplicate = profileAction(in: input.request) == .duplicateProfile
        let schema = try schema(for: scopes, shortcutCount: shortcutCount, intents: intents, allowsDuplicate: allowsDuplicate)
        let session = LanguageModelSession(model: .default, instructions: """
            Interpret the user's latest Ulanzi D100H mapping request. Reply in the user's language.
            kind edit: assign the exact key or action to the exact named input. A short message with a control and key
            is still an edit. For example “Top Left, F11” maps topLeft to shortcut F11. F11 is a key, not a button.
            For scroll actions, keep the requested output direction separate from the input's turn direction.
            When the request names both turns and their actions, output a separate edit for each turn.
            Use appCommand to assign a named menu command without given keys. In All Applications, use it for a listed standard
            macOS command, with the user's words in value and the matching catalog title in alternateMenuTitle. Use system for
            a named macOS system control. Copy as a named command on one input is a binding. Use
            appShortcut with the previous option number when the user explicitly chooses a shown option.
            kind transfer: copy, move, or swap existing actions between named physical controls. Use transfers only.
            “Trade A and B” swaps them. “Let B do what A does too” copies A to B. “A's action belongs on B,
            clear A” moves A to B. Preserve other inputs. A swap of two pairs is two transfers in one response.
            kind lookup: the user asks what shortcuts an app has, or asks for the keys of an app menu command.
            A command can be named directly or described in the user's words. Use its complete likely menu title when
            understood and exact evidence from the request. Use topic or omit the command if unsure. The app verifies all keys.
            A question about their own mappings is kind reply, not lookup. Never claim to have applied changes.
            kind reply: answer a question about the driver's mappings or ask for one missing detail. Never guess app shortcut keys.
            Keep the selected profile when context contains one. Ask for the control or action if that detail is missing.
            If present, evidence fields quote the words identifying the control or requested shortcut or command.
            Use focusedControl only for a reference to the selected control. Explicit input names take precedence.
            A turn while holding a top or side button is one combination, e.g. upperLeft+clockwise. The heldClockwise
            and heldCounterclockwise controls mean pressing the dial itself while turning it.
            For a double or long press use gesture:<button>:doublePress or gesture:<button>:longPress. For Virtual
            Shuttle use zone:<position>, transition:<from>:<to>, or activation. Click Dial to Toggle uses dialToggle.
            Only include note or repeats when explicitly requested. Use text only for literal text the user wants typed.
            Return only the changes requested this turn. The app preserves other staged changes.
            Act on all explicit control/action pairs. Never switch a named control, reverse a direction, or add labels.
            """)
        do {
            let response = try await session.respond(
                to: "\(input.context)\n\nEarlier conversation:\n\(input.conversation)\n\nLatest request:\n\(input.request)",
                schema: schema, includeSchemaInPrompt: true, options: GenerationOptions(temperature: 0)
            )
            return try JSONDecoder().decode(GeneratedDraft.self, from: Data(response.content.jsonString.utf8))
        } catch {
            try Task.checkCancellation()
            throw IntelligenceDraftError.generationFailed
        }
    }

    @available(macOS 26, *)
    private static func schema(for scopes: [Scope], shortcutCount: Int, intents: [GeneratedDraft.Kind],
                               allowsDuplicate: Bool) throws -> GenerationSchema {
        typealias Field = DynamicGenerationSchema.Property
        let text = DynamicGenerationSchema(type: String.self)
        let tokens = scopes.map(\.token) + (allowsDuplicate ? ["new"] : [])
        let profile = scopes.count == 1 && !allowsDuplicate ? [] : [
            Field(name: "profile", description: "Profile token, or new for an in-turn duplicate.",
                  schema: .init(name: "ProfileToken", anyOf: Array(Set(tokens)).sorted()), isOptional: true),
        ]
        var kinds = [
            "shortcut", "appCommand", "none", "scroll", "smoothScroll", "mouse", "media", "system", "text",
            "openApp", "openWebsite", "modifierHold", "switchProfile", "macro", "renameProfile", "duplicateProfile",
        ]
        if shortcutCount > 0 { kinds.append("appShortcut") }
        var actionFields: [Field] = [
            .init(name: "kind", schema: .init(name: "ActionKind", anyOf: kinds)),
            .init(name: "value", description: "Exact key chord or literal action value, or the full name of a menu command.",
                  schema: text, isOptional: true),
            .init(name: "evidence", description: "Exact words from the request naming the action.", schema: text, isOptional: true),
            .init(name: "alternateMenuTitle", description: "Translation of appCommand to the app menu language if needed.",
                  schema: text, isOptional: true),
            .init(name: "direction", schema: .init(name: "ScrollDirection", anyOf: ScrollDirection.allCases.map(\.rawValue)), isOptional: true),
            .init(name: "amount", description: "Scroll lines or smooth scroll pixels.",
                  schema: .init(type: Int.self), isOptional: true),
        ]
        if shortcutCount > 0 {
            actionFields.append(.init(name: "shortcut", description: "Explicitly selected previous option number.",
                                      schema: .init(type: Int.self, guides: [.range(1...shortcutCount)]), isOptional: true))
        }
        let edit = DynamicGenerationSchema(name: "Edit", properties: profile + [
            .init(name: "control", description: "A control ID, focusedControl, custom, or profile for rename/duplicate.",
                  schema: text, isOptional: true),
            .init(name: "targetEvidence", description: "The user's exact words naming this input.", schema: text, isOptional: true),
            .init(name: "customTrigger", description: "For custom inputs, give the combination, gesture, or transition identifier.",
                  schema: text, isOptional: true),
            .init(name: "action", schema: .init(name: "Action", properties: actionFields), isOptional: true),
            .init(name: "note", description: "Only the label explicitly requested by the user.", schema: text, isOptional: true),
            .init(name: "repeats", schema: .init(type: Bool.self), isOptional: true),
            .init(name: "activation", schema: .init(name: "Activation", anyOf: VirtualShuttleTrigger.allCases.map(\.rawValue)), isOptional: true),
        ])
        let transfer = DynamicGenerationSchema(name: "Transfer", properties: profile + [
            .init(name: "kind", schema: .init(name: "TransferKind", anyOf: ["copy", "move", "swap"])),
            .init(name: "source", description: "Source physical control ID.", schema: text),
            .init(name: "sourceEvidence", schema: text, isOptional: true),
            .init(name: "destination", description: "Destination physical control ID.", schema: text),
            .init(name: "destinationEvidence", schema: text, isOptional: true),
        ])
        let lookup = DynamicGenerationSchema(name: "Lookup", properties: [
            .init(name: "command", description: "Full menu command name. Omit to list shortcuts for the app.",
                  schema: text, isOptional: true),
            .init(name: "evidence", description: "Exact words naming that command.", schema: text, isOptional: true),
            .init(name: "alternateMenuTitle", schema: text, isOptional: true),
            .init(name: "topic", description: "Requested shortcut category.", schema: text, isOptional: true),
        ])
        var properties: [Field] = [.init(name: "kind", schema: .init(name: "Intent", anyOf: intents.map(\.rawValue)))]
        if intents.contains(.edit) { properties.append(.init(name: "edits", schema: .init(arrayOf: edit, maximumElements: 36), isOptional: true)) }
        if intents.contains(.transfer) {
            properties.append(.init(name: "transfers", schema: .init(arrayOf: transfer, maximumElements: 12), isOptional: true))
        }
        if intents.contains(.lookup) { properties.append(.init(name: "lookup", schema: lookup, isOptional: true)) }
        properties += [
            .init(name: "message", description: "A brief answer or one specific question.", schema: text, isOptional: true),
            .init(name: "missing", schema: .init(name: "Missing", anyOf: ["missingControl", "missingAction", "missingProfile"]),
                  isOptional: true),
        ]
        return try GenerationSchema(root: .init(name: "Draft", properties: properties), dependencies: [])
    }
    #endif

    private static func groundedCommand(_ command: String, evidence: String?, in request: String) -> Bool {
        let grounding = DialRequestGrounding(request: request, focus: nil)
        guard grounding.containsEvidence(command) else { return false }
        return evidence.map(grounding.containsEvidence) ?? true
    }

    private static func selectedOption(in request: String) -> Int? {
        guard !request.contains(#/(?i)\b(?:not|don.t|instead of|rather than|sauf|except|außer|salvo)\b/#) else { return nil }
        let options = request.matches(of: #/(?i)\b(?:option|opción|opcao|variante|alternativa)\s+([0-9]+)\b/#)
            .compactMap { Int($0.1) }
        if options.count == 1 { return options.first }
        return Int(request.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func profileAction(in request: String) -> PresetEditOperation.Kind? {
        let request = AssistantRequestSyntax.unquotedText(AssistantRequestSyntax.instructionAndNote(request).instruction)
        if request.contains(#/(?i)\b(?:rename|renomme|renombra|umbenennen)\b/#) { return .renameProfile }
        if request.contains(#/(?i)\b(?:duplicate|duplique|duplica|duplizieren)\b/#) { return .duplicateProfile }
        return nil
    }

    private static func quotedTypedText(in request: String) -> [String] {
        request.matches(of: #/(?i)\b(?:type|insert text|saisis|tape|tippe|escribe)\s+(?:"([^"]*)"|“([^”]*)”|'([^']*)'|‘([^’]*)’|«([^»]*)»)/#)
            .compactMap { match in [match.1, match.2, match.3, match.4, match.5].compactMap { $0 }.first.map(String.init) }
    }

    private static func optionReference(_ text: String) -> Int? {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .wholeMatch(of: #/(?i)(?:option|opción|opcao|variante|alternativa)\s+([0-9]+)/#)
            .flatMap { Int($0.1) }
    }

    private static func profile(for token: String?, among scopes: [Scope], allowsDuplicate: Bool) -> Scope? {
        if scopes.count == 1, !allowsDuplicate { return scopes.first }
        if let token { return scopes.first { $0.token == token } }
        return scopes.count == 1 ? scopes.first : nil
    }

    private static func physicalControl(
        _ name: String, evidence: String?, focus: PresetEditTarget?, grounding: DialRequestGrounding
    ) -> D100HControl? {
        let target = name == "focusedControl" ? focus : PresetEditTarget(name)
        guard let target, case .control(let control) = grounding.control(target, evidence: evidence) else { return nil }
        return control
    }

    private static func proposal(
        for draft: GeneratedDraft, scopes: [Scope], startingEdit: PresetEditOperation?,
        focusedTrigger: PresetEditTarget?, grounding: DialRequestGrounding, request: String,
        transferKind: PhysicalBindingTransfer.Kind?, previousChoices: [AppShortcutMatch], sources: ShortcutSources,
        settings: DialMappings, pending: PreparedPresetEdit?,
        progress: ((PresetEditStage) async -> Void)?, activity: AppleIntelligenceDraftActivity.Reporter?,
        trace: ((Trace) -> Void)?
    ) async throws -> DialIntelligencePlan {
        let edits = draft.edits ?? []
        let generatedTransfers = draft.transfers ?? []
        guard edits.count <= 36, generatedTransfers.count <= 12 else { throw IntelligenceDraftError.invalidResponse }
        let option = selectedOption(in: request)
        let requestedProfileAction = profileAction(in: request)
        let allowsDuplicate = requestedProfileAction == .duplicateProfile
        guard grounding.hasEditEvidence || transferKind != nil || option != nil || requestedProfileAction != nil else {
            return clarification(grounding.mentionedControls.isEmpty ? .missingControl : .missingAction, trace: trace)
        }
        var targets = scopes
        var operations = startingEdit.map { [$0] } ?? []
        let protectedTargets = grounding.protectedTargets
        let startingCount = operations.count
        var skippedProtectedMapping = false
        var menus: [String: ShortcutMenu] = [:]
        for edit in edits {
            guard let scope = profile(for: edit.profile, among: targets, allowsDuplicate: allowsDuplicate) else {
                return clarification(.missingProfile, trace: trace)
            }
            if let activation = edit.activation {
                if protectedTargets.contains(.activation) {
                    skippedProtectedMapping = true
                    continue
                }
                guard grounding.containsEvidence("virtual shuttle"),
                      let trigger = VirtualShuttleTrigger.allCases.first(where: {
                          $0.rawValue == activation || $0.title == activation
                      }), grounding.containsEvidence(trigger.title) || grounding.containsEvidence(trigger.rawValue) else {
                    return clarification(.missingAction, trace: trace)
                }
                operations.append(PresetEditOperation(kind: .binding, profileID: scope.id, trigger: "virtualShuttle",
                                                      action: "trigger", value: trigger.rawValue))
                continue
            }
            guard let action = edit.action else { return clarification(.missingAction, trace: trace) }
            if edit.control == "profile" {
                guard let kind = PresetEditOperation.Kind(rawValue: action.kind),
                      kind == .renameProfile || kind == .duplicateProfile,
                      requestedProfileAction == kind,
                      let name = action.value, grounding.containsEvidence(name) else {
                    return clarification(.missingAction, trace: trace)
                }
                var operation = PresetEditOperation(kind: kind, profileID: scope.id, name: name)
                if kind == .duplicateProfile {
                    guard !targets.contains(where: { $0.token == "new" }) else { throw IntelligenceDraftError.invalidResponse }
                    let id = UUID()
                    operation.newProfileID = id
                    targets.append(.init(token: "new", id: id.uuidString, name: name, bundleID: scope.bundleID))
                }
                operations.append(operation)
                continue
            }
            let input = switch edit.control {
            case "focusedControl": focusedTrigger
            case "custom": edit.customTrigger.flatMap(PresetEditTarget.init)
            default: edit.control.flatMap(PresetEditTarget.init)
            }
            if let input, protectedTargets.contains(input) {
                skippedProtectedMapping = true
                continue
            }
            guard let input, let target = grounding.control(input, evidence: edit.targetEvidence), target != .activation else {
                return clarification(.missingControl, trace: trace)
            }
            var operation = PresetEditOperation(kind: .binding, profileID: scope.id, trigger: identifier(for: target),
                                                action: action.kind)
            switch action.kind {
            case "shortcut":
                guard let key = grounding.shortcut(action.value, evidence: action.evidence) else {
                    return clarification(.missingAction, trace: trace)
                }
                operation.value = key
            case "appCommand", "appShortcut":
                let binding: ShortcutBinding
                if action.kind == "appShortcut" {
                    guard let option, option == action.shortcut, option > 0, option <= previousChoices.count else {
                        return clarification(.unverifiedShortcut, trace: trace)
                    }
                    binding = .previous(previousChoices[option - 1])
                } else {
                    guard let command = action.value, AppShortcutLookup.isValidQuery(command),
                          groundedCommand(command, evidence: action.evidence, in: request),
                          grounding.shortcut(command) == nil else {
                        return clarification(.unverifiedShortcut, trace: trace)
                    }
                    binding = .named(command, alternate: action.alternateMenuTitle)
                }
                if scope.id == nil {
                    guard case .named(let name, let alternate) = binding else {
                        return clarification(.unverifiedShortcut, trace: trace)
                    }
                    let exact = AssistantRequestSyntax.quotedRanges(in: request).contains { range in
                        AppShortcutLookup.words(in: String(request[range])) == AppShortcutLookup.words(in: name)
                    }
                    guard let match = standardShortcut(named: name, alternate: exact ? nil : alternate) else {
                        return clarification(.unverifiedShortcut, trace: trace)
                    }
                    operation.action = "shortcut"
                    operation.matchedShortcut = match
                    break
                }
                guard let bundleID = scope.bundleID else { return clarification(.missingApp, trace: trace) }
                if menus[bundleID] == nil {
                    await progress?(.lookingUpShortcuts)
                    menus[bundleID] = try await readShortcutMenus([bundleID], sources: sources, activity: activity).first
                }
                guard let menu = menus[bundleID] else { return clarification(.missingApp, trace: trace) }
                switch try await resolveShortcutBinding(binding, menu: menu, sources: sources, activity: activity, trace: trace) {
                case .match(let match):
                    operation.action = "shortcut"
                    operation.matchedShortcut = match
                case .reply(let reply):
                    return reply
                }
            case "scroll", "smoothScroll":
                guard let direction = action.direction, !grounding.hasLiteralKey else {
                    return clarification(.missingAction, trace: trace)
                }
                let directions = request.matches(of: #/(?i)\bscroll(?:ing)?\s+(up|down|left|right)\b/#)
                    .compactMap { ScrollDirection(rawValue: $0.1.lowercased()) }
                if !directions.isEmpty, !directions.contains(direction) {
                    return clarification(.missingAction, trace: trace)
                }
                let amount = action.amount ?? (action.kind == "scroll" ? 1 : 48)
                operation.value = "\(direction.rawValue):\(amount)"
            case "text":
                let quoted = quotedTypedText(in: request)
                if let literal = action.value, quoted.contains(literal) {
                    operation.value = literal
                } else if let value = grounding.shortcut(action.value, evidence: action.evidence), quoted.isEmpty {
                    operation.action = "shortcut"
                    operation.value = value
                } else {
                    guard let value = action.value, grounding.containsEvidence(value),
                          quoted.isEmpty,
                          request.contains(#/(?i)\b(?:type|insert text|saisis|tape|tippe|escribe)\b/#) else {
                        return clarification(.missingAction, trace: trace)
                    }
                    operation.value = value
                }
            case "none":
                guard request.contains(#/(?i)\b(?:clear|unassign|remove|erase|efface|supprime|entferne|borra|quita)\b/#) else {
                    return clarification(.missingAction, trace: trace)
                }
            case "mouse", "media", "system", "openApp", "openWebsite", "modifierHold", "switchProfile", "macro":
                guard let value = action.value, action.evidence.map(grounding.containsEvidence) ?? true else {
                    return clarification(.missingAction, trace: trace)
                }
                if action.kind == "modifierHold",
                   !request.contains(#/(?i)\b(?:hold|held|maintenir|maintiens|halten|mantener|manten)\b/#) {
                    return clarification(.missingAction, trace: trace)
                }
                operation.value = value
            default:
                return clarification(.missingAction, trace: trace)
            }
            let repeats = request.contains(#/(?i)\b(?:repeat\w*|r[ée]p[ée]t\w*|wiederhol\w*|repet\w*)\b/#)
                ? edit.repeats : nil
            switch target {
            case .control(let control):
                operation.note = grounding.note(edit.note)
                if control.supportsHold { operation.repeats = repeats }
            case .shuttle: operation.repeats = repeats
            default: break
            }
            operations.append(operation)
        }
        var transfers: [PhysicalBindingTransfer] = []
        for edit in generatedTransfers {
            guard !grounding.hasLiteralKey, let transferKind, edit.kind == transferKind else {
                return clarification(.missingAction, trace: trace)
            }
            guard let scope = profile(for: edit.profile, among: targets, allowsDuplicate: allowsDuplicate) else {
                return clarification(.missingProfile, trace: trace)
            }
            guard let source = physicalControl(edit.source, evidence: edit.sourceEvidence, focus: focusedTrigger, grounding: grounding),
                  let destination = physicalControl(edit.destination, evidence: edit.destinationEvidence, focus: focusedTrigger, grounding: grounding),
                  source != destination else { return clarification(.missingControl, trace: trace) }
            if protectedTargets.contains(.control(destination)) || edit.kind != .copy && protectedTargets.contains(.control(source)) {
                skippedProtectedMapping = true
                continue
            }
            if edit.kind != .swap, grounding.mentionedControls.count == 2,
               grounding.mentionedControls.first != .control(source),
               !request.contains(#/(?i)\b(?:from|depuis|desde|von)\b/#) {
                return clarification(.missingControl, trace: trace)
            }
            transfers.append(.init(kind: edit.kind, profileID: scope.id, source: source, destination: destination))
        }
        if skippedProtectedMapping, operations.count == startingCount, transfers.isEmpty { return unchangedMappingsReply() }
        if let reply = reservedBindingReply(operations, settings: settings, trace: trace) { return reply }
        let proposal = PresetEditProposal(operations: operations)
        if !transfers.isEmpty {
            if let reply = invalidTransfersReply(transfers, settings: settings, pending: pending, trace: trace) {
                return reply
            }
            return .transfer(proposal, transfers)
        }
        guard draft.kind == .edit, !edits.isEmpty else {
            return clarification(.missingAction, trace: trace)
        }
        return .proposal(proposal)
    }

}

enum IntelligenceDraftError: LocalizedError {
    case unavailable(String)
    case generationFailed, invalidResponse, missingProfile, invalidProfileName

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason): reason
        case .generationFailed:
            String(localized: "Apple Intelligence couldn’t finish. Try a shorter request with specific controls and actions.")
        case .invalidResponse:
            String(localized: "Apple Intelligence returned a draft Dial OSS couldn’t use. Try describing the controls and actions again.")
        case .missingProfile:
            String(localized: "The selected profile is no longer available.")
        case .invalidProfileName:
            String(localized: "Enter a name for the new profile.")
        }
    }
}
