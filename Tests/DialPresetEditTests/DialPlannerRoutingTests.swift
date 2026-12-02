import Carbon.HIToolbox
import Foundation

private enum StubModelFailure: Error { case unavailable }

@MainActor
private final class PlannerFixture {
    let settings: DialMappings
    let menu: [AppShortcutMatch]
    let help: AppShortcutMatch
    private let profileID = "editor"
    private let bundleID = "org.example.PreviewEditor"
    private(set) var modelRequests: [DialIntelligencePlanner.ModelRequest] = []
    private(set) var menuRequests: [String] = []
    private(set) var catalogRequests: [String] = []
    private(set) var helpQueries: [String] = []
    private(set) var events: [DialIntelligencePlanner.Trace] = []

    init() throws {
        var profile = DialProfile(name: "Editing", identifier: profileID)
        profile.application = try JSONDecoder().decode(ApplicationTarget.self, from: Data(
            #"{"id":"org.example.PreviewEditor","name":"Preview Editor","path":""}"#.utf8
        ))
        profile.overrides = [.topLeft: .media(.mute), .topRight: .media(.playPause)]
        settings = DialMappings(fallback: [:], profiles: [profile])

        let menuSource = AppShortcutSource(kind: .liveMenu, title: "Preview Editor", url: nil)
        menu = [
            AppShortcutMatch(command: "Ripple Delete", menuPath: ["Clip"], shortcut: .defaultShortcut, source: menuSource),
            AppShortcutMatch(command: "Trim Clip", menuPath: ["Clip"],
                             shortcut: .init(keyCode: UInt16(kVK_F9), modifiers: 0, keyName: "F9"), source: menuSource),
            AppShortcutMatch(command: "Trim Clip", menuPath: ["Edit"],
                             shortcut: .init(keyCode: UInt16(kVK_F10), modifiers: 0, keyName: "F10"), source: menuSource),
        ]
        help = AppShortcutMatch(command: "Reveal Frame", menuPath: ["Timeline"],
                                shortcut: .init(keyCode: UInt16(kVK_F8), modifiers: 0, keyName: "F8"),
                                source: .init(kind: .bundledHelp, title: "Preview Editor Help",
                                              url: URL(string: "https://example.invalid/editor#reveal-frame")))
    }

    func plan(
        _ prompt: String, generated: String? = nil, history: [PresetEditMessage] = [], mappings: DialMappings? = nil,
        destination: DialIntelligencePlanner.Destination? = nil, pending: PreparedPresetEdit? = nil
    ) async throws -> DialIntelligencePlan {
        let sources = DialIntelligencePlanner.ShortcutSources(menu: { bundleID in
            self.menuRequests.append(bundleID)
            return DriverResponse(appMenuShortcuts: bundleID == self.bundleID ? self.menu : [])
        }, catalog: { bundleID in
            self.catalogRequests.append(bundleID)
            return bundleID == self.bundleID ? [self.help] : []
        }, documentation: { bundleID, command in
            self.helpQueries.append(command)
            guard self.bundleID == bundleID else { return [] }
            return AppShortcutLookup.rankedMatches([self.help], query: command)
        })
        return try await DialIntelligencePlanner.plan(
            messages: history + [.init(role: .user, text: prompt)], settings: pending?.after ?? mappings ?? settings,
            profile: destination ?? .existing(profileID), pendingEdits: pending?.operations ?? [], shortcutSources: sources,
            model: { input in
                self.modelRequests.append(input)
                guard let generated else { throw StubModelFailure.unavailable }
                return try JSONDecoder().decode(DialIntelligencePlanner.GeneratedDraft.self, from: Data(generated.utf8))
            }, trace: { self.events.append($0) }, pending: pending
        )
    }

    func prepare(_ plan: DialIntelligencePlan, mappings: DialMappings? = nil, pending: PreparedPresetEdit? = nil) throws -> PreparedPresetEdit {
        guard let changes = plan.proposedChanges else { try fail("Expected a reviewed edit") }
        return try PreparedPresetEdit(changes.proposal, current: mappings ?? settings, verifiedShortcuts: true,
                                      revising: pending, physicalTransfers: changes.transfers)
    }

