import Foundation

/// Recognizes complete, explicit instructions before the assistant asks the model to interpret them.
enum AssistantRequestSyntax {
    enum Transfer: String {
        case copy, move, swap
    }

    // Apostrophes inside words are part of the text, including within a quoted operand.
    private static let quotes = try! NSRegularExpression(
        pattern: #""[^"\r\n]*"|“[^”\r\n]*”|„[^“\r\n]*“|‚[^‘\r\n]*‘|«|‘(?:[^’\r\n]|’(?=\p{L}))*’(?![\p{L}\p{N}])|(?<![\p{L}\p{N}])'(?:[^'\r\n]|'(?=\p{L}))*'(?![\p{L}\p{N}])"#
    )

    static func quotedRanges(in text: String) -> [Range<String.Index>] {
        // Match guillemet openings alongside other quotes, then use the balanced closing delimiter.
        let guillemetEnds = balancedGuillemetEnds(in: text)
        var start = text.startIndex
        var ranges: [Range<String.Index>] = []
        while let match = quotes.firstMatch(in: text, options: .withTransparentBounds,
                                            range: NSRange(start..., in: text)),
              let range = Range(match.range, in: text) {
            start = range.upperBound
            if text[range.lowerBound] == "«" {
                guard let end = guillemetEnds[range.lowerBound] else { continue }
                start = end
            }
            ranges.append(range.lowerBound..<start)
        }
        return ranges
    }

    private static func balancedGuillemetEnds(in text: String) -> [String.Index: String.Index] {
        var openings: [String.Index] = []
        var ends: [String.Index: String.Index] = [:]
        for index in text.indices {
            switch text[index] {
            case "«": openings.append(index)
            case "»":
                if let start = openings.popLast() { ends[start] = text.index(after: index) }
            case _ where text[index].isNewline: openings.removeAll(keepingCapacity: true)
            default: break
            }
        }
        return ends
    }

    private static func isQuoted(_ text: String) -> Bool {
        quotedRanges(in: text).contains(text.startIndex..<text.endIndex)
    }

    static func unquotedText(_ text: String) -> String {
        var result = ""
        var start = text.startIndex
        for range in quotedRanges(in: text) {
            result += text[start..<range.lowerBound] + " "
            start = range.upperBound
        }
        result += text[start...]
        return result
    }

