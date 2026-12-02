import Foundation

private func binding(_ trigger: String, _ action: String, _ value: String, profileID: String? = nil) -> PresetEditOperation {
    .init(kind: .binding, profileID: profileID, trigger: trigger, action: action, value: value)
}

runTests("Reviewed preset edits", [
    ("Preserve nested and multilingual quoted operands", testAssistantQuotedOperands),
    ("Read special key names and their recorded shortcut symbols", {
        let keyboard = DocumentedShortcutKeyboard(layout: nil)
        for (name, symbol) in [("Tab", "⇥"), ("Return", "↩"), ("Home", "↖")] {
            let named = keyboard.parse("Control+" + name)
            try expect(named != nil && named == keyboard.parse("⌃" + symbol), "Resolve " + name + " with its modifier")
        }
    }),
    ("Ground literal shortcuts across spelling, shorthand, and languages", testGroundingLiteralAssignments),
    ("Require complete and distinct scroll clauses", testGroundingScrollClausesMustBeUnambiguous),
    ("Require evidence for controls, keys, notes, and lookup", testGroundingMissingOrInventedEvidence),
    ("Preserve operands and reject incomplete transfer requests", testGroundingExplicitTransfers),
    ("Copy exact physical actions, notes, and repeat intervals", testCopyPhysicalBindingPreservesOptions),
    ("Move inherited physical actions and clear their original slots", testMoveInheritedPhysicalBinding),
    ("Swap physical mappings and undo a staged swap", testSwapUsesPreTurnPhysicalBindings),
    ("Read all physical transfers from one pre-turn snapshot", testPhysicalTransfersUseOnePreTurnSnapshot),
    ("Redirect a staged binding and restore its inherited source", testMoveStagedBindingRestoresSource),
    ("Reject incompatible, reserved, or overlapping physical transfers", testRejectIncompatiblePhysicalTransfers),
    ("Prioritize selected and staged controls in the assistant context", testDraftContextPriorities),
    ("Answer shortcut questions with verified numbered options", testShortcutQuestionsReturnVerifiedOptions),
    ("Prepare the explicit hold-and-turn example as one Space combination", testExplicitHeldTurnExample),
    ("Leave app commands and questions to planning and explain Virtual Shuttle reservations", testExplicitHeldTurnBoundaries),
    ("Recognize an exact Virtual Shuttle activation request", {
        try expectEqual(
            PresetEditTarget.explicitActivation(in: "Change the Virtual Shuttle activation to Click Dial to Toggle."),
            .dialToggle, "Interpret the complete mode name"
        )
        try expectEqual(
            PresetEditTarget.explicitActivation(in: "Set Virtual Shuttle trigger to upperRight"),
            .upperRight, "Interpret a canonical mode identifier"
        )
        try expect(
            PresetEditTarget.explicitActivation(in: "Change Virtual Shuttle activation to Click Dial to Toggle and unassign Top Left.") == nil,
            "Leave additional requests for the assistant to interpret together"
        )
        try expect(
            PresetEditTarget.explicitActivation(in: "What does Click Dial to Toggle do?") == nil,
            "Do not prepare a change for a question"
        )
    }),
    ("Prepare physical, gesture, combination and Virtual Shuttle changes", {
        let mappings = DialMappings()
        let operations: [PresetEditOperation] = [
            binding("topLeft", "media", "playPause"),
            binding("gesture:upperLeft:doublePress", "system", "missionControl"),
            binding("upperLeft+topRight+clockwise", "scroll", "down:4"),
            binding("virtualShuttle", "trigger", "dialToggle"),
            binding("transition:-2:0", "media", "mute"),
        ]
        let edit = try PreparedPresetEdit(.init(operations: operations), current: mappings)
        let combination = ButtonCombination(buttons: [.upperLeft, .topRight], dial: .clockwise)
        try expectEqual(edit.before, mappings, "Preparation does not mutate the supplied settings")
        try expectEqual(edit.review.rows.count, operations.count, "Show every change in the review")
        try expectEqual(edit.after.action(for: .topLeft, profileID: nil), .media(.playPause), "Assign physical action")
        try expectEqual(edit.after.gestureAction(for: .doublePress, control: .upperLeft, profileID: nil), .system(.missionControl),
                        "Assign gesture action")
        try expectEqual(edit.after.effectiveCombinations(profileID: nil)[combination], .scroll(.down, lines: 4), "Assign combination")
        let shuttle = edit.after.effectiveVirtualShuttle(profileID: nil)
        try expectEqual(shuttle.trigger, .dialToggle, "Change Virtual Shuttle activation")
        try expectEqual(shuttle.bindings[.transition(from: -2, to: 0)]?.action, .media(.mute), "Assign transition")
    }),
    ("Create a blank profile and bind it in the same proposal", {
        let id = UUID()
        let create = PresetEditOperation(kind: .createProfile, name: "Editing", action: "blank", newProfileID: id)
        let action = binding("clockwise", "scroll", "right:2", profileID: id.uuidString)
        let edit = try PreparedPresetEdit(.init(operations: [create, action]), current: .init())
        try expectEqual(edit.after.profile(withID: id.uuidString)?.name, "Editing", "Use the reviewed identity")
        try expectEqual(edit.after.action(for: .counterclockwise, profileID: id.uuidString), .none, "Blank profile suppresses defaults")
        try expectEqual(edit.after.action(for: .clockwise, profileID: id.uuidString), .scroll(.right, lines: 2), "Apply follow-up binding")
        try expectEqual(edit.after.action(for: .clockwise, profileID: nil), .scroll(.down, lines: 1), "Keep existing defaults")
    }),
    ("Reject malformed and conflicting bindings", {
        let duplicate = [binding("topLeft.doublePress", "media", "mute"), binding("gesture:topLeft:doublePress", "media", "playPause")]
        for operations in [duplicate, [binding("transition:-1:-1", "media", "mute")], [binding("topLeft", "smoothScroll", "down:4")]] {
            do {
                _ = try PreparedPresetEdit(.init(operations: operations), current: .init())
                try fail("An invalid proposal should not produce a review")
            } catch is PresetEditTransactionError {}
        }
    }),
    ("Revise a saved profile and restore inherited slots without losing other draft changes", {
        let profile = DialProfile(name: "Editing", identifier: "editing")
        let profileID = profile.id
        let combination = ButtonCombination(buttons: [.upperLeft, .topRight], dial: .clockwise)
        let zone = VirtualShuttleControl.zone(-2)
        var saved = DialMappings()
        saved.profiles = [profile]
        saved.fallback[.topLeft] = .media(.mute)
        saved.fallbackOptions = [.topLeft: .init(note: "Shared label", repeatMode: .interval(milliseconds: 300))]
        saved.fallbackGestures = [.upperLeft: [.doublePress: .media(.mute)]]
        saved.fallbackCombinations = [combination: .media(.mute)]
        saved.virtualShuttle = .init(trigger: .dialToggle, bindings: [zone: .init(action: .media(.mute))])
        let triggers = ["gesture:upperLeft:doublePress", "upperLeft+topRight+clockwise", "zone:-2"]
        let initial = try PreparedPresetEdit(.init(operations:
            triggers.map { binding($0, "media", "playPause", profileID: profileID) } +
            [binding("virtualShuttle", "trigger", "off", profileID: profileID),
             binding("topLeft", "scroll", "up:3", profileID: profileID)]
        ), current: saved)
        let followUp = try PreparedPresetEdit(.init(operations: [
            binding("topLeft", "media", "mute", profileID: profileID),
            binding("upperLeft.doublePress", "media", "mute", profileID: profileID),
            binding("topRight+upperLeft+clockwise", "media", "mute", profileID: profileID),
            binding("zone:-2", "media", "mute", profileID: profileID),
            binding("virtualShuttle", "trigger", "inherit", profileID: profileID),
            binding("topRight", "media", "playPause", profileID: profileID)
        ]), current: saved, revising: initial)

        let revised = try unwrap(followUp.after.profile(withID: profileID), "Keep the selected saved profile")
        try expectEqual(followUp.before, saved, "Undo always starts from saved settings")
        try expect(revised.overrides[.topLeft] == nil && revised.options?[.topLeft] == nil,
                   "Restore physical binding and inherited options")
        try expectEqual(followUp.after.options(for: .topLeft, profileID: profileID), saved.fallbackOptions?[.topLeft],
                        "Restore incidental repeat changes with the inherited binding")
        try expect(revised.gestures == nil && revised.combinations == nil, "Restore inherited gestures and combinations")
        try expect(revised.virtualShuttle == nil, "Restore the inherited Virtual Shuttle binding")
        try expectEqual(revised.overrides[.topRight], .media(.playPause), "Keep unrelated pending action")
        try expectEqual(followUp.operations.map(\.trigger), ["topRight"], "Remove reverted operations from the pending context")
        try expectEqual(followUp.review.rows.count, 1, "Only review the net change")
    }),
    ("Keep an explicit binding when the draft also changes its inherited fallback", {
        let profile = DialProfile(name: "Editing", identifier: "editing")
        var saved = DialMappings()
        saved.profiles = [profile]
        saved.fallback[.topLeft] = .media(.mute)
        let initial = try PreparedPresetEdit(.init(operations: [
            binding("topLeft", "media", "volumeUp"),
            binding("topLeft", "media", "playPause", profileID: profile.id)
        ]), current: saved)
        let followUp = try PreparedPresetEdit(.init(operations: [
            binding("topLeft", "media", "mute", profileID: profile.id)
        ]), current: saved, revising: initial)
        try expectEqual(followUp.after.action(for: .topLeft, profileID: nil), .media(.volumeUp), "Keep the fallback edit")
        try expectEqual(followUp.after.profile(withID: profile.id)?.overrides[.topLeft], .media(.mute),
                        "Keep the requested action where the staged fallback differs")
        try expectEqual(followUp.review.rows.count, 2, "Review the fallback and explicit binding separately")
    }),
    ("Revise a new profile using its staged identity and starting point", {
        let id = UUID()
        let profileID = id.uuidString
        let saved = DialMappings()
        let initial = try PreparedPresetEdit(.init(operations: [
            .init(kind: .createProfile, name: "New Editing", action: "blank", newProfileID: id),
            binding("topLeft", "media", "playPause", profileID: profileID),
            binding("topRight", "media", "mute", profileID: profileID)
        ]), current: saved)
        let followUp = try PreparedPresetEdit(.init(operations: [
            binding("topLeft", "none", "", profileID: profileID),
            binding("topRight", "media", "volumeUp", profileID: profileID),
            .init(kind: .renameProfile, profileID: profileID, name: "Review")
        ]), current: saved, revising: initial)
        try expectEqual(followUp.createdProfileID, profileID, "Retain the staged profile ID")
        try expectEqual(followUp.before, saved, "Keep the saved baseline")
        try expectEqual(followUp.after.profile(withID: profileID)?.name, "Review", "Rename the staged profile")
        try expectEqual(followUp.operations.map(\.kind), [.createProfile, .binding, .renameProfile], "Keep one operation per net change")
        let changed = try unwrap(followUp.review.rows.first { $0.title == D100HControl.topRight.displayName }, "Keep the revised binding")
        try expectEqual(changed.before, DialAction.none.summary, "Keep the originally unassigned value")
    }),
    ("Restore a draft as a whole and reject stale revisions", {
        let saved = DialMappings()
        let operation = binding("topLeft", "media", "mute")
        let initial = try PreparedPresetEdit(.init(operations: [operation]), current: saved)
        let noOp = try PreparedPresetEdit(.init(operations: [operation]), current: saved, revising: initial)
        try expectEqual(noOp.after, initial.after, "A redundant follow-up preserves the draft")
        try expectEqual(noOp.review.rows, initial.review.rows, "Preserve the original review rows")
        do {
            _ = try PreparedPresetEdit(.init(operations: [binding("topLeft", "none", "")]), current: saved, revising: initial)
            try fail("Removing the final draft change should produce an empty proposal")
        } catch PresetEditTransactionError.emptyProposal {}
        do {
            _ = try PreparedPresetEdit(.init(operations: [operation]), current: initial.after, revising: initial)
            try fail("Revision must reject changes to saved settings")
        } catch PresetEditTransactionError.changedMappings {}
    }),
    ("Persist the approval journal without changing the driver settings format", {
        let before = DialMappings()
        let edit = try PreparedPresetEdit(.init(operations: [binding("topRight", "media", "mute")]), current: before)
        let receipt = PresetEditReceipt(id: edit.review.id, changedRows: 1, driverRefreshPending: true)
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        let journal = PresetEditJournal(entries: [.init(receipt: receipt, before: before, after: edit.after)])
        let data = try encoder.encode(PresetEditStorage(mappings: edit.after, journal: journal))
        let native = try decoder.decode(DialMappings.self, from: data)
        let loaded = try decoder.decode(PresetEditStorage.self, from: data)
        let legacy = try decoder.decode(PresetEditStorage.self, from: encoder.encode(before))
        try expectEqual(native, edit.after, "Current and older drivers decode settings without the journal")
        try expectEqual(loaded.journal.entries.first?.receipt, receipt, "Recover the prior receipt")
        try expectEqual(loaded.journal.entries.first?.before, before, "Recover the inverse values")
        try expect(legacy.journal.entries.isEmpty, "Open settings saved before the journal")
    }),
])