    func expectNoLookups() throws {
        try expect(menuRequests.isEmpty && catalogRequests.isEmpty && helpQueries.isEmpty,
                   "An app-linked profile should not trigger unrelated shortcut lookups")
    }

    func expectBinding(_ edit: PreparedPresetEdit, _ control: D100HControl, _ action: DialAction) throws {
        try expectEqual(edit.after.action(for: control, profileID: profileID), action, "Prepare the grounded binding")
    }
}

@MainActor
func testPlannerLiteralAndTransferSkipProviders() async throws {
    let fixture = try PlannerFixture()
    let literal = try await fixture.plan("Map Top Left to Space.")
    try fixture.expectBinding(fixture.prepare(literal), .topLeft, .shortcut(.defaultShortcut))

    let transfer = try await fixture.plan("Swap Top Left and Top Right.")
    let swapped = try fixture.prepare(transfer)
    try fixture.expectBinding(swapped, .topLeft, .media(.playPause))
    try fixture.expectBinding(swapped, .topRight, .media(.mute))
    try expect(fixture.modelRequests.isEmpty, "Explicit bindings and transfers should require zero model calls")
    try expectEqual(fixture.events, [.route(.literalEdit), .route(.transfer)], "Report the two literal routes")
    try fixture.expectNoLookups()
}

@MainActor
func testPlannerStagesPairedScrollDirections() async throws {
    let fixture = try PlannerFixture()
    var saved = fixture.settings
    saved.setOptions(.init(note: "Previous direction"), for: .counterclockwise, profileID: "editor")
    let cases: [(String, ScrollDirection, ScrollDirection)] = [
        ("Counterclockwise jog should scroll down, and Clockwise jog should scroll up.", .down, .up),
        ("Counterclockwise jog should scroll left, and Clockwise jog should scroll right.", .left, .right),
        ("Turn Clockwise should scroll down; Turn Counterclockwise should scroll up.", .up, .down),
    ]
    for strategy in [DialIntelligencePlanner.Strategy.current, .specialists] {
        for (request, counterclockwise, clockwise) in cases {
            var routes: [DialIntelligencePlanner.Trace] = []
            let plan = try await DialIntelligencePlanner.plan(
                messages: [.init(role: .user, text: request)], settings: saved, profile: .existing("editor"),
                focusedTrigger: .control(.topLeft), model: { _ in try fail("Literal scroll directions need no model call") },
                trace: { routes.append($0) }, specialistModel: { _ in try fail("Literal scroll directions need no specialist") },
                strategy: strategy
            )
            let prepared = try fixture.prepare(plan, mappings: saved)
            var expected = saved
            expected.setAction(.scroll(counterclockwise, lines: 1), for: .counterclockwise, profileID: "editor")
            expected.setAction(.scroll(clockwise, lines: 1), for: .clockwise, profileID: "editor")
            try expectEqual(prepared.before, saved, "Keep the saved profile until review")
            try expectEqual(prepared.after, expected, "Stage only the two requested scroll mappings and keep their metadata")
            try expectEqual(routes, [.route(.literalEdit)], "Use the same literal route on both strategies")
        }
    }
}

private func clipboardMappings() -> DialMappings {
    var saved = DialMappings()
    let command = KeyboardModifiers.command.rawValue
    saved.setAction(.shortcut(.init(keyCode: UInt16(kVK_ANSI_C), modifiers: command, keyName: "C")), for: .topLeft, profileID: nil)
    saved.setOptions(.init(note: "Copy", repeatMode: .hold), for: .topLeft, profileID: nil)
    saved.setAction(.shortcut(.init(keyCode: UInt16(kVK_ANSI_V), modifiers: command, keyName: "V")), for: .topRight, profileID: nil)
    saved.setOptions(.init(note: "Paste", repeatMode: .interval(milliseconds: 300)), for: .topRight, profileID: nil)
    saved.setAction(.text("Copy only the formatting"), for: .topMiddle, profileID: nil)
    saved.setOptions(.init(note: "Copy Style"), for: .topMiddle, profileID: nil)
    return saved
}

