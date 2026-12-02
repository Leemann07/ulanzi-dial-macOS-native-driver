import Foundation

func testGroundingLiteralAssignments() throws {
    let pairs: [(String, String, String)] = [
        ("Map Top Left to Command+S.", "topLeft", "Command+S"),
        ("tp midle cmand+s pls", "topMiddle", "Command+S"),
        ("top rt esc, thats it", "topRight", "Escape"),
        ("Top Left Commande+[", "topLeft", "Command+["),
        ("Top Right Cmd Shift T", "topRight", "Command+Shift+T"),
        ("Mets Option+Flèche gauche sur le bouton en haut à gauche.", "topLeft", "Option+Left Arrow"),
        ("Top Left should send A.", "topLeft", "A"),
        ("Mets la touche espace sur le bouton en haut à gauche, juste celui-là.", "topLeft", "Space"),
        ("El giro a la izq. con F8. El otro sentido déjalo como está.", "counterclockwise", "F8"),
    ]
    let keyboard = DocumentedShortcutKeyboard(layout: AppShortcutKeyboardLayout.current())
    for (request, trigger, chord) in pairs {
        let grounding = DialRequestGrounding(request: request, focus: .control(.lowerRight))
        let edit = try unwrap(grounding.explicitEdits(profileID: "Editing")?.only, request)
        try expectEqual(edit.trigger, trigger, request)
        try expectEqual(edit.profileID, "Editing", request)
        try expectEqual(edit.value.flatMap(keyboard.parse), keyboard.parse(chord), request)
        try expect(!grounding.allowsLookup, "A literal assignment must not look for a linked app")
    }
    let pair = DialRequestGrounding(request: "Clockwise, send Right Arrow and counterclockwise, send Left Arrow.", focus: nil)
    try expectEqual(pair.explicitEdits(profileID: nil)?.compactMap(\.trigger), ["clockwise", "counterclockwise"],
                    "Keep each of two grounded direction/key pairs")
}

func testGroundingScrollClausesMustBeUnambiguous() throws {
    for request in [
        "Should Counterclockwise jog scroll down?",
        "Don't make Counterclockwise jog scroll down.",
        "Counterclockwise jog and Clockwise jog should scroll down and up.",
        "Counterclockwise jog should scroll down and Counterclockwise jog should scroll up.",
        "Counterclockwise jog should scroll down, and Clockwise jog should scroll up while I hold Top Left.",
    ] {
        try expect(DialRequestGrounding(request: request, focus: nil).explicitEdits(profileID: nil) == nil, request)
    }
}

