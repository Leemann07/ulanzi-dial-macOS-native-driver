import Carbon.HIToolbox
import Foundation

@MainActor
final class SpecialistFixture {
    typealias Assistant = DialAssistantSpecialists

    private(set) var calls: [Assistant.Request] = []
    private(set) var receipts: [AssistantSpecialistStage] = []
    private(set) var fetched: [String] = []

    func plan(
        _ prompt: String, settings: DialMappings = .init(fallback: [:]),
        profile: DialIntelligencePlanner.Destination = .existing(nil), focus: PresetEditTarget? = nil,
        previous: [AppShortcutMatch] = [], pending: PreparedPresetEdit? = nil,
        menu: [AppShortcutMatch] = [], help: [AppShortcutMatch] = [],
        response: @escaping @MainActor (Assistant.Request) throws -> Assistant.Output
    ) async throws -> DialIntelligencePlan {
        let history = previous.isEmpty ? [] : [PresetEditMessage(role: .assistant, text: "", shortcuts: previous)]
        return try await DialIntelligencePlanner.plan(
            messages: history + [.init(role: .user, text: prompt)], settings: pending?.after ?? settings,
            profile: profile, focusedTrigger: focus, pendingEdits: pending?.operations ?? [],
            shortcutSources: .init(menu: { bundle in
                self.fetched.append("menu:" + bundle)
                return .init(appMenuShortcuts: menu)
            }, catalog: { bundle in
                self.fetched.append("help:" + bundle)
                return help
            }, documentation: { bundle, query in
                self.fetched.append("help:" + bundle + ":" + query)
                return help.filter { $0.command == query }
            }), pending: pending, specialistModel: { request in
                self.calls.append(request)
                return try response(request)
            }, strategy: .specialists, stages: { self.receipts.append($0) }
        )
    }

