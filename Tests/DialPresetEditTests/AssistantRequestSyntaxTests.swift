import Foundation

func testAssistantQuotedOperands() throws {
    func quoted(_ text: String) -> [String] {
        AssistantRequestSyntax.quotedRanges(in: text).map { String(text[$0]) }
    }

    let nested = "Set Top Right to type «leave «Top Left» unchanged» exactly."
    try expectEqual(quoted(nested), ["«leave «Top Left» unchanged»"], "Treat nested guillemets as one operand")
    try expectEqual(AssistantRequestSyntax.exactText(nested)?.value, "leave «Top Left» unchanged",
                    "Preserve nested punctuation in a typed payload")
    try expectEqual(quoted("Use „Informationen einblenden“ or ‚Suchen‘, then “Find”."),
                    ["„Informationen einblenden“", "‚Suchen‘", "“Find”"], "Recognize German and English quotes together")
    try expectEqual(AssistantRequestSyntax.instructionAndNote("Top Left F5, call it „Prüfung“.").note, "Prüfung",
                    "Unwrap German quotes in a note")
    try expectEqual(AssistantRequestSyntax.instructionAndNote("Top Left F5, call it „Prüfung.").note, nil,
                    "Do not accept an unclosed German quote as the note text")
    try expectEqual(quoted("I'd say 'don't panic' or ‘l’utilisateur n’est pas prêt’."),
                    ["'don't panic'", "‘l’utilisateur n’est pas prêt’"], "Keep apostrophes within straight and curly operands")
}