await runAsyncTests("Dial assistant routing", [
    ("Apply literal bindings and transfers with zero model or lookup calls", testPlannerLiteralAndTransferSkipProviders),
    ("Stage paired wheel scroll directions in both planners", testPlannerStagesPairedScrollDirections),
    ("Stage verified macOS shortcuts in All Applications", testPlannerStagesStandardMacOSShortcutsInAllApplications),
    ("Verify a translated standard shortcut in All Applications", testSpecialistVerifiesTranslatedStandardShortcutInAllApplications),
    ("Swap bindings named by exact descriptions in All Applications", testPlannerSwapsExactMappingDescriptions),
    ("Clarify which control an ambiguous mapping description refers to", testPlannerClarifiesDuplicateMappingDescriptions),
    ("Resolve staged mapping descriptions within the requested profile", testPlannerUsesStagedMappingDescriptions),
    ("Ground a full description and explicit control in one transfer", testPlannerGroundsFullDescriptionInMixedTransfer),
    ("Ground a model-mediated edit in one call", testPlannerGroundedModelEdit),
    ("Verify named and Help shortcuts against injected sources", testPlannerNamedAndDocumentedShortcuts),
    ("Reject invented keys, controls, and turn directions", testPlannerRejectsUngroundedGeneratedEdits),
    ("Clarify missing actions and controls without editing a binding", testPlannerClarifiesMissingActionAndControl),
    ("Resolve a numbered choice from verified ambiguous shortcuts", testPlannerAmbiguousShortcutChoices),
    ("Stay within budget when a model call fails", testPlannerFailedModelIsNotRetried),
])