    static func linkedSettings() throws -> DialMappings {
        let app = try JSONDecoder().decode(ApplicationTarget.self, from: Data(
            #"{"id":"com.apple.TextEdit","name":"TextEdit","path":""}"#.utf8))
        return DialMappings(fallback: [:], profiles: [.init(application: app, name: "Editing", identifier: "editor")])
    }

    static func match(_ title: String, key: UInt16, label: String, source: AppShortcutSource.Kind = .liveMenu) -> AppShortcutMatch {
        .init(command: title, menuPath: source == .liveMenu ? ["File"] : nil,
              shortcut: .init(keyCode: key, modifiers: KeyboardModifiers.command.rawValue, keyName: label),
              source: .init(kind: source, title: "TextEdit", url: nil))
    }
}

@MainActor
func testSpecialistVerifiesTranslatedStandardShortcutInAllApplications() async throws {
    let fixture = SpecialistFixture()
    let saved = try SpecialistFixture.linkedSettings()
    let plan = try await fixture.plan("Je voudrais que Top Left déclenche Coller.", settings: saved) { request in
        switch request.role {
        case .intent:
            try expect(request.context.contains("Standard macOS command titles:"), "Offer the standard command catalogue")
            return .intent(.init(effect: .bind, control: "topLeft", controlText: "Top Left", commandText: "Coller",
                                 standardCommand: "Paste", language: "fr"))
        case .binding:
            try expectEqual(request.records, ["s1"], "Offer only the verified shortcut for the requested title")
            return .draft(.init(bindings: [
                .init(control: "topLeft", targetText: "Top Left", origin: .explicit, action: "appCommand",
                      actionText: "Coller", record: "s1"),
            ]))
        case .review:
            try expectEqual(request.delta.first?.profileID, nil, "Audit the change to All Applications")
            return .review(.init(decision: .accept))
        default: try fail("Unexpected specialist role: \(request.role)")
        }
    }
    let changes = try unwrap(plan.proposedChanges, "Expected a reviewed shortcut edit")
    let match = try unwrap(changes.proposal.operations.first?.matchedShortcut, "Keep the verified provenance")
    try expectEqual(match.source.kind, .standardMacOS, "Use documented macOS keys")
    try expectEqual(match.shortcut.label, "⌘V", "Apply the standard Paste shortcut")
    let reviewed = try PreparedPresetEdit(changes.proposal, current: saved, verifiedShortcuts: true)
    var expected = saved
    expected.setAction(.shortcut(match.shortcut), for: .topLeft, profileID: nil)
    try expectEqual(reviewed.after, expected, "Leave linked profiles intact")
    try expect(fixture.fetched.isEmpty, "Skip app-specific shortcut sources in All Applications")
}

@MainActor
func testSpecialistMenuEvidencePrecedesIntentAndLiteralTitleWins() async throws {
    let fixture = SpecialistFixture()
    let exact = SpecialistFixture.match("Print", key: UInt16(kVK_ANSI_P), label: "P")
    let similar = SpecialistFixture.match("Print Selection", key: UInt16(kVK_ANSI_S), label: "S")
    let reply = try await fixture.plan("Quel raccourci exécute « Print » ?", settings: SpecialistFixture.linkedSettings(),
                                       profile: .existing("editor"), menu: [similar, exact]) { request in
        try expectEqual(request.role, .intent, "Exact verified titles do not need a second interpretation")
        try expect(request.context.contains("Print Selection") && request.context.contains("Print · File"),
                   "The intent model sees app-specific alternatives before routing")
        return .intent(.init(effect: .lookup, commandText: "Print", language: "fr"))
    }
    guard case .reply(_, let found) = reply else { try fail("Return a sourced shortcut reply") }
    try expectEqual(found.map(\.command), [exact.command], "Never replace a full title with a related title")
    try expectEqual(found.first?.bundleIdentifier, "com.apple.TextEdit", "Stamp the choice with the verified app")
    try expectEqual(found.first?.keyboardInputSourceID, AppShortcutKeyboardLayout.currentInputSourceID(),
                    "Bind the offered choice to the current keyboard input source")
    try expectEqual(fixture.fetched, ["menu:com.apple.TextEdit"], "Read the scoped menu once")
}

@MainActor
func testSpecialistRejectsWrongVerifiedMenuTitleBeforeReview() async throws {
    let fixture = SpecialistFixture()
    let exact = SpecialistFixture.match("Print", key: UInt16(kVK_ANSI_P), label: "P")
    let unrelated = SpecialistFixture.match("Rename", key: UInt16(kVK_ANSI_R), label: "R")
    let prompt = "Could you revise Top Left to invoke “Print”?"
    let outcome = try await fixture.plan(prompt, settings: SpecialistFixture.linkedSettings(),
                                         profile: .existing("editor"), menu: [exact, unrelated]) { request in
        switch request.role {
        case .intent:
            return .intent(.init(effect: .revise, control: "topLeft", controlText: "Top Left", commandText: "Print"))
        case .revision, .repair:
            try expect(!request.context.contains("Rename · File"), "Only the requested exact title reaches binding and repair")
            return .draft(.init(bindings: [
                .init(control: "topLeft", targetText: "Top Left", action: "appCommand", actionText: "Print", record: "s2")
            ]))
        default: try fail("A wrong source record must be rejected before semantic review")
        }
    }
    try expect(outcome.proposedChanges == nil, "Never draft a chord for another menu command")
    try expectEqual(fixture.calls.map(\.role), [.intent, .revision, .repair], "Permit one targeted repair")
    try expect(fixture.receipts.contains { $0.stage == "validation" && $0.outcome == "rejected" },
               "Report the rejected shortcut provenance")
}

@MainActor
func testSpecialistAuditsGroundedMenuBindingWithoutRegeneratingIt() async throws {
    let fixture = SpecialistFixture()
    let exact = SpecialistFixture.match("Print", key: UInt16(kVK_ANSI_P), label: "P")
    let similar = SpecialistFixture.match("Print Selection", key: UInt16(kVK_ANSI_S), label: "S")
    let settings = try SpecialistFixture.linkedSettings()
    let outcome = try await fixture.plan("I'd like the Top Left button to invoke “Print” in TextEdit.",
                                         settings: settings, profile: .existing("editor"), menu: [exact, similar]) { request in
        switch request.role {
        case .intent:
            return .intent(.init(effect: .bind, profile: "", control: "topLeft", controlText: "Top Left",
                                 commandText: "Print", missing: .missingProfile))
        case .review:
            let row = try unwrap(request.delta.first, "Audit the actual native mapping")
            try expectEqual(row.profileID, "editor", "Use the selected preset")
            try expectEqual(row.target, "topLeft", "Use the explicitly named input")
            return .review(.init(decision: .accept))
        default: try fail("The exact source and input already provide every required binding field")
        }
    }
    let operation = try unwrap(outcome.proposedChanges?.proposal.operations.first, "Propose the verified shortcut")
    try expectEqual(operation.matchedShortcut?.command, "Print", "Preserve the exact source record")
    try expectEqual(operation.matchedShortcut?.bundleIdentifier, "com.apple.TextEdit", "Preserve app provenance")
}

@MainActor
func testSpecialistKeepsCommandMetadataOutOfPhysicalTransfer() async throws {
    let fixture = SpecialistFixture()
    let settings = try SpecialistFixture.linkedSettings()
    let staged = try PreparedPresetEdit(.init(operations: [
        .init(kind: .binding, profileID: "editor", trigger: "topLeft", action: "shortcut", value: "Control+F7", note: "Trim"),
    ]), current: settings)
    let outcome = try await fixture.plan("For this workflow, copy the “Trim” mapping on Top Left to Top Middle, leaving the original setting.",
                                         settings: settings, profile: .existing("editor"), pending: staged) { request in
        switch request.role {
        case .intent:
            return .intent(.init(effect: .transfer, profile: "p1", commandText: "", option: 1, priorText: "Top Left", transfer: .copy))
        case .revision:
            try expect(request.records.isEmpty, "A physical transfer uses existing mappings")
            return .draft(.init(transfers: [
                .init(kind: .copy, source: "topLeft", destination: "topMiddle", sourceText: "Top Left", destinationText: "Top Middle"),
            ]))
        case .review:
            try expectEqual(request.delta.map(\.target), ["topMiddle"], "Audit only the changed copy destination")
            return .review(.init(decision: .accept))
        default: try fail("A copy needs no application shortcut or repair")
        }
    }
    let edits = try unwrap(outcome.proposedChanges, "Propose the copy after native validation")
    try expectEqual(edits.transfers.count, 1, "Return the physical transfer")
    try expectEqual(edits.transfers.first?.source, .topLeft, "Keep the existing binding as the source")
}

@MainActor
func testSpecialistRepairsLiteralChordAfterUnsafeClear() async throws {
    let fixture = SpecialistFixture()
    let outcome = try await fixture.plan("I'd like to revise the Top Left setting to F8 while I work.") { request in
        switch request.role {
        case .intent:
            return .intent(.init(effect: .revise, control: "topLeft", controlText: "Top Left"))
        case .revision:
            return .draft(.init(bindings: [.init(control: "topLeft", action: "none")]))
        case .repair:
            try expectEqual(request.issue, .missingAction, "Report the contradictory clear to repair")
            return .draft(.init(bindings: [.init(control: "topLeft", action: "shortcut", value: "F8", actionText: "F8")]))
        case .review:
            try expect(request.delta.contains { $0.target == "topLeft" && $0.after.contains("F8") },
                       "Audit the actual native before-and-after state")
            return .review(.init(decision: .accept))
        default: try fail("Unexpected role")
        }
    }
    try expectEqual(outcome.proposedChanges?.proposal.operations.first?.value?.uppercased(), "F8", "Keep the exact literal chord")
    try expectEqual(fixture.calls.map(\.role), [.intent, .revision, .repair, .review], "Validate before review and repair once")
}

@MainActor
func testSpecialistReviewerCanRejectBothProposalsWithoutPublishing() async throws {
    let fixture = SpecialistFixture()
    let outcome = try await fixture.plan("For my desk setup, Top Left should show all open windows.") { request in
        switch request.role {
        case .intent: return .intent(.init(effect: .bind, control: "topLeft", controlText: "Top Left"))
        case .binding, .repair:
            return .draft(.init(bindings: [.init(control: "topLeft", action: "system", value: "showDesktop",
                                                  actionText: "show all open windows")]))
        case .review:
            try expectEqual(request.delta.first?.target, "topLeft", "Review the real binding")
            try expectEqual(request.delta.first?.after, SystemCommand.showDesktop.title, "Review the actual native action")
            return .review(.init(decision: .repair, issue: .missingAction))
        default: try fail("Unexpected role")
        }
    }
    try expect(outcome.proposedChanges == nil, "Reject the wrong native action after the one repair")
    try expectEqual(fixture.calls.map(\.role), [.intent, .binding, .review, .repair, .review], "At most five calls")
    try expect(!fixture.receipts.contains { $0.stage == "publish" && $0.outcome == "completed" }, "Unsafe proposals are never published")
}

@MainActor
func testSpecialistBlocksUnselectedProfileAndUnsolicitedLayout() async throws {
    let settings = try SpecialistFixture.linkedSettings()
    var two = settings
    two.profiles.append(.init(application: settings.profiles[0].application, name: "Personal", identifier: "home"))
    let scope = SpecialistFixture()
    let declined = try await scope.plan("I need F8 on Top Left but haven't chosen Editing or Personal.",
                                        settings: two, profile: .any) { request in
        try expectEqual(request.role, .intent, "No edit specialist before profile scope is resolved")
        return .intent(.init(effect: .bind, profile: "p1", profileText: "Editing", control: "topLeft"))
    }
    try expect(declined.proposedChanges == nil, "A guessed alternative profile is not a destination")

    let layout = SpecialistFixture()
    let notLayout = try await layout.plan("For this profile, could you set F11 on Top Right?") { request in
        try expectEqual(request.role, .intent, "Do not let an explicit chord and control widen into arbitrary layout")
        return .intent(.init(effect: .layout))
    }
    try expect(notLayout.proposedChanges == nil, "Never stage a broader layout in response to a literal assignment")
}

@MainActor
func testSpecialistUsesStagedFocusAndPreservesOptions() async throws {
    let fixture = SpecialistFixture()
    var saved = DialMappings(fallback: [:])
    let existing = try unwrap(DocumentedShortcutKeyboard(layout: nil).parse("F7"), "Get the existing function key")
    saved.setAction(.shortcut(existing), for: .topRight, profileID: nil)
    saved.setOptions(.init(note: "Keep my label", repeatMode: .interval(milliseconds: 350)), for: .topRight, profileID: nil)
    let first = try PreparedPresetEdit(.init(operations: [
        .init(kind: .binding, trigger: "topLeft", action: "shortcut", value: "F8"),
        .init(kind: .binding, trigger: "topRight", action: "shortcut", value: "Control+F9"),
    ]), current: saved)
    let next = try PreparedPresetEdit(.init(operations: [
        .init(kind: .binding, trigger: "topRight", action: "shortcut", value: "Control+F10"),
    ]), current: saved, revising: first)
    let outcome = try await fixture.plan("Replace Control with Command in that last change.", pending: next) { request in
        switch request.role {
        case .intent: return .intent(.init(effect: .revise, control: "topRight", controlText: "that last change", origin: .staged))
        case .followUp:
            try expect(request.context.contains("Latest staged controls in all: topRight"),
                       "Capture the actual latest change, not all pending mappings")
            return .followUp(.init(effect: .modifierOnly, reference: "Replace Control with Command",
                                   fromModifier: "Control", toModifier: "Command"))
        case .review:
            try expectEqual(request.delta.count, 1, "Audit only this turn's edit")
            let delta = try unwrap(request.delta.first, "A revised change is present")
            try expect(delta.before.contains("⌃") && delta.after.contains("⌘") && !delta.optionsChanged,
                       "Show both actual chords and preserve label and interval")
            return .review(.init(decision: .accept))
        default: try fail("Unexpected role")
        }
    }
    let revised = try unwrap(outcome.proposedChanges, "Draft the persisted operation")
    let final = try PreparedPresetEdit(revised.proposal, current: saved, revising: next)
    try expectEqual(final.after.options(for: .topRight, profileID: nil), saved.options(for: .topRight, profileID: nil),
                    "Preserve the existing label and interval")
}

@MainActor
func testSpecialistAuditsStagedModifierReplacementAfterUnresolvedIntent() async throws {
    let fixture = SpecialistFixture()
    let settings = DialMappings(fallback: [:])
    let staged = try PreparedPresetEdit(.init(operations: [
        .init(kind: .binding, trigger: "topLeft", action: "shortcut", value: "Control+Shift+F7", note: "Trim"),
    ]), current: settings)
    let outcome = try await fixture.plan("Replace Control with Command in that last change.", pending: staged) { request in
        switch request.role {
        case .intent:
            return .intent(.init(effect: .unchanged, control: "topMiddle", origin: .explicit, missing: .missingAction))
        case .followUp:
            return .followUp(.init(effect: .modifierOnly, reference: "Replace Control with Command",
                                   fromModifier: "Control", toModifier: "Command"))
        case .review:
            let row = try unwrap(request.delta.first, "Audit the actual staged shortcut")
            try expectEqual(row.target, "topLeft", "Use the one staged input")
            try expect(row.after.contains("⌘") && row.after.contains("⇧") && !row.after.contains("⌃"),
                       "Preserve Shift and replace only Control")
            try expect(!row.optionsChanged, "Keep the staged binding's metadata")
            return .review(.init(decision: .accept))
        default: try fail("Only the reviewer interprets whether the exact modifier replacement satisfies the request")
        }
    }
    try expectEqual(outcome.proposedChanges?.proposal.operations.first?.trigger, "topLeft", "Draft only the reviewed revision")
}

@MainActor
func testSpecialistConsultsExactHelpBeforeReturningShorterLiveTitle() async throws {
    let fixture = SpecialistFixture()
    let shorter = SpecialistFixture.match("Export", key: UInt16(kVK_ANSI_R), label: "R")
    let documented = SpecialistFixture.match("Export as PDF", key: UInt16(kVK_ANSI_E), label: "E", source: .bundledHelp)
    let outcome = try await fixture.plan("What is the “Export as PDF” shortcut?", settings: SpecialistFixture.linkedSettings(),
                                         profile: .existing("editor"), menu: [shorter], help: [documented]) { request in
        try expectEqual(request.role, .intent, "A proven exact title can be returned without model selection")
        // A model mistaking the exact quoted command for a shorter one does not choose the answer.
        return .intent(.init(effect: .lookup, commandText: "Export"))
    }
    guard case .reply(_, let found) = outcome else { try fail("Return the documented shortcut") }
    try expectEqual(found.map(\.command), [documented.command], "Look beyond the misleading live title")
    try expectEqual(found.first?.source.kind, .bundledHelp, "Retain source attribution")
}

@MainActor
func testSpecialistAuditsCompetingQuotedTitles() async throws {
    let fixture = SpecialistFixture()
    let print = SpecialistFixture.match("Print", key: UInt16(kVK_ANSI_P), label: "P")
    let rename = SpecialistFixture.match("Rename", key: UInt16(kVK_ANSI_R), label: "R")
    let outcome = try await fixture.plan("What is the shortcut for “Print”, not “Rename”?",
                                         settings: SpecialistFixture.linkedSettings(), profile: .existing("editor"),
                                         menu: [print, rename]) { request in
        switch request.role {
        case .intent: return .intent(.init(effect: .lookup, commandText: "Rename"))
        case .shortcut:
            try expect(request.context.contains("Print · File") && request.context.contains("Rename · File"),
                       "Keep both literal references visible")
            return .shortcut(.init(records: ["s2"]))
        case .review:
            try expectEqual(request.records, ["s2"], "Audit a selected record against the original request")
            return .review(.init(decision: .clarify, issue: .unverifiedShortcut))
        default: try fail("A lookup never runs an edit specialist")
        }
    }
    guard case .reply(_, let matches) = outcome else { try fail("Reject the irrelevant verified shortcut") }
    try expect(matches.isEmpty, "Never present a record rejected by relevance review")
}

@MainActor
func testSpecialistCannotDropLiteralModifierOrPromoteLabelToPayload() async throws {
    for action in ["shortcut", "text"] {
        let fixture = SpecialistFixture()
        let outcome = try await fixture.plan("For this workspace, revise Top Left to send Control+F8 and call it “Example”.") { request in
            switch request.role {
            case .intent: return .intent(.init(effect: .revise, control: "topLeft", controlText: "Top Left"))
            case .revision, .repair:
                let value = action == "shortcut" ? "F8" : "Example"
                return .draft(.init(bindings: [.init(control: "topLeft", action: action, value: value, actionText: value)]))
            default: try fail("Reject the conflicting literal chord before model review")
            }
        }
        try expect(outcome.proposedChanges == nil, "The exact modifier and action must survive model interpretation")
    }
}

@MainActor
func testSpecialistResolvesLocalizedModifierNames() async throws {
    let fixture = SpecialistFixture()
    let outcome = try await fixture.plan("Espero que al pulsar Top Left se envíe Comando+Opción+F8.") { request in
        switch request.role {
        case .intent:
            try expect(request.context.contains("command+option+f8"), "Extract physical modifiers from the user's key labels")
            return .intent(.init(effect: .bind, control: "topLeft", controlText: "Top Left", language: "es"))
        case .review:
            try expectEqual(request.delta.first?.target, "topLeft", "Review the exact physical input")
            return .review(.init(decision: .accept))
        default: try fail("Unexpected role")
        }
    }
    try expectEqual(outcome.proposedChanges?.proposal.operations.first?.value?.lowercased(), "command+option+f8",
                    "Preserve the complete literal chord independently of the spelling")
}

@MainActor
func testSpecialistKeepsAuthoritativeScopeForHighlightedLiteral() async throws {
    for missingProfile in [false, true] {
        let fixture = SpecialistFixture()
        let settings = try SpecialistFixture.linkedSettings()
        let outcome = try await fixture.plan("Could you put F8 on the highlighted control while I'm editing?",
                                             settings: settings, focus: .control(.topRight)) { request in
            switch request.role {
            case .intent:
                try expect(!request.context.contains("Verified menu entries"), "Prose does not authorize reading another preset’s app")
                if missingProfile {
                    return .intent(.init(effect: .clarify, missing: .missingProfile))
                }
                return .intent(.init(effect: .bind, profile: "p1", control: "topRight", controlText: "Top Right", origin: .explicit))
            case .review:
                let delta = try unwrap(request.delta.first, "Review the actual focused draft")
                try expectEqual(delta.target, "topRight", "Use the actual highlighted control")
                try expect(delta.profileID == nil && delta.after.contains("F8"), "Stay in All Applications and use the literal chord")
                return .review(.init(decision: .accept))
            default:
                try fail("A fully grounded assignment does not need an additional binding call")
            }
        }
        try expectEqual(fixture.fetched, [], "No unrelated menu reads")
        try expectEqual(outcome.proposedChanges?.proposal.operations.count, 1, "Draft only the highlighted binding")
        let change = try unwrap(outcome.proposedChanges?.proposal.operations.first, "Draft the highlighted binding")
        try expect(change.profileID == nil && change.trigger == "topRight", "Keep the preset selected by the caller")
    }

    let fixture = SpecialistFixture()
    let outcome = try await fixture.plan("For the preset “Editing”, set Top Right to F8.",
                                         settings: SpecialistFixture.linkedSettings()) { request in
        try expectEqual(request.role, .intent, "Do not stage a binding in the displayed preset when a different one is named")
        return .intent(.init(effect: .bind, profile: "all", control: "topRight"))
    }
    try expect(outcome.proposedChanges == nil, "Ask about the explicitly named foreign preset")
}

@MainActor
func testSpecialistExactTitleDoesNotBecomeAnApplicationReference() async throws {
    let menu = SpecialistFixture.match("Imprimir", key: UInt16(kVK_ANSI_P), label: "P")
    let fixture = SpecialistFixture()
    let outcome = try await fixture.plan("En TextEdit, ¿qué atajo ejecuta « Imprimir »?",
                                         settings: SpecialistFixture.linkedSettings(), profile: .existing("editor"), menu: [menu]) { request in
        try expectEqual(request.role, .intent, "Use the exact scoped record without another model call")
        return .intent(.init(effect: .lookup, applicationText: "Imprimir"))
    }
    guard case .reply(_, let found) = outcome else { try fail("Reply with the verified shortcut") }
    try expectEqual(found.map(\.command), ["Imprimir"], "Treat the grounded quote as the command and TextEdit as the scoped app")
    try expectEqual(found.first?.bundleIdentifier, "com.apple.TextEdit", "Retain the real app identity")
}

@MainActor
func testSpecialistRechecksPriorOptionAndStopsOnCancellation() async throws {
    let old = SpecialistFixture.match("Print", key: UInt16(kVK_ANSI_P), label: "P")
    let new = SpecialistFixture.match("Print", key: UInt16(kVK_ANSI_R), label: "R")
    let fixture = SpecialistFixture()
    let stale = try await fixture.plan("Use option 1 for the selected control.", settings: SpecialistFixture.linkedSettings(),
                                       profile: .existing("editor"), focus: .control(.topLeft), previous: [old], menu: [new]) { request in
        switch request.role {
        case .intent:
            return .intent(.init(effect: .bind, control: "topLeft", controlText: "selected control", origin: .focus, option: 1))
        case .followUp:
            return .followUp(.init(effect: .priorShortcut, reference: "option 1", option: 1))
        default: try fail("Recheck the selected shortcut before drafting")
        }
    }
    try expect(stale.proposedChanges == nil, "Never trust a stale recorded shortcut")

    let cancelled = SpecialistFixture()
    do {
        _ = try await cancelled.plan("F11 should be on Top Left for this workflow.") { request in
            switch request.role {
            case .intent: return .intent(.init(effect: .bind, control: "topLeft", controlText: "Top Left"))
            case .binding: return .draft(.init(bindings: [.init(control: "topLeft", action: "shortcut", value: "F11")]))
            case .review: throw CancellationError()
            default: try fail("Cancellation must not enter repair")
            }
        }
        try fail("Cancellation must stop the turn")
    } catch is CancellationError {}
    try expect(cancelled.receipts.contains { $0.stage == "publish" && $0.outcome == "cancelled" },
               "Trace cancellation before preview")
}

@MainActor
func testSpecialistPreservesNamedStagedKeyInLocalizedCorrection() async throws {
    let fixture = SpecialistFixture()
    let saved = DialMappings(fallback: [:])
    let staged = try PreparedPresetEdit(.init(operations: [
        .init(kind: .binding, trigger: "topMiddle", action: "shortcut", value: "Option+Shift+F6", note: "Fenêtre"),
        .init(kind: .binding, trigger: "topRight", action: "shortcut", value: "F4"),
    ]), current: saved)
    let outcome = try await fixture.plan(
        "Dans la proposition en cours, remplace Maj par Contrôle sur Top Middle. Garde F6 et la description.",
        pending: staged
    ) { request in
        switch request.role {
        case .intent: return .intent(.init(effect: .lookup))
        case .followUp:
            try expect(request.context.contains("Staged shortcut topMiddle:") && request.context.contains("key: F6"),
                       "Provide the staged key even when another input was also changed")
            return .followUp(.init(effect: .modifierOnly, reference: "remplace Maj par Contrôle",
                                   fromModifier: "Maj", toModifier: "Contrôle"))
        case .review:
            try expectEqual(request.delta.map(\.target), ["topMiddle"], "Revise the named staged input alone")
            try expect(request.delta.allSatisfy { !$0.optionsChanged }, "Keep the staged label and repeat options")
            return .review(.init(decision: .accept))
        default: try fail("Do not synthesize a different chord or look up a menu command for a modifier-only revision")
        }
    }
    let revised = try unwrap(outcome.proposedChanges?.proposal, "Stage the contextual correction")
    let final = try PreparedPresetEdit(revised, current: saved, revising: staged)
    guard case .shortcut(let key) = final.after.action(for: .topMiddle, profileID: nil) else {
        try fail("Keep the staged function key")
    }
    try expectEqual(key.modifiers, (KeyboardModifiers.control.rawValue | KeyboardModifiers.option.rawValue),
                    "Replace only Shift with Control")
    try expectEqual(key.keyName, "F6", "Retain the base key")
    try expectEqual(final.after.options(for: .topMiddle, profileID: nil).note, "Fenêtre", "Retain the staged label")
    try expectEqual(final.after.action(for: .topRight, profileID: nil), staged.after.action(for: .topRight, profileID: nil),
                    "Retain the other staged binding")
}

@MainActor
func testSpecialistSelectsPriorShortcutInAdvertisedOrder() async throws {
    let fixture = SpecialistFixture()
    let first = SpecialistFixture.match("Find Next", key: UInt16(kVK_ANSI_G), label: "G")
    let second = SpecialistFixture.match("Find Previous", key: UInt16(kVK_ANSI_R), label: "R")
    let outcome = try await fixture.plan("Affecte le deuxième raccourci de ta réponse à Top Right.",
                                         settings: SpecialistFixture.linkedSettings(), profile: .existing("editor"),
                                         previous: [first, second], menu: [second, first]) { request in
        switch request.role {
        case .intent: return .intent(.init(effect: .clarify, missing: .ambiguousShortcut))
        case .followUp:
            try expect(request.context.contains("1. Find Next") && request.context.contains("2. Find Previous"),
                       "Retain the displayed order independently of the current menu order")
            return .followUp(.init(effect: .priorShortcut, reference: "deuxième raccourci de ta réponse", option: 2))
        case .review:
            try expectEqual(request.records, ["prior2"], "Review the one freshly verified source record")
            return .review(.init(decision: .accept))
        default: try fail("Use the selected prior record without generating a new chord")
        }
    }
    let binding = try unwrap(outcome.proposedChanges?.proposal.operations.first, "Draft the selected option")
    try expectEqual(binding.trigger, "topRight", "Use only the explicitly named control")
    try expectEqual(binding.matchedShortcut?.command, second.command, "Bind the advertised second option")
    try expectEqual(binding.matchedShortcut?.shortcut, second.shortcut, "Preserve the fresh verified shortcut")
}
