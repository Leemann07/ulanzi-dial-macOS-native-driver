import Carbon.HIToolbox
import Foundation

@MainActor
private final class ProfileRoutingFixture {
    let settings: DialMappings
    let addressShortcut: AppShortcutMatch
    private(set) var trace: [DialIntelligencePlanner.Trace] = []
    private(set) var models: [DialIntelligencePlanner.ModelRequest] = []
    private(set) var lookups: [String] = []

    init() throws {
        let app = try JSONDecoder().decode(ApplicationTarget.self, from: Data(
            #"{"id":"com.apple.Safari","name":"Safari","path":""}"#.utf8
        ))
        settings = DialMappings(profiles: [
            .init(application: app, name: "Work Safari", identifier: "safari-work"),
            .init(application: app, name: "Personal Safari", identifier: "safari-personal"),
        ])
        addressShortcut = AppShortcutMatch(
            command: "Open Location", menuPath: nil, shortcut: .init(keyCode: UInt16(kVK_ANSI_L),
                                                       modifiers: KeyboardModifiers.command.rawValue, keyName: "L"),
            source: .init(kind: .bundledHelp, title: "Safari Help", url: URL(string: "https://example.invalid/safari#location"))
        )
    }

    func plan(
        _ request: String, destination: DialIntelligencePlanner.Destination = .any, history: [PresetEditMessage] = [],
        generated: String? = nil, records: [AppShortcutMatch]? = nil, menuRecords: [AppShortcutMatch] = []
    ) async throws -> DialIntelligencePlan {
        let records = records ?? [addressShortcut]
        return try await DialIntelligencePlanner.plan(
            messages: history + [.init(role: .user, text: request)], settings: settings, profile: destination,
            shortcutSources: .init(menu: { bundleID in
                self.lookups.append(bundleID)
                return DriverResponse(appMenuShortcuts: menuRecords)
            }, catalog: { bundleID in
                self.lookups.append(bundleID)
                return records
            }, documentation: { bundleID, title in
                self.lookups.append(bundleID)
                return AppShortcutLookup.rankedMatches(records, query: title)
            }), model: { request in
                self.models.append(request)
                guard let generated else { try fail("This request should be resolved without the model") }
                return try JSONDecoder().decode(DialIntelligencePlanner.GeneratedDraft.self, from: Data(generated.utf8))
            }, trace: { self.trace.append($0) }
        )
    }
}

@MainActor
func testDialAmbiguousAndExplicitAgentProfiles() async throws {
    let prompts = [
        ("In the Safari profile, put Command+F on Top Middle.", "In the profile “Work Safari”, put Command+F on Top Middle."),
        ("Dans le profil Safari, mets Commande+F sur le bouton en haut au milieu.",
         "Dans le profil Work Safari, mets Commande+F sur le bouton en haut au milieu."),
    ]
    for (ambiguous, resolved) in prompts {
        let fixture = try ProfileRoutingFixture()
        let response = try await fixture.plan(ambiguous)
        guard case .reply(_, let choices) = response else { try fail("Ask which Safari profile to edit") }
        try expect(choices.isEmpty && fixture.lookups.isEmpty && fixture.models.isEmpty,
                   "Clarify ambiguous app-linked presets before doing any lookup or inference")
        try expectEqual(fixture.trace, [.route(.reply), .clarification(.missingProfile)], "Trace an ambiguous app target")
        let history = [PresetEditMessage(role: .user, text: "Work on Personal Safari."),
                       PresetEditMessage(role: .assistant, text: "Which control should I change?")]
        let plan = try await fixture.plan(resolved, history: history)
        try expectEqual(plan.proposedChanges?.proposal.operations.first?.profileID, "safari-work",
                        "Use the newly named exact preset instead of the earlier conversation target")
        try expect(fixture.models.isEmpty && fixture.lookups.isEmpty, "Stage the literal chord locally")
    }
}