func testGroundingMissingOrInventedEvidence() throws {
    let focus = PresetEditTarget.control(.topMiddle)
    let underspecified = DialRequestGrounding(request: "Make the button hit Escape.", focus: focus)
    try expect(underspecified.explicitEdits(profileID: nil) == nil, "A generic button name doesn't select the focused control")
    try expect(underspecified.control(focus) == nil, "An absent reference doesn't ground a model-generated control")
    let named = DialRequestGrounding(request: "this one — F11, call it Jump across Top Right", focus: focus)
    let operation = try unwrap(named.explicitEdits(profileID: nil)?.only, "Resolve the selected control")
    try expectEqual(operation.trigger, "topMiddle", "Use the selected control for an explicit reference")
    try expectEqual(operation.note, "Jump across Top Right", "Retain the note exactly")
    try expect(named.control(.control(.topRight)) == nil, "A control name inside a note doesn't authorize an edit")
    try expect(named.shortcut("F12", evidence: "F11") == nil, "Reject a chord unsupported by the request")
    try expect(named.note("Jump across the top right") == nil, "Reject a rewritten note")
    let question = DialRequestGrounding(request: "What’s the shortcut for Save?", focus: focus)
    try expect(question.allowsLookup, "A genuine shortcut question can look up a verified answer")
    let pair = DialRequestGrounding(request: "Map Top Left and Top Right to F1 and F2.", focus: nil)
    try expect(pair.explicitEdits(profileID: nil) == nil, "Do not infer the pairing from two lists")
    let typedText = DialRequestGrounding(request: "Set Top Middle to type ‘Top Left F11’.", focus: focus)
    try expectEqual(typedText.mentionedControls, [focus], "Keep literal text separate from control references")
    try expect(!typedText.hasLiteralKey, "A chord inside typed text isn't a shortcut request")

    for request in ["F7 on that selected button instead. Keep the label.",
                    "Mets F7 à la place sur le bouton sélectionné. Garde la description."] {
        let selected = DialRequestGrounding(request: request, focus: focus)
        let replacement = try unwrap(selected.explicitEdits(profileID: "Focused")?.only, request)
        try expectEqual(replacement.trigger, "topMiddle", "Ground only the explicitly selected control")
        try expectEqual(replacement.profileID, "Focused", "Preserve the selected profile scope")
        try expectEqual(replacement.note, nil, "A new key does not overwrite the description")
        try expect(DialRequestGrounding(request: request, focus: nil).explicitEdits(profileID: "Focused") == nil,
                   "Require the actual focus before drafting a focused edit")
    }

    let exact = DialRequestGrounding(request: "Quand j’appuie sur « Top Right », saisis exactement « Ne modifie pas F7. ».",
                                     focus: focus)
    let literal = try unwrap(exact.explicitEdits(profileID: nil)?.only, "Keep quoted text as typed data")
    try expectEqual(literal.action, "text", "Text actions use the typed-text operation")
    try expectEqual(literal.value, "Ne modifie pas F7.", "Do not interpret words or punctuation inside the literal")
    try expectEqual(literal.trigger, "topRight", "Use the quoted input, not the selected input")
    let instructionText = "No changes. Évite de mettre F8 sur Top Left."
    let typedInstruction = DialRequestGrounding(request: "Set Top Right to type “\(instructionText)”.", focus: focus)
    try expectEqual(typedInstruction.explicitEdits(profileID: nil)?.only?.value, instructionText,
                    "An edit-protection phrase can also be literal text")
    try expectEqual(AssistantRequestSyntax.quotedRanges(in: "I'd like it to say 'don't panic'.").count, 1,
                    "Treat straight apostrophes in contractions as part of a word")

    for request in ["Use F8 on Top Left; don't change Top Right.",
                    "Map Top Left to F8, but don't change Top Right.",
                    "Map Top Left to F8 but leave Top Right unchanged.",
                    "Mets F8 sur le bouton en haut à gauche, mais ne touche pas au bouton en haut à droite."] {
        let protected = DialRequestGrounding(request: request, focus: focus)
        try expectEqual(protected.explicitEdits(profileID: "Focused")?.only?.trigger, "topLeft", request)
        try expectEqual(protected.protectedTargets, [.control(.topRight)], "Track the separately protected control")
        try expect(protected.control(.control(.topRight)) == nil, "A protected control never grounds a generated edit")
    }
    for request in ["Don't set Top Left to F8.", "Ne mets pas F8 sur Top Left.",
                    "Set Top Left to F8; do not change Top Left.",
                    "Map Top Left to F8, but don't change Top Left.",
                    "No changes to Top Left. F8 was only an example.",
                    "Please avoid using F8 on Top Left.",
                    "Évite de mettre F8 sur le bouton en haut à gauche.",
                    "Merci d’éviter d’utiliser F8 sur le bouton en haut à gauche.",
                    "Pas de modification sur le bouton en haut à gauche. F8 était seulement un exemple."] {
        let negative = DialRequestGrounding(request: request, focus: focus)
        try expect(negative.negatesRequestedEdit && negative.explicitEdits(profileID: nil) == nil, request)
    }

    let option = DialRequestGrounding(request: "Mets plutôt l’option 2 sur « Top Middle ». Appelle ça « Raccourci rapide ».",
                                      focus: .control(.topRight)).explicitShortcutChoice
    try expectEqual(option?.target, focus, "Use the named control over the current focus")
    try expectEqual(option?.option, 2, "Select the numbered result from a previous reply")
    try expectEqual(option?.note, "Raccourci rapide", "Preserve the literal description")
    try expect(DialRequestGrounding(request: "Use option 2 on Top Left or Top Right.", focus: focus).explicitShortcutChoice == nil,
               "Do not choose a control from an ambiguous pair")

    let reversed = DialRequestGrounding(request: "Map Top Middle to option 2.", focus: nil)
    try expectEqual(reversed.explicitShortcutChoice?.target, focus, "A target-first choice remains a previous-result selection")
    let focusedChoice = DialRequestGrounding(request: "Choose option 2.", focus: focus)
    try expectEqual(focusedChoice.explicitShortcutChoice?.target, focus, "Use an existing focus for an explicit choice directive")
    try expect(DialRequestGrounding(request: "Choose option 2.", focus: nil).explicitShortcutChoice == nil,
               "A choice directive does not infer which input to edit without focus")
    let literalOption = DialRequestGrounding(request: "Send Option 2 on Top Middle.", focus: nil)
    try expect(literalOption.explicitShortcutChoice == nil && literalOption.explicitEdits(profileID: nil) != nil,
               "Sending Option 2 refers to a chord")

    let followUp = DialRequestGrounding(request: "Ajoute la même touche sur Top Right. Garde celle sur Top Left.", focus: focus)
    try expect(followUp.referencesSameShortcutOnly, "A key-only follow-up preserves destination options")
    try expectEqual(followUp.sameShortcutDestination, .control(.topRight), "Exclude the source mentioned in a keep clause")
    let broad = DialRequestGrounding(request: "Put the same action on Top Right.", focus: focus)
    try expect(broad.referencesSameAssignment && !broad.referencesSameShortcutOnly, "A full binding copy keeps its separate meaning")

}

