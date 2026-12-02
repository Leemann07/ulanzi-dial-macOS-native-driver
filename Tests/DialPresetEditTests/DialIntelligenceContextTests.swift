import Foundation

func testDraftContextPriorities() throws {
    try MainActor.assumeIsolated {
        var settings = DialMappings()
        let focused = PresetEditTarget.shuttle(.transition(from: -2, to: 0))
        let changed = PresetEditTarget.gesture(.lowerRight, .doublePress)
        settings.setGestureAction(.media(.playPause), for: .doublePress, control: .lowerRight, profileID: nil)
        settings.setOptions(MappingOptions(note: "Split Layer"), for: .topLeft, profileID: nil)

        let details = DialIntelligencePlanner.mappingDetails(
            settings: settings, profileID: nil, focus: focused, changed: [changed, changed],
            request: "Swap the action on this selection and the Split Layer button."
        )

        try expect(details.first?.hasPrefix("\ntransition:-2:0:") == true,
                   "Keep an unassigned focused transition visible to the model")
        try expect(details.dropFirst().first?.hasPrefix("\ngesture:lowerRight:doublePress [staged]:") == true,
                   "Prioritize the staged action and mark it as pending")
        try expectEqual(details.filter { $0.contains("gesture:lowerRight:doublePress") }.count, 1,
                        "Deduplicate the staged trigger in the context")
        try expect(details.dropFirst(2).first?.contains("Split Layer") == true,
                   "Prioritize a mapping named through its description")

        let byReference = DialIntelligencePlanner.requestWithPreviewFocus(
            "Set this selected transition to Command+U.", focus: focused)
        try expect(byReference.hasPrefix("Set transition:-2:0 (") && byReference.hasSuffix("to Command+U."),
                   "Resolve the referred input while keeping the requested action")
        let named = "Set the Top Left button to type ‘this selected transition’."
        try expectEqual(DialIntelligencePlanner.requestWithPreviewFocus(named, focus: focused), named,
                        "Keep explicit control names and literal action text")
    }
}

func testShortcutQuestionsReturnVerifiedOptions() throws {
    try MainActor.assumeIsolated {
        for request in ["What shortcuts does this app have?", "With Top Left selected, which keyboard shortcuts does this app have?"] {
            try expect(DialIntelligencePlanner.asksForShortcutOverview(request), "Recognize a request for information")
        }
        for request in ["What shortcuts does this app have? Map Close Window to Top Left.", "Map option 2 to Top Left."] {
            try expect(!DialIntelligencePlanner.asksForShortcutOverview(request), "Keep requests to make an edit in the drafting flow")
        }
        let options = (1...8).map { index in
            AppShortcutMatch(command: "Option \(index)", menuPath: ["File"], shortcut: .defaultShortcut,
                             source: .init(kind: .bundledHelp, title: "Keyboard Shortcuts",
                                           url: URL(string: "https://example.test/guide")))
        }
        guard case .reply(let prose, let matches) = DialIntelligencePlanner.shortcutReply(
            .overview(topic: nil), matches: options, menuStatus: nil
        ) else { try fail("A shortcut question can only produce a reply") }
        try expect(prose.isEmpty, "Let the numbered shortcut rows speak for themselves")
        try expectEqual(matches, Array(options.prefix(6)), "Keep a short numbered list with verified source and key details")

        guard case .reply(let message, let missing) = DialIntelligencePlanner.shortcutReply(
            .lookup(command: "Close Window", alternate: nil), matches: [], menuStatus: "The app isn’t running."
        ) else { try fail("Missing shortcuts cannot produce an edit") }
        try expect(message.contains("Close Window") && message.contains("The app isn’t running."),
                   "Name the command and surface the actionable menu status")
        try expect(missing.isEmpty, "Do not invent an option without a verified match")
    }
}

private let heldTurnExample = "While I hold Upper Left, make a clockwise turn send Space."

func testExplicitHeldTurnExample() throws {
    try MainActor.assumeIsolated {
        let profile = DialProfile(name: "Editing", identifier: "editing")
        var saved = DialMappings()
        saved.profiles = [profile]
        saved.fallback[.upperLeft] = .media(.mute)

        guard case .proposal(let proposal)? = DialIntelligencePlanner.explicitHeldTurn(
            heldTurnExample, profileID: profile.id, shuttle: .off
        ) else { try fail("The displayed example should propose a binding") }
        try expectEqual(proposal.operations.count, 1, "Propose one edit for the chord")

        let draft = try PreparedPresetEdit(proposal, current: saved)
        let chord = ButtonCombination(buttons: [.upperLeft], dial: .clockwise)
        try expectEqual(draft.after.effectiveCombinations(profileID: profile.id)[chord],
                        .shortcut(Shortcut.defaultShortcut), "Assign unmodified Space to the held clockwise turn")
        try expectEqual(draft.after.action(for: .upperLeft, profileID: profile.id), .media(.mute),
                        "Keep the standalone press")
        try expectEqual(draft.after.action(for: .clockwise, profileID: profile.id),
                        saved.action(for: .clockwise, profileID: profile.id), "Keep the standalone turn")
        try expect(draft.after.effectiveCombinations(profileID: nil)[chord] == nil, "Set only the selected profile")
    }
}

func testExplicitHeldTurnBoundaries() throws {
    try MainActor.assumeIsolated {
        let otherRequests = [
            "While I hold Upper Left, make a clockwise turn send Add Marker.",
            "While I hold Upper Left, make a clockwise turn send Space?",
            "Can I make a clockwise turn send Space while I hold Upper Left?"
        ]
        for request in otherRequests {
            try expect(DialIntelligencePlanner.explicitHeldTurn(request, profileID: nil, shuttle: .off) == nil,
                       "Leave questions and app commands to normal planning")
        }

        guard case .reply(let explanation, let shortcutChoices)? = DialIntelligencePlanner.explicitHeldTurn(
            heldTurnExample, profileID: nil, shuttle: .upperLeft
        ) else { try fail("A Virtual Shuttle reservation should produce an explanation") }
        try expect(explanation.contains(D100HControl.upperLeft.displayName) && !explanation.isEmpty,
                   "Identify the reserved button")
        try expect(shortcutChoices.isEmpty, "Virtual Shuttle reservation does not propose a shortcut")
    }
}