@MainActor
func testDialIgnoresProfileNamesInLiteralTextAndLabels() async throws {
    for request in ["Top Left, type “Work Safari”.", "Top Left, press Space. Call it Personal Safari."] {
        let fixture = try ProfileRoutingFixture()
        let result = try await fixture.plan(request)
        guard case .reply = result else { try fail("Only a profile reference may select the edit target") }
        try expectEqual(fixture.trace, [.route(.reply), .clarification(.missingProfile)], "Ask for a profile, without using literal text or a label")
    }
    let fixture = try ProfileRoutingFixture()
    let result = try await fixture.plan("Would Top Left be suitable for the task?", generated:
        #"{"kind":"edit","edits":[{"profile":"p1","control":"topLeft","action":{"kind":"shortcut","value":"F8"}}]}"#)
    guard case .reply = result else { try fail("A generated profile may never choose the edit target on its own") }
    try expectEqual(fixture.trace, [.modelCall, .route(.reply), .clarification(.missingProfile)], "Reject an unexpected edit without an unambiguous profile")
}

@MainActor
func testDialBlocksNegatedAndProtectedEdits() async throws {
    let fixture = try ProfileRoutingFixture()
    let noChange = try await fixture.plan("Do not set Top Right to F8.", destination: .existing("safari-work"))
    guard case .reply = noChange else { try fail("Never draft an explicitly negated edit") }
    try expect(fixture.models.isEmpty, "Resolve an explicit negation before inference")

    let mixed = try await fixture.plan("While I work, make Top Left use F8 for this preset; don't change Top Right.",
                                      destination: .existing("safari-work"), generated: #"""
        {"kind":"edit","edits":[
          {"control":"topRight","action":{"kind":"shortcut","value":"F8"}},
          {"control":"topLeft","action":{"kind":"shortcut","value":"F8"}}
        ]}
        """#)
    try expectEqual(mixed.proposedChanges?.proposal.operations.compactMap(\.trigger), ["topLeft"],
                    "Keep the requested assignment and discard the generated edit to the expressly protected control")
}

@MainActor
func testDialKeepsSelectedProfileInGeneratedDraft() async throws {
    let fixture = try ProfileRoutingFixture()
    let plan = try await fixture.plan("Make one of these buttons start a note, please.", destination: .existing("safari-work"),
                                      generated: #"{"kind":"edit","edits":[{"profile":"new","control":"topLeft","action":{"kind":"appCommand","value":"New Note"}}]}"#)
    guard case .reply = plan else { try fail("Ask for a control before making a proposal") }
    try expectEqual(fixture.trace, [.modelCall, .route(.draft), .clarification(.missingControl)],
                    "A generated profile token cannot override the selected profile")
    try expect(fixture.models.first?.context.contains("Selected profile: Work Safari") == true,
               "Give the model the actual selected profile explicitly")
    try expect(fixture.lookups.isEmpty, "Resolve the missing control before looking up commands")
}

@MainActor
func testDialVerifiesParaphrasedShortcutQuestions() async throws {
    let scenarios: [(String, DialIntelligencePlanner.Destination, String)] = [
        ("Safari isn’t open. Can you check the shortcut that puts the cursor in the address field?", .any,
         #"{"kind":"lookup","lookup":{"command":"Open Location","evidence":"puts the cursor in the address field"}}"#),
        ("Safari est fermé. Peux-tu vérifier le raccourci qui place le curseur dans la barre d’adresse ?", .existing("safari-work"),
         #"{"kind":"reply","message":"Ctrl+Enter"}"#),
    ]
    for (request, destination, generated) in scenarios {
        let fixture = try ProfileRoutingFixture()
        let plan = try await fixture.plan(request, destination: destination, generated: generated)
        guard case .reply(let text, let choices) = plan else { try fail("A shortcut question cannot produce an edit") }
        try expect(!text.contains("Ctrl+Enter"), "Never show unverified generated keys")
        try expectEqual(choices, [fixture.addressShortcut], "Verify the app command and return the Help source")
        try expectEqual(fixture.trace, [.modelCall, .route(.lookup)], "Interpret once and verify the result")
        try expectEqual(fixture.lookups, ["com.apple.Safari", "com.apple.Safari"], "Use one app menu and one Help lookup")
    }
}

@MainActor
func testDialDoesNotReplaceUnverifiedNamedShortcut() async throws {
    let fixture = try ProfileRoutingFixture()
    let plan = try await fixture.plan("Peux-tu trouver le raccourci « Envoyer cette page sur la Lune » dans Safari ?")
    guard case .reply(let text, let choices) = plan else { try fail("Explain that the named command is missing") }
    try expect(choices.isEmpty && text.contains("Envoyer cette page sur la Lune"), "Keep the verified search scoped to the named command")
    try expectEqual(fixture.trace, [.route(.lookup), .clarification(.unverifiedShortcut)], "Report the verified lookup miss")
}

@MainActor
func testDialRejectsRelatedWordsWithoutTheRequestedShortcutAction() async throws {
    let fixture = try ProfileRoutingFixture()
    let printPage = AppShortcutMatch(command: "Print Page", menuPath: nil,
                                     shortcut: fixture.addressShortcut.shortcut, source: fixture.addressShortcut.source)
    let reloadPage = AppShortcutMatch(command: "Reload Page", menuPath: nil,
                                      shortcut: fixture.addressShortcut.shortcut, source: fixture.addressShortcut.source)
    let topic = #"{"kind":"lookup","lookup":{"topic":"reloads the page"}}"#
    let mistakenTitle = #"{"kind":"lookup","lookup":{"command":"Print Page","evidence":"reloads the page"}}"#
    for generated in [topic, mistakenTitle] {
        for records in [[], [printPage], [printPage, reloadPage]] {
            let plan = try await fixture.plan("Which shortcut reloads the page?", destination: .existing("safari-work"),
                                              generated: generated, records: records)
            guard case .reply(_, let choices) = plan else { try fail("Answer the app shortcut question without staging an edit") }
            try expectEqual(choices, records.contains(reloadPage) ? [reloadPage] : [],
                            "A shared object word does not verify an unrelated action")
        }
    }
    let overview = try await fixture.plan("What keyboard shortcuts does this app have?", destination: .existing("safari-work"),
                                          records: [printPage, reloadPage])
    guard case .reply(_, let menu) = overview else { try fail("Keep the broad shortcut overview") }
    try expectEqual(menu, [printPage, reloadPage], "A general overview should retain both verified shortcuts")
    let named = try await fixture.plan("What’s the shortcut for Print Page?", destination: .existing("safari-work"), records: [printPage])
    guard case .reply(_, let explicit) = named else { try fail("Look up the explicitly named command") }
    try expectEqual(explicit, [printPage], "An otherwise unrelated command is relevant when explicitly requested")
}

@MainActor
func testDialDistinguishesCancelledLookupsFromNegativeQuestions() async throws {
    for request in ["Don’t look up the shortcut for ‘Open Location’.", "Ne cherche pas le raccourci « Ouvrir une adresse »."] {
        let fixture = try ProfileRoutingFixture()
        let plan = try await fixture.plan(request, destination: .existing("safari-work"))
        guard case .reply(let text, let choices) = plan else { try fail("Acknowledge the request to skip the lookup") }
        try expect(!text.isEmpty && choices.isEmpty, "Skip the shortcut question entirely")
        try expect(fixture.lookups.isEmpty && fixture.models.isEmpty, "A negated lookup requires no providers")
        try expectEqual(fixture.trace, [.route(.reply)], "Reply without attempting a lookup")
    }

    let fixture = try ProfileRoutingFixture()
    let plan = try await fixture.plan("Which shortcut doesn’t require the mouse to move the cursor to the address field?",
                                      destination: .existing("safari-work"), generated:
        #"{"kind":"lookup","lookup":{"command":"Open Location","evidence":"move the cursor to the address field"}}"#)
    guard case .reply(_, let choices) = plan else { try fail("Answer the shortcut question") }
    try expectEqual(choices, [fixture.addressShortcut], "Look up a command whose intent is described with a negation")
}

@MainActor
func testDialLooksUpNamedDuplicateCommandsWithoutTheModel() async throws {
    let prompts = [
        ("Any shortcut for Find? Show me both if there’s more than one.", "Find"),
        ("Y a un raccourci pour Rechercher ? S’il y en a plusieurs, montre-les-moi.", "Rechercher"),
    ]
    for (prompt, command) in prompts {
        let fixture = try ProfileRoutingFixture()
        let source = AppShortcutSource(kind: .liveMenu, title: "Sample Editor", url: nil)
        let menu = [
            AppShortcutMatch(command: command, menuPath: ["Document"], shortcut: .defaultShortcut, source: source),
            AppShortcutMatch(command: command, menuPath: ["Window"], shortcut: fixture.addressShortcut.shortcut, source: source),
        ]
        let plan = try await fixture.plan(prompt, destination: .existing("safari-work"), menuRecords: menu)
        guard case .reply(_, let choices) = plan else { try fail("Answer with both menu shortcuts") }
        try expectEqual(choices, menu, "Keep the verified shortcuts and menu paths for the literal command")
        try expectEqual(fixture.trace, [.route(.lookup), .clarification(.ambiguousShortcut)], "Distinguish the duplicate verified chords")
        try expect(fixture.models.isEmpty && fixture.lookups.count == 1, "Reproduce both choices from one live menu read")
    }
}

@MainActor
func testDialVerifiesExpandedMenuTitlesAgainstTheRequestedAction() async throws {
    let fixture = try ProfileRoutingFixture()
    let source = AppShortcutSource(kind: .liveMenu, title: "Sample Editor", url: nil)
    let panel = AppShortcutMatch(command: "Show Typography", menuPath: ["View"], shortcut: .defaultShortcut, source: source)
    let export = AppShortcutMatch(command: "Export Typography", menuPath: ["Document"],
                                  shortcut: fixture.addressShortcut.shortcut, source: source)
    let candidate = #"{"kind":"lookup","lookup":{"command":"Typography","evidence":"Typography panel"}}"#
    let plan = try await fixture.plan("Does the menu show a shortcut to bring up the Typography panel?",
                                      destination: .existing("safari-work"), generated: candidate, menuRecords: [export, panel])
    guard case .reply(_, let choices) = plan else { try fail("Answer with the matching panel command") }
    try expectEqual(choices, [panel], "Select the full, relevant menu title and keep its verified shortcut")
    try expect(fixture.models.count == 1 && fixture.lookups.count == 1, "Resolve in one inference and one menu read")

    let unsupported = try await fixture.plan("Does the menu show a shortcut to print the Typography panel?",
                                             destination: .existing("safari-work"), generated: candidate,
                                             records: [], menuRecords: [panel])
    guard case .reply(_, let unrelated) = unsupported else { try fail("Decline to offer a different command") }
    try expect(unrelated.isEmpty, "The question's leading 'show a shortcut' does not ground a Show Typography command")
}