func testGroundingExplicitTransfers() throws {
    let requests: [(String, PhysicalBindingTransfer.Kind, [D100HControl])] = [
        ("Trade whatever Top Left and Top Right are doing. Leave the middle one alone.", .swap, [.topLeft, .topRight]),
        ("What Top Left does, let Top Middle do that too pls", .copy, [.topLeft, .topMiddle]),
        ("Top Left's job belongs in Top Middle. Clear the old button after moving it.", .move, [.topLeft, .topMiddle]),
        ("Was die obere mittlere Taste macht, soll rechts oben auch gehen. Mitte so lassen.", .copy, [.topMiddle, .topRight]),
        ("The turn directions and the two outer top buttons need to trade jobs. Counterclockwise goes with Top Left, clockwise goes with Top Right.",
         .swap, [.counterclockwise, .topLeft, .clockwise, .topRight]),
    ]
    for (request, kind, controls) in requests {
        let transfers = try unwrap(DialRequestGrounding(request: request, focus: nil).explicitTransfers(profileID: "Editing"), request)
        try expectEqual(transfers.flatMap { [$0.source, $0.destination] }, controls, request)
        try expect(transfers.allSatisfy { $0.kind == kind && $0.profileID == "Editing" }, request)
    }
    for request in ["Copy Top Left to Top Right?", "Don't move Top Left to Top Right", "Move Top Left to Top Right with F5",
                    "Swap Top Left with Top Right then move Top Middle", "What Top Left does, let that button do too"] {
        try expect(DialRequestGrounding(request: request, focus: .control(.topRight)).explicitTransfers(profileID: nil) == nil, request)
    }

    let namedCommand = DialRequestGrounding(request: "Mets la commande « Déplacer la note » sur « Top Left ».", focus: nil)
    try expectEqual(namedCommand.explicitAppCommandBinding?.command, "Déplacer la note",
                    "Keep the quoted command title for verification")
    try expectEqual(namedCommand.explicitAppCommandBinding?.target, .control(.topLeft), "The quoted control remains explicit")
    try expect(namedCommand.transferIntent == nil, "A transfer verb in a command title cannot trigger an edit")
    for request in ["Don't move Top Left to Top Right.", "Swap « Copy » and « Paste », then move Top Left.",
                    "Set Top Left to the Move Note command."] {
        try expect(DialRequestGrounding(request: request, focus: nil).transferIntent == nil, request)
    }
    try expectEqual(DialRequestGrounding(request: "Intercambia Top Left y Top Right.", focus: nil).transferIntent, .swap,
                    "Preserve Spanish transfer recognition")
    try expectEqual(DialRequestGrounding(request: "Kannst du Top Left auf Top Right verschieben?", focus: nil).transferIntent, .move,
                    "Preserve an embedded German transfer verb")

    var settings = DialMappings()
    for (control, note) in [(D100HControl.topLeft, "Copy and save"), (.topRight, "Paste")] {
        settings.setAction(.text(note), for: control, profileID: nil)
        settings.setOptions(MappingOptions(note: note), for: control, profileID: nil)
    }
    let swap = DialRequestGrounding(request: "Intervertis les commandes « Copy and save » et « Paste ».", focus: nil)
    let result = swap.describedTransfer(profileID: nil, settings: settings, focus: nil)
    guard case .transfer(let transfer)? = result else { try fail("Resolve the quoted captions as complete operands") }
    try expectEqual(transfer.kind, .swap, "The outer French instruction selects a swap")
    try expectEqual(transfer.source, .topLeft, "Ignore the conjunction inside the first operand")
    try expectEqual(transfer.destination, .topRight, "Use the distinct second operand")
    let copy = DialRequestGrounding(request: "Copy the Copy and save mapping to Top Middle and keep the original.", focus: nil)
    let copyResult = copy.describedTransfer(profileID: nil, settings: settings, focus: nil)
    guard case .transfer(let copyTransfer)? = copyResult else { try fail("Resolve a description with its trailing operand noun") }
    try expectEqual(copyTransfer.source, .topLeft, "Resolve the saved description")
    try expectEqual(copyTransfer.destination, .topMiddle, "Use the named destination")

}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