await runAsyncTests("Dial profile and shortcut routing", [
    ("Clarify duplicate app presets and use an explicitly named profile", testDialAmbiguousAndExplicitAgentProfiles),
    ("Ignore profile names in literal content and reject unscoped generated edits", testDialIgnoresProfileNamesInLiteralTextAndLabels),
    ("Reject negated and protected control edits", testDialBlocksNegatedAndProtectedEdits),
    ("Keep the selected profile in a generated draft", testDialKeepsSelectedProfileInGeneratedDraft),
    ("Verify paraphrased shortcut questions from app sources", testDialVerifiesParaphrasedShortcutQuestions),
    ("Keep a verified lookup scoped to the named app command", testDialDoesNotReplaceUnverifiedNamedShortcut),
    ("Require the requested action for a descriptive shortcut lookup", testDialRejectsRelatedWordsWithoutTheRequestedShortcutAction),
    ("Skip negated lookup commands and still answer negative shortcut questions", testDialDistinguishesCancelledLookupsFromNegativeQuestions),
    ("Look up named commands and their duplicate shortcuts directly", testDialLooksUpNamedDuplicateCommandsWithoutTheModel),
    ("Select a verified expanded menu title for the specified action", testDialVerifiesExpandedMenuTitlesAgainstTheRequestedAction),
])