@MainActor
func testPlannerStagesStandardMacOSShortcutsInAllApplications() async throws {
    let fixture = try PlannerFixture()
    var saved = fixture.settings
    saved.profiles.append(.init(name: "Copy", identifier: "copy-profile"))
    for strategy in [DialIntelligencePlanner.Strategy.current, .specialists] {
        let plan = try await DialIntelligencePlanner.plan(
            messages: [.init(role: .user, text: "In All Applications, map Top Left to Copy.")], settings: saved,
            profile: .existing(nil), shortcutSources: .init(menu: { _ in .init(error: "Unexpected app lookup") },
                                                            catalog: { _ in [] }, documentation: { _, _ in [] }),
            model: { _ in try fail("A complete standard shortcut assignment needs no model call") },
            specialistModel: { _ in try fail("A complete standard shortcut assignment needs no specialist") }, strategy: strategy
        )
        let operation = try unwrap(plan.proposedChanges?.proposal.operations.first, "Expected a verified binding")
        let source = try unwrap(operation.matchedShortcut, "Keep the standard shortcut evidence")
        try expectEqual(source.source.kind, .standardMacOS, "Use the macOS keyboard shortcut guide")
        try expectEqual(source.shortcut.label, "⌘C", "Resolve Copy on the current keyboard layout")
        let reviewed = try fixture.prepare(plan, mappings: saved)
        var expected = saved
        expected.setAction(.shortcut(source.shortcut), for: .topLeft, profileID: nil)
        try expectEqual(reviewed.before, saved, "Keep the saved mappings until approval")
        try expectEqual(reviewed.after, expected, "Stage the shared binding and keep the app-specific overrides")
    }

    let translated = try await fixture.plan("Assigne Top Right à Coller.", generated: #"""
    {"kind":"edit","edits":[{"profile":"all","control":"topRight","action":{"kind":"appCommand","value":"Coller","evidence":"Coller","alternateMenuTitle":"Paste"}}]}
    """#, destination: .existing(nil))
    let paste = try fixture.prepare(translated)
    try expectEqual(paste.after.action(for: .topRight, profileID: nil).summary, "⌘V", "Verify the translated title")

    let unknown = try await fixture.plan("Map Top Middle to Ripple Delete.", generated: #"""
    {"kind":"edit","edits":[{"profile":"all","control":"topMiddle","action":{"kind":"appCommand","value":"Ripple Delete"}}]}
    """#, destination: .existing(nil))
    try expect(unknown.proposedChanges == nil && fixture.events.contains(.clarification(.unverifiedShortcut)),
               "Ask for a key chord for an app-specific command in All Applications")

    let wrongTitle = try await fixture.plan("Make Top Middle execute ‘Copy Link’.", generated: #"""
    {"kind":"edit","edits":[{"control":"topMiddle","action":{"kind":"appCommand","value":"Copy Link","alternateMenuTitle":"Copy"}}]}
    """#, destination: .existing(nil))
    try expect(wrongTitle.proposedChanges == nil, "Keep a quoted title distinct from a different standard command")
    try fixture.expectNoLookups()
}

@MainActor
func testPlannerSwapsExactMappingDescriptions() async throws {
    let fixture = try PlannerFixture()
    let saved = clipboardMappings()
    let plan = try await fixture.plan("swap copy and paste", mappings: saved, destination: .existing(nil))
    guard case .transfer(let proposal, let transfers) = plan, let transfer = transfers.first else {
        try fail("Use the existing Copy and Paste mappings")
    }
    try expectEqual(transfers.count, 1, "One complete swap")
    try expect(proposal.operations.isEmpty && transfer.kind == .swap && transfer.profileID == nil,
               "Stage the swap as one typed transfer in All Applications")
    try expectEqual(transfer.source, .topLeft, "Resolve Copy to its exact description")
    try expectEqual(transfer.destination, .topRight, "Resolve Paste to its exact description")
    let reviewed = try fixture.prepare(plan, mappings: saved)
    var expected = saved
    expected.setAction(saved.action(for: .topRight, profileID: nil), for: .topLeft, profileID: nil)
    expected.setOptions(saved.options(for: .topRight, profileID: nil), for: .topLeft, profileID: nil)
    expected.setAction(saved.action(for: .topLeft, profileID: nil), for: .topRight, profileID: nil)
    expected.setOptions(saved.options(for: .topLeft, profileID: nil), for: .topRight, profileID: nil)
    try expectEqual(reviewed.before, saved, "Keep saved mappings intact until approval")
    try expectEqual(reviewed.after, expected, "Exchange full bindings and options without touching Copy Style")
    try expectEqual(fixture.events, [.route(.transfer)], "Resolve an exact swap locally")
    try expect(fixture.modelRequests.isEmpty, "An exact description does not need interpretation")
    try fixture.expectNoLookups()
}

@MainActor
func testPlannerClarifiesDuplicateMappingDescriptions() async throws {
    let fixture = try PlannerFixture()
    var saved = clipboardMappings()
    saved.setOptions(.init(note: "COPY"), for: .topMiddle, profileID: nil)
    let plan = try await fixture.plan("swap copy and paste", mappings: saved, destination: .existing(nil))
    guard case .reply(let text, let matches) = plan else { try fail("Ask which Copy binding to swap") }
    try expect(matches.isEmpty && text.localizedCaseInsensitiveContains("Copy")
               && text.contains(D100HControl.topLeft.displayName) && text.contains(D100HControl.topMiddle.displayName),
               "Name the ambiguous description and the controls it could refer to")
    try expect(fixture.events.contains(.clarification(.missingControl)), "Report that the source control needs disambiguation")
    try expect(fixture.modelRequests.isEmpty, "A model cannot resolve two identical descriptions")
    try fixture.expectNoLookups()
}

@MainActor
func testPlannerUsesStagedMappingDescriptions() async throws {
    let fixture = try PlannerFixture()
    var saved = clipboardMappings()
    var other = DialProfile(name: "Editing", identifier: "editing")
    other.options = [.upperLeft: .init(note: "Cut")]
    other.overrides[.upperLeft] = .media(.mute)
    saved.profiles = [other]
    let prior = try PreparedPresetEdit(
        .init(operations: [.init(kind: .binding, trigger: "topLeft", action: "shortcut", value: "F6", note: "Cut")]),
        current: saved
    )
    let plan = try await fixture.plan("Swap Cut with Paste in All Applications", mappings: saved,
                                      destination: .any, pending: prior)
    let reviewed = try fixture.prepare(plan, mappings: saved, pending: prior)
    try expectEqual(reviewed.after.options(for: .topRight, profileID: nil).note, "Cut", "Use the description visible in the draft")
    try expectEqual(reviewed.after.action(for: .topRight, profileID: nil),
                    prior.after.action(for: .topLeft, profileID: nil), "Use the staged key instead of reading the saved Copy binding")
    try expectEqual(reviewed.after.profile(withID: other.id), other, "Leave an identically described binding in another profile intact")
    try expectEqual(fixture.events, [.route(.transfer)], "Resolve the explicit profile qualifier before interpreting the transfer")
    try expect(fixture.modelRequests.isEmpty, "Use the current staged descriptions directly")
    try fixture.expectNoLookups()
}

@MainActor
func testPlannerGroundsFullDescriptionInMixedTransfer() async throws {
    let fixture = try PlannerFixture()
    var saved = clipboardMappings()
    saved.setOptions(.init(note: "Find and Replace"), for: .topLeft, profileID: nil)
    saved.setOptions(.init(note: "Find"), for: .topMiddle, profileID: nil)
    let plan = try await fixture.plan("Swap Find and Replace and Top Right", mappings: saved, destination: .existing(nil))
    let reviewed = try fixture.prepare(plan, mappings: saved)
    try expectEqual(reviewed.after.options(for: .topRight, profileID: nil).note, "Find and Replace",
                    "Match the full description before the explicit control")
    try expectEqual(reviewed.after.options(for: .topMiddle, profileID: nil).note, "Find", "Keep the shorter description")
    try expectEqual(fixture.events, [.route(.transfer)], "Identify a single complete pair")
    try expect(fixture.modelRequests.isEmpty, "Resolve the description and control locally")
    try fixture.expectNoLookups()
}

@MainActor
func testPlannerGroundedModelEdit() async throws {
    let fixture = try PlannerFixture()
    let prompt = "In my editing setup, I'd like Top Left to send F8 while I work."
    let plan = try await fixture.plan(prompt, generated: #"""
        {"kind":"edit","edits":[{"control":"topLeft","targetEvidence":"Top Left",
          "action":{"kind":"shortcut","value":"F8","evidence":"F8"}}]}
        """#)
    try fixture.expectBinding(fixture.prepare(plan), .topLeft, .shortcut(fixture.help.shortcut))
    try expectEqual(fixture.modelRequests.map(\.request), [prompt], "Interpret the turn once")
    try expectEqual(fixture.events, [.modelCall, .route(.draft)], "Trace the single draft call")
    try fixture.expectNoLookups()
}

@MainActor
func testPlannerNamedAndDocumentedShortcuts() async throws {
    let fixture = try PlannerFixture()
    let named = try await fixture.plan("For this editing profile, map Top Left to Ripple Delete.", generated: #"""
        {"kind":"edit","edits":[{"control":"topLeft","targetEvidence":"Top Left",
          "action":{"kind":"appCommand","value":"Ripple Delete","evidence":"Ripple Delete"}}]}
        """#)
    let edit = try fixture.prepare(named)
    try expectEqual(edit.operations.first?.matchedShortcut, fixture.menu.first, "Keep the verified menu source in the draft")
    try fixture.expectBinding(edit, .topLeft, .shortcut(fixture.menu[0].shortcut))
    try expectEqual(fixture.modelRequests.count, 1, "Interpret a named action once")
    try expect(fixture.helpQueries.isEmpty, "A verified live menu match already covers this command")

    let question = try await fixture.plan("Where would I find the shortcut for Reveal Frame?", generated: #"""
        {"kind":"lookup","lookup":{"command":"Reveal Frame","evidence":"Reveal Frame"}}
        """#)
    guard case .reply(_, let matches) = question else { try fail("Answer a shortcut question without a draft") }
    try expectEqual(matches, [fixture.help], "Return the documented chord, menu path and Help link")
    try expectEqual(fixture.menuRequests, ["org.example.PreviewEditor", "org.example.PreviewEditor"], "Read the expected app once per turn")
    try expectEqual(fixture.helpQueries, ["Reveal Frame"], "Consult Help only for a command missing from the menu")
    try expectEqual(fixture.modelRequests.count, 2, "Use one model call on each turn")
    try expectEqual(fixture.events, [.modelCall, .route(.draft), .modelCall, .route(.lookup)], "Distinguish named edits and lookups")
}

@MainActor
func testPlannerRejectsUngroundedGeneratedEdits() async throws {
    let examples: [(String, String, DialIntelligencePlanner.ClarificationReason)] = [
        ("For my editing setup, make Top Left send F8 on this profile.",
         #"{"kind":"edit","edits":[{"control":"topLeft","action":{"kind":"shortcut","value":"F9"}}]}"#,
         .missingAction),
        ("For my editing setup, make Top Left send F8 on this profile.",
         #"{"kind":"edit","edits":[{"control":"topRight","action":{"kind":"shortcut","value":"F8"}}]}"#,
         .missingControl),
        ("For my editing setup, make a counterclockwise turn send F8 on this profile.",
         #"{"kind":"edit","edits":[{"control":"clockwise","action":{"kind":"shortcut","value":"F8"}}]}"#,
         .missingControl),
    ]
    for (prompt, output, reason) in examples {
        let fixture = try PlannerFixture()
        let result = try await fixture.plan(prompt, generated: output)
        guard case .reply(let text, let matches) = result else { try fail("An invented binding should produce a question") }
        try expect(!text.isEmpty && matches.isEmpty, "Ask what to change without inventing choices")
        try expectEqual(fixture.events, [.modelCall, .route(.draft), .clarification(reason)], "Identify the missing evidence")
        try expectEqual(fixture.modelRequests.count, 1, "Decline ungrounded output without retrying")
        try fixture.expectNoLookups()
    }
}

@MainActor
func testPlannerClarifiesMissingActionAndControl() async throws {
    let fixture = try PlannerFixture()
    for prompt in ["Make the button hit Escape.", "Give Top Left a different shortcut."] {
        let result = try await fixture.plan(prompt)
        guard case .reply(let text, let matches) = result else { try fail("A missing argument should produce a question") }
        try expect(!text.isEmpty && matches.isEmpty, "Ask for one missing argument")
    }
    try expectEqual(fixture.events, [.route(.reply), .clarification(.missingControl),
                                     .route(.reply), .clarification(.missingAction)], "Report the distinction between missing arguments")
    try expect(fixture.modelRequests.isEmpty, "Ask about obvious ambiguity before using the model")
    try fixture.expectNoLookups()
}

@MainActor
func testPlannerAmbiguousShortcutChoices() async throws {
    let fixture = try PlannerFixture()
    let prompt = "For my editing profile, map Top Right to Trim Clip."
    let question = try await fixture.plan(prompt, generated: #"""
        {"kind":"edit","edits":[{"control":"topRight","targetEvidence":"Top Right",
          "action":{"kind":"appCommand","value":"Trim Clip","evidence":"Trim Clip"}}]}
        """#)
    guard case .reply(let text, let matches) = question else { try fail("Offer choices for a command with multiple verified keys") }
    try expectEqual(matches, Array(fixture.menu.suffix(2)), "Present choices in the verified menu order")
    try expectEqual(fixture.events.last, .clarification(.ambiguousShortcut), "Record the reason for the question")
    try expectEqual(fixture.modelRequests.count, 1, "Interpret the ambiguous assignment once")

    let history: [PresetEditMessage] = [.init(role: .user, text: prompt), .init(role: .assistant, text: text, shortcuts: matches)]
    let choice = try await fixture.plan("Map option 2 to Top Right.", generated: #"""
        {"kind":"edit","edits":[{"control":"topRight","targetEvidence":"Top Right",
          "action":{"kind":"appShortcut","shortcut":2}}]}
        """#, history: history)
    let selected = try fixture.prepare(choice)
    try expectEqual(selected.operations.first?.matchedShortcut, matches[1], "Keep the verified source for the requested number")
    try fixture.expectBinding(selected, .topRight, .shortcut(matches[1].shortcut))
    try expect(fixture.modelRequests.count <= 2, "Each turn must stay inside the one-call budget")
    try expect(fixture.helpQueries.isEmpty, "Verified menu choices do not need a Help lookup")
}

@MainActor
func testPlannerFailedModelIsNotRetried() async throws {
    let fixture = try PlannerFixture()
    do {
        _ = try await fixture.plan("In this profile, how would you interpret my request to map Top Left to a different command?")
        try fail("Report a failed model call instead of returning a draft")
    } catch StubModelFailure.unavailable {
        try expectEqual(fixture.modelRequests.count, 1, "Do not retry a failed model call")
        try expectEqual(fixture.events, [.modelCall], "Record the failed call without reporting an edit")
    }
    try fixture.expectNoLookups()
}