    static func operand(_ text: some StringProtocol) -> String {
        let trimmed = String(text).trimmingCharacters(in: .whitespacesAndNewlines)
        if isQuoted(trimmed) {
            return trimmed.dropFirst().dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    static func removingClosingPunctuation(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = result.last, ".!?,".contains(last) {
            result.removeLast()
            result = result.trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    static func instructionAndNote(_ request: String) -> (instruction: String, note: String?) {
        let quotes = quotedRanges(in: request)
        let cue = #/(?i)(?:\b(?:call (?:it|the mapping)|label it|name it|labeled|give it the description|appelle(?:[- ](?:le|la)| ça| l['’]action)|nomme[- ](?:le|la)|appeler la commande|donne à cette commande (?:la description|le nom)|nenn es|als bezeichnung hätte ich gern|llámalo)\s+)([^\r\n]+)$/#
        guard let match = request.matches(of: cue).first(where: { match in
            !quotes.contains { $0.contains(match.range.lowerBound) }
        }) else { return (request, nil) }
        let value = removingClosingPunctuation(String(match.1))
        let beginsWithQuote = value.first.map { "\"“„«‘‚'".contains($0) } == true
        guard !value.isEmpty, !beginsWithQuote || isQuoted(value) else { return (request, nil) }
        let note = operand(value)
        var instruction = String(request[..<match.range.lowerBound])
        instruction = instruction.replacing(#/(?i)(?:\s+(?:and|et)\s*|[,;]\s*)$/#, with: "")
        return (instruction, note)
    }

    static func keepingNote(_ text: String) -> String {
        text.replacing(#/(?i)(?:[.!;,]\s*|\s+)(?:(?:keep|(?:do not|don['’]t) (?:change|touch)) (?:its|the) (?:label|description|note)(?: unchanged)?|(?:garde|conserve|ne change pas|ne modifie pas) (?:le|la|son|sa) (?:description|libellé|étiquette|note))\s*[.!]?\s*$/#, with: "")
    }

    static func trailingPreservation(_ request: String) -> (main: String, target: String)? {
        let pattern = #/(?i)(?:[.!;,]\s*(?:(?:but|mais|and|et)\s+)?|\s+(?:but|mais)\s+)(?:(?:(?:do not|don['’]t) (?:change|touch)|no (?:changes|edits) to)\s+(.+?)|(?:leave|keep)\s+(.+?)\s+(?:alone|unchanged|as it is)|(?:ne (?:change|modifie) pas|ne touche pas (?:à|au)|pas de (?:changement|modification) (?:pour|sur))\s+(.+?))\s*[.!]?\s*$/#
        let unquoted = quotedRanges(in: request)
        guard let match = request.firstMatch(of: pattern),
              !unquoted.contains(where: { $0.contains(match.range.lowerBound) }),
              let target = match.1 ?? match.2 ?? match.3 else { return nil }
        return (String(request[..<match.range.lowerBound]), operand(target))
    }

    static func requestsNegation(_ text: String) -> Bool {
        let instruction = unquotedText(text)
        return instruction.contains(#/(?i)\b(?:never|not|don['’]t|nicht|kein|sauf|außer|salvo|no\s+(?:uses?|cambies)|n(?:e\s+|['’])[^.!?;]{1,64}\s+(?:pas|jamais))\b/#)
            || instruction.contains(#/(?i)^\s*(?:(?:please|(?:could|can|would) you)\s+|merci (?:de\s+|d['’]))?(?:no (?:mapping )?(?:changes?|edits?)(?=\s+(?:to|for|on|please)\b|\s*(?:[.!?,;]|$))|(?:aucun|pas de) (?:changement|modification)s?|aucune modifications?|ne rien (?:changer|modifier)|(?:leave|keep) [^.!?;]+? (?:unchanged|alone|as is|as it is)|avoid (?:changing|touching|setting|putting|mapping|binding|assigning|adding|removing|using|sending)|[ée]vit(?:e|ez|er)(?: de\s+| d['’])(?:changer|modifier|toucher|mettre|affecter|assigner|ajouter|supprimer|utiliser|envoyer))\b/#)
    }

    private static let transferHead = #/(?i)^\s*(?:(?:please|(?:could|can|would) you(?: please)?|peux-tu|pouvez-vous|s['’]il te pla[iî]t)\s+)?(swap|trade|exchange|copy|move|intervert(?:is|issez|ir)|[ée]change(?:z|r)?|permute(?:z|r)?|inverse(?:z|r)?|copie(?:z|r)?|d[ée]place(?:z|r)?)\s+([^\r\n]+)/#

    static func transferIntent(_ request: String) -> Transfer? {
        guard !requestsNegation(request) else { return nil }
        let text = unquotedText(request)
        guard menuAssignment(request) == nil else { return nil }
        if let match = text.firstMatch(of: transferHead) {
            // An operand can itself be named Copy or Move. A second instruction needs a clause boundary.
            guard !match.2.contains(#/(?i)(?:[.!;]|\b(?:and then|then|puis|ensuite)\b)\s*(?:swap|trade|exchange|copy|move|intervertis|[ée]change|copie|d[ée]place|assign|map|set|mets)\b/#) else {
                return nil
            }
            let verb = match.1.lowercased()
            if verb.hasPrefix("cop") { return .copy }
            if verb == "move" || verb.hasPrefix("dépl") || verb.hasPrefix("depl") { return .move }
            return .swap
        }
        let swap = text.contains(#/(?i)\b(?:swap|trade|exchange|tausche|tauschen|[ée]change|[ée]changer|intercambia|intercambiar)\b/#)
        let move = text.contains(#/(?i)\b(?:move|moving|d[ée]place|d[ée]placer|mueve|mover|verschiebe|verschieben)\b/#)
        let copy = text.contains(#/(?i)\b(?:copy|duplicate (?:the )?(?:binding|mapping|action)|copie|copier|copia|copiar|kopiere|kopieren|do that too|does too|auch gehen|tambi[ée]n haga|fasse aussi)\b/#)
        if swap && !move && !copy { return .swap }
        if move && !swap && !copy { return .move }
        if copy && !swap && !move { return .copy }
        return nil
    }

    static func namedTransfer(_ request: String) -> (kind: Transfer, body: String)? {
        guard let kind = transferIntent(request), let match = request.firstMatch(of: transferHead),
              !request.hasSuffix("?")
                || request.contains(#/(?i)^\s*(?:could|can|would) you\b|^\s*(?:peux-tu|pouvez-vous)\b/#)
        else { return nil }
        var body = removingClosingPunctuation(String(match.2))
        if kind == .move {
            body = body.replacing(#/(?i)[.!;]\s*(?:clear the (?:old|original) (?:button|control|input)|efface l['’]affectation de l['’]ancien bouton)\s*$/#, with: "")
        } else if kind == .copy {
            body = body.replacing(#/(?i)(?:,?\s+and\s+|[.!;]\s*|,?\s+et\s+)(?:keep the original|garde l['’]originale?)\s*$/#, with: "")
        }
        return (kind, body)
    }

    static func removingOperandArticle(_ body: String) -> String {
        body.replacing(#/(?i)^(?:(?:the )?(?:actions?|mappings?|bindings?) (?:named |called |for |from |on )?|the |from |(?:les |la |le )?(?:commandes?|actions?|affectations?) (?:nomm[ée]e?s? )?)/#, with: "")
    }

    static func shortenedOperand(_ name: String) -> String {
        removingOperandArticle(name)
            .replacing(#/(?i) (?:mappings?|bindings?|actions?|commandes?|affectations?)$/#, with: "")
    }

    static func operandPairs(in text: String, separatedBy separator: Regex<Substring>) -> [(Substring, Substring)] {
        let quotes = quotedRanges(in: text)
        return text.matches(of: separator).compactMap { match in
            guard !quotes.contains(where: { $0.overlaps(match.range) }) else { return nil }
            return (text[..<match.range.lowerBound], text[match.range.upperBound...])
        }
    }

    static func shortcutChoice(_ request: String) -> (option: Int, target: String?)? {
        let text = removingClosingPunctuation(request)
        let leading = #/(?i)^(?:(?:use|map|bind|choose|take|let['’]s go with|mets(?: plut[oô]t)?|prends|utilise|choisis)\s+)?(?:the\s+|l['’])?(?:option\s+(?:number\s+)?|(?:le|la)\s+)([1-9]\d*)\s+(?:on|for|to|sur|[àa]|pour)\s+(.+?)(?:\s*,?\s+(?:please|pls|stp|s['’]il te pla[iî]t))?$/#
        let reversed = #/(?i)^(?:map|bind|assign|set|associe|affecte)\s+(.+?)\s+(?:to|[àa])\s+(?:the\s+|l['’])?option\s+(?:number\s+)?([1-9]\d*)$/#
        let focused = #/(?i)^(?:use|choose|take|let['’]s go with|mets(?: plut[oô]t)?|prends|utilise|choisis)\s+(?:the\s+|l['’])?(?:option\s+(?:number\s+)?|(?:le|la)\s+)([1-9]\d*)$/#
        guard !requestsNegation(text) else { return nil }
        if let match = text.firstMatch(of: leading), let option = Int(match.1) {
            return (option, operand(match.2))
        }
        if let match = text.firstMatch(of: reversed), let option = Int(match.2) {
            return (option, operand(match.1))
        }
        if let match = text.firstMatch(of: focused), let option = Int(match.1) {
            return (option, nil)
        }
        return nil
    }

    static func menuAssignment(_ request: String) -> (command: String, target: String)? {
        let text = removingClosingPunctuation(request)
        guard !requestsNegation(text) else { return nil }
        if let head = text.firstMatch(of: #/(?i)^(?:map|bind|put|use|assign|mets|associe|affecte|utilise)\s+(?:(?:the\s+)?(?:command|menu (?:item|command))\s+|(?:la\s+)?commande\s+)?/#) {
            let body = String(text[head.range.upperBound...])
            let pairs = operandPairs(in: body, separatedBy: #/(?i)\s+(?:on|onto|to|for|sur|à|pour)\s+/#)
            if pairs.count == 1, let (name, target) = pairs.first,
               isQuoted(String(name)) || head.output.contains(#/(?i)\b(?:command|commande|menu)\b/#) {
                return (operand(name), operand(target))
            }
        }
        if let head = text.firstMatch(of: #/(?i)^(?:set|assign|bind|map|give)\s+/#),
           let tail = text.firstMatch(of: #/(?i)\s+(?:menu )?command$/#),
           head.range.upperBound < tail.range.lowerBound {
            let body = String(text[head.range.upperBound..<tail.range.lowerBound])
            let pairs = operandPairs(in: body, separatedBy: #/(?i)\s+(?:to (?:the )?|the )/#)
            if pairs.count == 1, let (target, name) = pairs.first {
                return (operand(name), operand(target))
            }
        }
        return nil
    }

    private static let focusReference = #/(?i)\b(?:this one|(?:this(?: selected)?|(?:that|the)(?: currently)? selected) (?:button|control|transition|input|combination|dial)|(?:the )?highlighted (?:button|control|transition|input|combination|dial)|celui[- ]ci|ce bouton|le bouton s[ée]lectionn[ée]|la commande s[ée]lectionn[ée]e|diese taste|hier|este bot[oó]n)\b/#

    static func focusRanges(in request: String) -> [Range<String.Index>] {
        request.matches(of: focusReference).map(\.range)
    }

    static func referencesFocus(in request: String) -> Bool {
        let instruction = instructionAndNote(request).instruction
        if let text = exactText(instruction) { return text.control.contains(focusReference) }
        if let choice = shortcutChoice(instruction) {
            return choice.target?.contains(focusReference) ?? true
        }
        if let binding = menuAssignment(instruction) { return binding.target.contains(focusReference) }
        return unquotedText(instruction).contains(focusReference)
    }

    // A spaced modifier list and the same list with + separators both represent one chord.
    static let chord = #/(?:(?:commande?|cmd|cmand|cmnd|comand|control|ctrl|option|opt|alt|shift|maj|mayus|umschalt)(?:\s*[+–-]\s*|\s+)|[⌘⌃⌥⇧]\s*\+?\s*)+(?:f(?:2[0-4]|1\d|[1-9])|space(?: bar)?|espace|escape|esc|return|enter|tab|(?:left|right|up|down) arrow|fleche (?:gauche|droite|haut|bas)|page ?(?:up|down)|[\[\]=+\-←→↑↓]|[a-z0-9])(?![\p{L}\p{N}])/#

    static func canonicalChord(_ text: String) -> String {
        text.replacing(#/\b(?:commande|cmand|cmnd|comand)\b/#, with: "command")
            .replacing(#/\b(?:maj|mayus|umschalt)\b/#, with: "shift")
            .replacing(#/\bfleche gauche\b/#, with: "left arrow")
            .replacing(#/\bfleche droite\b/#, with: "right arrow")
            .replacing(#/\bfleche haut\b/#, with: "up arrow")
            .replacing(#/\bfleche bas\b/#, with: "down arrow")
            .replacing(#/\bpageup\b/#, with: "page up")
            .replacing(#/\bpagedown\b/#, with: "page down")
            .replacing(#/\bespace\b/#, with: "space")
            .replacing(#/\b(?:command|cmd|control|ctrl|option|opt|alt|shift)\s*(?:[+–-]\s*|\s+)/#) {
                $0.output.prefix(while: \.isLetter) + "+"
            }
    }

    private static let sameShortcutReference = #/(?i)\b(?:same (?:key|shortcut)|m[eê]me (?:touche|raccourci)|gleiche[nr]? taste|misma tecla|mismo atajo)\b/#

    static func referencesSameShortcut(_ request: String) -> Bool {
        unquotedText(request).contains(sameShortcutReference)
    }

    static func sameShortcutInstruction(_ request: String) -> String? {
        guard !requestsNegation(request), referencesSameShortcut(request) else { return nil }
        let head = request.replacing(#/(?i)[.!;]\s*(?:keep|leave|garde|conserve)\s+[^.!?;]+[.!]?\s*$/#, with: "")
        let instruction = removingClosingPunctuation(unquotedText(head))
        guard instruction.contains(sameShortcutReference), !head.contains("?"),
              instruction.contains(#/(?i)\b(?:on|for|to|onto|sur|pour|auf|en)\b|\bà\s/#),
              !instruction.contains(#/(?i)\b(?:or|ou|only if|sauf|and then|then|puis|ensuite)\b|[.!;?]/#) else { return nil }
        return head
    }

    static func maskingTypedPayloads(in instruction: String) -> String {
        var command = ""
        var start = instruction.startIndex
        for range in quotedRanges(in: instruction) {
            let prefix = instruction[..<range.lowerBound]
            guard prefix.contains(#/(?i)\b(?:type|write|insert|saisis|tape|ins[eè]re)\s+(?:(?:exactly|exactement)\s+)?$/#) else { continue }
            command += instruction[start..<range.lowerBound] + "literal text"
            start = range.upperBound
        }
        return command + instruction[start...]
    }

    static func exactText(_ request: String) -> (control: String, value: String)? {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = quotedRanges(in: text).last, !requestsNegation(text) else { return nil }
        let suffix = removingClosingPunctuation(String(text[range.upperBound...]))
        guard suffix.isEmpty || suffix.wholeMatch(of: #/(?i)(?:exactly|including the (?:period|punctuation)|exactement|point compris)/#) != nil else {
            return nil
        }
        let prefix = text[..<range.lowerBound]
        let pattern = #/(?i)^(?:(?:when (?:i )?(?:press|tap)|quand j['’]appuie sur)\s+(.+?)\s*,\s*(?:(?:it )?(?:should|must) |(?:je veux que )?[çc]a )?|(?:(?:make|set)\s+)?(.+?)\s+(?:(?:should|must|to)\s+)?)(?:type|write|insert|saisis|tape|ins[eè]re)\s+(?:(?:exactly|exactement)\s+)?$/#
        guard let match = prefix.wholeMatch(of: pattern), let control = match.1 ?? match.2 else { return nil }
        let value = text[range].dropFirst().dropLast()
        let literal = text[range.lowerBound] == "«" ? value.trimmingCharacters(in: .whitespaces) : String(value)
        guard !literal.isEmpty else { return nil }
        return (operand(control), literal)
    }
}
