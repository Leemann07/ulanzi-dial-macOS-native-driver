import Carbon.HIToolbox
import Foundation

@MainActor
func testSpecialistRespectsSpecifiedMenuPath() async throws {
    let source = AppShortcutSource(kind: .liveMenu, title: "TextEdit", url: nil)
    let elsewhere = AppShortcutMatch(command: "Inspect", menuPath: ["Format"],
                                    shortcut: .init(keyCode: UInt16(kVK_ANSI_I), modifiers: 0, keyName: "I"), source: source)
    let requested = AppShortcutMatch(command: "Inspect", menuPath: ["View"],
                                    shortcut: .init(keyCode: UInt16(kVK_ANSI_J), modifiers: 0, keyName: "J"), source: source)
    let plan = try await SpecialistFixture().plan("Welches Kürzel hat „Inspect“ im Menü View?",
        settings: SpecialistFixture.linkedSettings(), profile: .existing("editor"), menu: [elsewhere, requested]) { request in
        try expectEqual(request.role, .intent, "The exact title and menu already identify the available record")
        return .intent(.init(effect: .lookup))
    }
    guard case .reply(_, let matches) = plan else { try fail("Expected a sourced shortcut") }
    try expectEqual(matches.map(\.menuPath), [["View"]], "Return the command in the requested menu")
}

@MainActor
func testSpecialistRejectsWholeRequestAsProfileName() async throws {
    let prompt = "Make a copy of Top Right's existing action on Top Left, keeping its label and repeat interval."
    let plan = try await SpecialistFixture().plan(prompt, settings: SpecialistFixture.linkedSettings(),
                                                  profile: .existing("editor")) { request in
        switch request.role {
        case .intent: return .intent(.init(effect: .duplicateProfile, name: prompt))
        case .profile, .repair: return .draft(.init(identity: .init(profile: "p1", name: prompt)))
        default: try fail("A model-supplied request sentence is not a profile name")
        }
    }
    try expect(plan.proposedChanges == nil, "An assignment copy cannot create a profile with the request as its name")
}

@MainActor
func testSpecialistDoesNotTreatModifierProseAsChord() async throws {
    let plan = try await SpecialistFixture().plan("Pasa de Mayús a Control en la asignación de Top Left.") { request in
        switch request.role {
        case .intent: return .intent(.init(effect: .bind, control: "topLeft", controlText: "Top Left"))
        case .binding, .repair:
            return .draft(.init(bindings: [.init(control: "topLeft", action: "shortcut", value: "Shift+A", actionText: "Mayús a")]))
        default: try fail("A chord inferred from modifier prose must fail native verification")
        }
    }
    try expect(plan.proposedChanges == nil, "The preposition a must not become the A key")
}

@MainActor
func testSpecialistGroundsFullCompoundTarget() async throws {
    let plan = try await SpecialistFixture().plan("With Top Left held, have Turn Clockwise send F10.") { request in
        switch request.role {
        case .intent: return .intent(.init(effect: .bind, control: "topLeft", controlText: "Top Left"))
        case .binding:
            try expect(request.context.contains("topLeft+clockwise"), "Show the valid combination in context")
            return .draft(.init(bindings: [
                .init(control: "topLeft+clockwise", targetText: "Top Left held, have Turn Clockwise", action: "shortcut", value: "F10")
            ]))
        case .review:
            try expectEqual(request.delta.count, 1, "Review just the compound slot")
            return .review(.init(decision: .accept))
        default: try fail("The binding specialist can complete the initial component reference")
        }
    }
    let trigger = try unwrap(plan.proposedChanges?.proposal.operations.first?.trigger, "Expected a combination mapping")
    try expectEqual(PresetEditTarget(trigger), PresetEditTarget("topLeft+clockwise"), "Keep both components of the input")
}

@MainActor
func testSpecialistEditsCaptionWithoutReplacingAction() async throws {
    var settings = DialMappings(fallback: [.topLeft: .text("Original payload")])
    settings.setOptions(.init(note: "Old label"), for: .topLeft, profileID: nil)
    let plan = try await SpecialistFixture().plan("Change the label on Top Left to «New label».", settings: settings) { request in
        switch request.role {
        case .intent: return .intent(.init(effect: .revise, control: "topLeft", controlText: "Top Left"))
        case .revision:
            return .draft(.init(bindings: [.init(control: "topLeft", action: "keep", note: "New label",
                                                  noteText: "Change the label on Top Left to «New label»")]))
        case .review: return .review(.init(decision: .accept))
        default: try fail("A label edit should reach review with the current action intact")
        }
    }
    let proposal = try unwrap(plan.proposedChanges?.proposal, "Expected the label-only proposal")
    let staged = try PreparedPresetEdit(proposal, current: settings)
    try expectEqual(staged.after.action(for: .topLeft, profileID: nil), .text("Original payload"), "Keep the native action")
    try expectEqual(staged.after.options(for: .topLeft, profileID: nil).note, "New label", "Change only the label")
}