await runAsyncTests("Dial assistant specialists", [
    ("Resolve a named menu path before returning same-title shortcuts", testSpecialistRespectsSpecifiedMenuPath),
    ("Reject an entire request as a duplicate profile name", testSpecialistRejectsWholeRequestAsProfileName),
    ("Keep modifier prose distinct from a literal keyboard chord", testSpecialistDoesNotTreatModifierProseAsChord),
    ("Ground all physical components of a combination", testSpecialistGroundsFullCompoundTarget),
    ("Edit a caption without changing its action", testSpecialistEditsCaptionWithoutReplacingAction),
    ("Prefetch real menu context and prefer the literal title", testSpecialistMenuEvidencePrecedesIntentAndLiteralTitleWins),
    ("Prefer an exact Help title over a shorter live title", testSpecialistConsultsExactHelpBeforeReturningShorterLiveTitle),
    ("Require relevance review when quoted command names compete", testSpecialistAuditsCompetingQuotedTitles),
    ("Reject a verified shortcut for the wrong command", testSpecialistRejectsWrongVerifiedMenuTitleBeforeReview),
    ("Audit an exact sourced binding without re-generating its fields", testSpecialistAuditsGroundedMenuBindingWithoutRegeneratingIt),
    ("Keep unrelated shortcut metadata out of transfers", testSpecialistKeepsCommandMetadataOutOfPhysicalTransfer),
    ("Repair an unsafe clear without losing the exact requested chord", testSpecialistRepairsLiteralChordAfterUnsafeClear),
    ("Preserve a literal modifier and the distinction between a label and typed text", testSpecialistCannotDropLiteralModifierOrPromoteLabelToPayload),
    ("Ground a complete chord written with localized modifier names", testSpecialistResolvesLocalizedModifierNames),
    ("Audit actual semantic changes independently and bound retries", testSpecialistReviewerCanRejectBothProposalsWithoutPublishing),
    ("Block edits to unselected profiles and unsolicited layout expansion", testSpecialistBlocksUnselectedProfileAndUnsolicitedLayout),
    ("Use the latest staged change and preserve its options", testSpecialistUsesStagedFocusAndPreservesOptions),
    ("Audit a grounded modifier-only change after an unresolved intent", testSpecialistAuditsStagedModifierReplacementAfterUnresolvedIntent),
    ("Reverify prior shortcut choices and stop on cancellation", testSpecialistRechecksPriorOptionAndStopsOnCancellation),
    ("Preserve the named staged key during a localized modifier correction", testSpecialistPreservesNamedStagedKeyInLocalizedCorrection),
    ("Select a previously offered shortcut in its displayed order", testSpecialistSelectsPriorShortcutInAdvertisedOrder),
    ("Use the selected preset and highlighted control over an invented model reference", testSpecialistKeepsAuthoritativeScopeForHighlightedLiteral),
    ("Keep exact quoted commands distinct from the linked app", testSpecialistExactTitleDoesNotBecomeAnApplicationReference),
])
