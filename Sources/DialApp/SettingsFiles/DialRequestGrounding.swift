import Foundation

/// References recognized in the current user turn, before interpreting a model response.
struct DialRequestGrounding {
    private struct Mention<Value> {
        let range: Range<String.Index>
        let value: Value
    }

    private let request: String
    private let command: String
    private let instruction: String
    private let focus: PresetEditTarget?
    let protectedTargets: Set<PresetEditTarget>
    private let keyboard: DocumentedShortcutKeyboard
    private let targets: [Mention<PresetEditTarget>]
    private let keys: [Mention<String>]
    let requestedNote: String?

    init(request: String, focus: PresetEditTarget?, keyboard: DocumentedShortcutKeyboard? = nil, priorOption: Int? = nil,
         localizedKeyNames: Bool = false) {
        self.request = request
        self.focus = focus
        let keyboard = keyboard ?? DocumentedShortcutKeyboard(layout: AppShortcutKeyboardLayout.current())
        self.keyboard = keyboard
        let parsed = AssistantRequestSyntax.instructionAndNote(request)
        let commandText = AssistantRequestSyntax.keepingNote(parsed.instruction)
        let preservation = AssistantRequestSyntax.trailingPreservation(commandText)
        let preserved = preservation.flatMap { Self(request: $0.target, focus: focus, keyboard: keyboard).explicitPhysicalControl }
        let instruction = preserved == nil ? commandText : (preservation?.main ?? commandText)
        self.instruction = instruction
        protectedTargets = Set([preserved].compactMap { $0 })
        let menuControl = AssistantRequestSyntax.menuAssignment(instruction).map { "menu command \($0.target)" }
        let folded = Self.fold(menuControl ?? AssistantRequestSyntax.maskingTypedPayloads(in: instruction))
        command = localizedKeyNames ? Self.localizedModifierNames(folded) : folded
        requestedNote = parsed.note
        targets = Self.controlMentions(in: command, focus: focus)
        let recognized = Self.keyMentions(in: command, excluding: targets.map(\.range), keyboard: keyboard,
                                          requireLiteralSeparators: localizedKeyNames)
        // An explicit choice from the immediately preceding lookup is not the Option modifier.
        keys = priorOption.map { option in
            recognized.filter { $0.value.caseInsensitiveCompare("option+\(option)") != .orderedSame }
        } ?? recognized
    }

    var mentionedControls: [PresetEditTarget] {
        var seen: Set<PresetEditTarget> = []
        return targets.map(\.value).filter { seen.insert($0).inserted }
    }

    var hasLiteralKey: Bool { !keys.isEmpty }

    var literalKeys: [String] { keys.map(\.value) }

    // These are keyboard labels. They carry no edit or lookup intent.
    static func localizedModifierNames(_ text: String) -> String {
        text.replacing(#/(?i)\b(?:commande|comando|befehl(?:staste)?)\b/#, with: "command")
            .replacing(#/(?i)\b(?:contrôle|controle|strg|steuerung(?:staste)?)\b/#, with: "control")
            .replacing(#/(?i)\bopci[oó]n\b(?=\s*[+–-])/#, with: "option")
            .replacing(#/(?i)\b(?:wahltaste|alternativtaste)\b/#, with: "option")
            .replacing(#/(?i)\b(?:maj(?:uscule)?|may[uú]s(?:culas)?|umschalt(?:taste)?)\b/#, with: "shift")
    }

    static func localizedChord(_ text: String) -> String {
        AssistantRequestSyntax.canonicalChord(localizedModifierNames(text.lowercased()))
    }

    var negatesRequestedEdit: Bool {
        AssistantRequestSyntax.requestsNegation(instruction)
            || !protectedTargets.isDisjoint(with: mentionedControls)
    }

    var explicitPhysicalControl: PresetEditTarget? {
        guard targets.count == 1, let mention = targets.first, case .control = mention.value else { return nil }
        let filler: Set<String> = ["the", "button", "control", "input", "la", "le", "bouton", "die", "taste", "el", "boton"]
        guard Self.words(in: command).allSatisfy({ mention.range.overlaps($0.range) || filler.contains($0.value) }) else {
            return nil
        }
        return mention.value
    }

    var referencesSameAssignment: Bool {
        AssistantRequestSyntax.unquotedText(command)
            .contains(#/\b(?:same (?:key|shortcut|action|binding)|meme (?:touche|raccourci|action)|gleiche[nr]? (?:taste|aktion)|misma tecla|mismo atajo)\b/#)
    }

    var referencesSameShortcutOnly: Bool {
        AssistantRequestSyntax.referencesSameShortcut(instruction)
    }

    var sameShortcutDestination: PresetEditTarget? {
        guard !negatesRequestedEdit, let main = AssistantRequestSyntax.sameShortcutInstruction(instruction) else { return nil }
        let controls = Set(Self.controlMentions(in: Self.fold(main), focus: focus).map(\.value))
        guard controls.count == 1 else { return nil }
        return controls.first
    }

    var transferIntent: PhysicalBindingTransfer.Kind? {
        guard !negatesRequestedEdit else { return nil }
        return AssistantRequestSyntax.transferIntent(instruction).flatMap { PhysicalBindingTransfer.Kind(rawValue: $0.rawValue) }
    }

    var explicitShortcutChoice: (target: PresetEditTarget, option: Int, note: String?)? {
        guard !negatesRequestedEdit, let choice = AssistantRequestSyntax.shortcutChoice(instruction) else { return nil }
        let target: PresetEditTarget?
        if let name = choice.target {
            target = Self(request: name, focus: focus).explicitPhysicalControl
        } else {
            target = focus
        }
        guard let target else { return nil }
        return (target, choice.option, requestedNote)
    }

    var explicitAppCommandBinding: (target: PresetEditTarget, command: String, note: String?)? {
        guard !negatesRequestedEdit, let binding = AssistantRequestSyntax.menuAssignment(instruction),
              let target = Self(request: binding.target, focus: focus).explicitPhysicalControl else { return nil }
        return (target, binding.command, requestedNote)
    }

    var referencesOppositeDirection: Bool {
        command.contains(#/\b(?:other|opposite) direction\b|\bautre sens\b|\botr[oa] (?:direccion|sentido)\b|\bandere richtung\b/#)
    }

    var asksToRestoreSource: Bool {
        command.contains(#/\b(?:put|set|restore) (?:the )?(?:first|original|old bind\w*|source).{0,32}\b(?:back|as it was)\b/#)
    }

    var hasEditEvidence: Bool {
        let verbText = AssistantRequestSyntax.unquotedText(command)
        return transferIntent != nil || explicitAppCommandBinding != nil || explicitShortcutChoice != nil
            || verbText.contains(#/\b(?:map|bind|assign|set|change|make|give|put|swap|trade|exchange|copy|move|clear|unassign|rename|duplicate|mets|assigne|copia|pon|asigna|tausche|kopiere)\b/#)
            || (!targets.isEmpty && verbText.contains(#/\b(?:send|type|insert text|saisis|tape|tippe|escribe|open|launch|scroll|switch|mute|remove|erase|efface|supprime|entferne|borra|quita)\b/#))
            || (hasLiteralKey && !targets.isEmpty) || referencesSameAssignment || referencesOppositeDirection
    }

    var allowsLookup: Bool {
        guard !hasEditEvidence, !hasLiteralKey, mentionedControls.isEmpty else { return false }
        return command.contains(#/\b(?:shortcuts?|raccourcis?|tastenkurzel|atajos?)\b/#)
            && (command.contains("?")
                || command.contains(#/(?:^|\b)(?:what|which|show|list|find|quels?|quelles?|liste|welche|zeige|cuales?|muestra)(?:\b|$)/#))
    }

    func control(_ generated: PresetEditTarget, evidence: String? = nil) -> PresetEditTarget? {
        if let evidence, !containsEvidence(evidence) { return nil }
        guard !protectedTargets.contains(generated) else { return nil }
        if mentionedControls.contains(generated) { return generated }
        switch generated {
        case .control:
            return nil
        case .gesture(let button, let gesture):
            guard mentionedControls.contains(.control(button)) else { return nil }
            let hasGestureEvidence = switch gesture {
            case .doublePress: command.contains(#/\b(?:(?:double|doble|doppel)\w*|twice|two (?:taps|presses))\b/#)
            case .longPress: command.contains(#/\b(?:long press|long hold|appui long|pulsacion larga|langdruck)\b/#)
            case .clockwise: mentionedControls.contains(.control(.clockwise))
            case .counterclockwise: mentionedControls.contains(.control(.counterclockwise))
            }
            return hasGestureEvidence ? generated : nil
        case .combination(let combination):
            guard command.contains(#/\b(?:hold|holding|while|together|combination|chord|maintiens|mantengo|halte)\b/#),
                  combination.buttons.allSatisfy({ mentionedControls.contains(.control($0)) }),
                  combination.dial.map({ mentionedControls.contains(.control($0)) }) != false else { return nil }
            return generated
        case .shuttle, .activation:
            let id = Self.identifier(for: generated)
            return command.contains(#/\b(?:shuttle|zone|detent|transition)\b/#)
                && (containsEvidence(id) || containsEvidence(generated.title)) ? generated : nil
        }
    }

    /// A model may normalize an explicit key's spelling, but may not invent the key.
    func shortcut(_ value: String?, evidence: String? = nil) -> String? {
        if let evidence, !containsEvidence(evidence) { return nil }
        guard let value, let parsed = keyboard.parse(Self.keyName(Self.fold(value))) else { return nil }
        return keys.first { mention in
            guard let key = keyboard.parse(mention.value) else { return false }
            return parsed.keyCode == key.keyCode && parsed.modifiers == key.modifiers
        }?.value
    }

    func note(_ requested: String?) -> String? {
        guard let requested, let requestedNote, Self.label(requested) == requestedNote else { return nil }
        return requestedNote
    }

    func containsEvidence(_ value: String) -> Bool {
        let value = Self.fold(value.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !value.isEmpty else { return false }
        return Self.fold(request).contains(value)
    }

    func explicitEdits(profileID: String?) -> [PresetEditOperation]? {
        if !negatesRequestedEdit, let text = AssistantRequestSyntax.exactText(instruction),
           let target = Self(request: text.control, focus: focus).explicitPhysicalControl {
            return [.init(kind: .binding, profileID: profileID, trigger: Self.identifier(for: target),
                          action: "text", value: text.value, note: requestedNote)]
        }
        if let scrolls = explicitScrollEdits(profileID: profileID) { return scrolls }
        guard !negatesRequestedEdit,
              !command.contains("?"), targets.count == keys.count, !keys.isEmpty,
              Set(mentionedControls).count == targets.count,
              requestedNote == nil || targets.count == 1 else { return nil }
        let ranges = targets.map(\.range) + keys.map(\.range)
        let other = Self.words(in: command).filter { word in !ranges.contains { $0.overlaps(word.range) } }
        guard other.allSatisfy({ Self.assignmentWords.contains($0.value) }) else { return nil }

        // Require adjacent control/key pairs in the source, in either order. An unpaired list
        // of controls and chords is left to the interpreter.
        var result: [PresetEditOperation] = []
        let ordered = ranges.sorted { $0.lowerBound < $1.lowerBound }
        for pair in stride(from: 0, to: ordered.count, by: 2) {
            let first = ordered[pair], second = ordered[pair + 1]
            guard let target = targets.first(where: { $0.range == first || $0.range == second }),
                  let key = keys.first(where: { $0.range == first || $0.range == second }) else { return nil }
            guard case .control = target.value else { return nil }
            result.append(.init(kind: .binding, profileID: profileID, trigger: Self.identifier(for: target.value),
                                action: "shortcut", value: key.value, note: requestedNote))
        }
        return result
    }

    /// Compile complete named input/scroll pairs without inferring how two lists should be paired.
    private func explicitScrollEdits(profileID: String?) -> [PresetEditOperation]? {
        guard !negatesRequestedEdit, !command.contains("?"), keys.isEmpty,
              let first = targets.first, Set(mentionedControls).count == targets.count,
              requestedNote == nil || targets.count == 1
        else { return nil }
        let prefix = #/\s*(?:please,?\s+)?(?:(?:map|bind|assign|set|make)\s+)?(?:the\s+)?/#
        guard command[..<first.range.lowerBound].wholeMatch(of: prefix) != nil else { return nil }

        var operations: [PresetEditOperation] = []
        for (index, input) in targets.enumerated() {
            guard case .control = input.value else { return nil }
            let next = index + 1
            let end = next < targets.count ? targets[next].range.lowerBound : command.endIndex
            let clause = command[input.range.upperBound..<end]
            guard let match = clause.prefixMatch(of: #/\s*,?\s*(?:(?:should|to)\s+)?scrolls?\s+(up|down|left|right)\b/#),
                  let direction = ScrollDirection(rawValue: String(match.1)) else { return nil }
            let tail = clause[match.range.upperBound...]
            if next < targets.count {
                let separator = #/(?:\s*[,;.]\s*(?:and\s+)?|\s+and\s+|\s*\n\s*)(?:(?:map|bind|assign|set|make)\s+)?(?:the\s+)?/#
                guard tail.wholeMatch(of: separator) != nil else { return nil }
            } else {
                guard tail.wholeMatch(of: #/\s*[.!]?\s*/#) != nil else { return nil }
            }
            operations.append(.init(kind: .binding, profileID: profileID, trigger: Self.identifier(for: input.value),
                                    action: "scroll", value: "\(direction.rawValue):1", note: requestedNote))
        }
        return operations
    }

    /// Match complete transfer requests with named operands. Anything outside these forms
    /// is left to the interpreter, which still has to justify the operation and its operands.
    func explicitTransfers(profileID: String?) -> [PhysicalBindingTransfer]? {
        guard !command.contains("?"), !negatesRequestedEdit,
              keys.isEmpty, requestedNote == nil else { return nil }
        let controls = targets.compactMap { mention -> D100HControl? in
            if case .control(let control) = mention.value { return control }
            return nil
        }
        guard controls.count == targets.count, Set(controls).count == controls.count,
              controls.count == 2 || controls.count == 4 else { return nil }

        var parts: [String] = []
        var start = command.startIndex
        for mention in targets {
            parts.append(String(command[start..<mention.range.lowerBound]))
            parts.append(" inputslot ")
            start = mention.range.upperBound
        }
        parts.append(String(command[start...]))
        let template = Self.words(in: parts.joined()).map(\.value).joined(separator: " ")
            .replacing(#/^(?:please|bitte|stp|por favor) | (?:please|pls|bitte|stp|por favor)$/#, with: "")
            .replacing(#/ (?:leave (?:the )?(?:middle one|middle button|others|rest) (?:alone|unchanged|as it is)|die mitte bleibt so|mitte so lassen)$/#,
                       with: "")

        if controls.count == 4 {
            guard template.wholeMatch(of: #/(?:the (?:[a-z]+ ){1,12}need to )?(?:swap|trade|exchange)(?: (?:the|these|following|pairs|jobs|actions|bindings|mappings))* inputslot (?:goes with|with) inputslot (?:and )?inputslot (?:goes with|with) inputslot/#) != nil else {
                return nil
            }
            return [PhysicalBindingTransfer(kind: .swap, profileID: profileID, source: controls[0], destination: controls[1]),
                    PhysicalBindingTransfer(kind: .swap, profileID: profileID, source: controls[2], destination: controls[3])]
        }
        let kind: PhysicalBindingTransfer.Kind
        if template.wholeMatch(of: #/(?:swap|trade|exchange)(?: (?:the|whatever|what|assignments|actions|bindings|mappings|jobs|on|of))* inputslot (?:and|with) inputslot(?: are doing)?|inputslot und inputslot sollen ihre (?:funktionen|belegungen|aktionen) tauschen/#) != nil {
            kind = .swap
        } else if template.wholeMatch(of: #/copy (?:(?:the )?(?:action|binding|job|mapping) )?(?:from )?inputslot (?:to|onto) inputslot|what inputslot does let inputslot do that too|was (?:die |der )?inputslot macht soll inputslot auch gehen/#) != nil {
            kind = .copy
        } else if template.wholeMatch(of: #/move (?:(?:the )?(?:action|binding|job|mapping) )?(?:from )?inputslot (?:to|onto) inputslot|inputslot s (?:job|action|binding|mapping) belongs (?:in|on) inputslot clear the old (?:button|control|input) after moving it/#) != nil {
            kind = .move
        } else {
            return nil
        }
        return [PhysicalBindingTransfer(kind: kind, profileID: profileID, source: controls[0], destination: controls[1])]
    }

    enum DescribedTransfer {
        case transfer(PhysicalBindingTransfer)
        case clarification(String)
    }

    /// Resolve complete transfer operands against the captions shown for this preset's controls.
    func describedTransfer(profileID: String?, settings: DialMappings, focus: PresetEditTarget?) -> DescribedTransfer? {
        guard !negatesRequestedEdit, requestedNote == nil,
              let instruction = AssistantRequestSyntax.namedTransfer(instruction),
              let kind = PhysicalBindingTransfer.Kind(rawValue: instruction.kind.rawValue) else { return nil }
        let separator = kind == .swap ? #/(?i)\s+(?:and|with|et|avec)\s+/# : #/(?i)\s+(?:to|onto|sur|vers|à)\s+/#

        let captions = D100HControl.allCases.compactMap { control -> (String, D100HControl)? in
            let action = settings.action(for: control, profileID: profileID)
            guard settings.isActionAssigned(action) else { return nil }
            let note = settings.options(for: control, profileID: profileID).note.trimmingCharacters(in: .whitespacesAndNewlines)
            let caption = note.isEmpty ? settings.actionTitle(for: action) : note
            return (Self.normalizedCaption(caption), control)
        }
        struct Operand {
            let name: String
            let controls: [D100HControl]
        }
        func operand(_ text: Substring) -> Operand {
            let name = AssistantRequestSyntax.operand(text)
            if case .control(let control)? = DialRequestGrounding(request: name, focus: focus).explicitPhysicalControl {
                return Operand(name: name, controls: [control])
            }
            func matching(_ name: String) -> [D100HControl] {
                let key = Self.normalizedCaption(name)
                return captions.compactMap { $0.0 == key && !key.isEmpty ? $0.1 : nil }
            }
            let exact = matching(name)
            let shortened = AssistantRequestSyntax.operand(AssistantRequestSyntax.shortenedOperand(name))
            return Operand(name: name, controls: exact.isEmpty ? matching(shortened) : exact)
        }

        func matchingPairs(in body: String) -> [(Operand, Operand)] {
            // A description can itself contain “and” or “with”. Keep only complete matches.
            AssistantRequestSyntax.operandPairs(in: body, separatedBy: separator).compactMap { first, second in
                let source = operand(first)
                let destination = operand(second)
                return source.controls.isEmpty || destination.controls.isEmpty ? nil : (source, destination)
            }
        }
        let body = instruction.body
        var resolved = matchingPairs(in: body)
        if resolved.isEmpty {
            let stripped = AssistantRequestSyntax.removingOperandArticle(body)
                .replacing(#/(?i) (?:mappings?|bindings?|actions?|commandes?|affectations?)$/#, with: "")
            if stripped != body { resolved = matchingPairs(in: stripped) }
        }
        guard resolved.count <= 1 else {
            return .clarification(String(localized: "Which two controls should I use? More than one pair of descriptions matches."))
        }
        guard let (source, destination) = resolved.first else { return nil }
        for operand in [source, destination] where operand.controls.count > 1 {
            let controls = ListFormatter.localizedString(byJoining: operand.controls.map(\.displayName))
            return .clarification(String(localized: "Which control named “\(operand.name)” should I use? It appears on \(controls)."))
        }
        guard let from = source.controls.first, let to = destination.controls.first else { return nil }
        guard !protectedTargets.contains(.control(to)),
              kind == .copy || !protectedTargets.contains(.control(from)) else { return nil }
        guard from != to else {
            return .clarification(String(localized: "Both references point to \(from.displayName). Which other control should I use?"))
        }
        return .transfer(.init(kind: kind, profileID: profileID, source: from, destination: to))
    }

    private static func normalizedCaption(_ text: String) -> String {
        fold(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func identifier(for target: PresetEditTarget) -> String {
        switch target {
        case .control(let control): String(describing: control)
        case .gesture(let control, let gesture): "gesture:\(control):\(gesture.rawValue)"
        case .combination(let combination): "combination:\(combination.codingKey.stringValue)"
        case .shuttle(.zone(let position)): "zone:\(position)"
        case .shuttle(.transition(let from, let to)): "transition:\(from):\(to)"
        case .activation: "virtualShuttle"
        }
    }

    private static func words(in text: String) -> [Mention<String>] {
        text.matches(of: #/[\p{L}\p{N}]+/#).map { Mention(range: $0.range, value: String($0.output)) }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func label(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.last == "." { result.removeLast() }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’«» ").union(.whitespacesAndNewlines))
    }

    private static let controlAliases: [D100HControl: [String]] = [
        .topLeft: ["top lt", "haut gauche", "en haut a gauche", "oben links", "obere linke taste",
                   "arriba izquierda", "arriba a la izquierda"],
        .topMiddle: ["top center", "top centre", "top mid", "haut milieu", "en haut au milieu", "haut centre",
                     "oben mitte", "obere mittlere taste", "arriba centro", "superior central"],
        .topRight: ["top rt", "haut droite", "en haut a droite", "droite en haut", "oben rechts", "rechts oben",
                    "obere rechte taste", "arriba derecha", "arriba a la derecha"],
        .upperLeft: ["upper lt", "gauche superieure", "links oben seitlich", "lateral superior izquierdo"],
        .upperRight: ["upper rt", "droite superieure", "rechts oben seitlich", "lateral superior derecho"],
        .lowerLeft: ["lower lt", "bas gauche", "en bas a gauche", "unten links", "abajo izquierda"],
        .lowerRight: ["lower rt", "bas droite", "en bas a droite", "unten rechts", "abajo derecha"],
        .dialPress: ["dial press", "knob click", "clic du cadran", "dial klick", "clic del dial"],
        .counterclockwise: ["counter clockwise", "anticlockwise", "counterclockwise jog", "jog counterclockwise",
                            "counterclockwise turn", "turn left", "tourne a gauche",
                            "sens antihoraire", "gegen den uhrzeigersinn", "giro a la izquierda", "giro a la izq",
                            "girar a la izquierda", "girar a la izq",
                            "sentido antihorario"],
        .clockwise: ["clockwise jog", "jog clockwise", "clockwise turn", "turn right", "tourne a droite", "sens horaire", "im uhrzeigersinn",
                     "giro a la derecha", "giro a la der", "giro a la dcha", "girar a la derecha", "girar a la dcha",
                     "sentido horario"],
        .heldCounterclockwise: ["hold and turn left", "press and turn left"],
        .heldClockwise: ["hold and turn right", "press and turn right"],
    ]

    private static let focusAliases = ["this one", "this button", "this control", "this selected button", "this selected control",
                                       "this selected transition", "this selected input", "this dial", "this transition",
                                       "the selected button", "the selected control", "that selected button", "that selected control",
                                       "celui ci", "ce bouton", "le bouton selectionne", "la commande selectionnee",
                                       "diese taste", "hier", "este boton"]

    private static func controlMentions(in command: String, focus: PresetEditTarget?) -> [Mention<PresetEditTarget>] {
        let words = words(in: command)
        var aliases: [(words: [String], target: PresetEditTarget)] = D100HControl.allCases.flatMap { control in
            let names = [control.displayName, String(describing: control)] + (controlAliases[control] ?? [])
            return names.map { (Self.words(in: fold($0)).map(\.value), PresetEditTarget.control(control)) }
        }
        if let focus { aliases += focusAliases.map { ($0.components(separatedBy: " "), focus) } }
        var result: [Mention<PresetEditTarget>] = []
        var index = 0
        while index < words.count {
            let matches = aliases.filter { entry in
                guard !entry.words.isEmpty, index + entry.words.count <= words.count else { return false }
                return zip(words[index...], entry.words).allSatisfy { word, alias in
                    let token = word.value == "tp" ? "top" : word.value
                    return token == alias || (entry.words.count > 1 && nearSpelling(token, alias))
                }
            }
            if let length = matches.map({ $0.words.count }).max() {
                let best = matches.filter { $0.words.count == length }
                // Prefer exact aliases over a spelling correction at the same length.
                let exact = best.filter { zip(words[index...], $0.words).allSatisfy { $0.value == $1 } }
                let candidates = Set((exact.isEmpty ? best : exact).map(\.target))
                if candidates.count == 1, let target = candidates.first {
                    let range = words[index].range.lowerBound..<words[index + length - 1].range.upperBound
                    result.append(Mention(range: range, value: target))
                    index += length
                    continue
                }
            }
            index += 1
        }
        return result
    }

    private static func nearSpelling(_ token: String, _ alias: String) -> Bool {
        guard token.count >= 4, alias.count >= 4 else { return false }
        let (shorter, longer) = token.count < alias.count ? (token, alias) : (alias, token)
        return longer.count == shorter.count + 1 && longer.indices.contains { index in
            String(longer[..<index]) + longer[longer.index(after: index)...] == shorter
        }
    }

    private static let namedKey = #/(?:f(?:2[0-4]|1\d|[1-9])|left arrow|right arrow|up arrow|down arrow|flecha izquierda|flecha derecha|pfeil links|pfeil rechts|space(?: bar)?|spacebar|espace|espacio|leertaste|escape|esc|echap|return|enter|tab|home|end|delete|backspace|page up|page down|[←→↑↓])(?![\p{L}\p{N}+])/#
    private static let characterKey = #/\b(?:to|send|hit|press|touche|taste|tecla)\s+([a-z0-9])(?=[.!?,;]|$|\s+(?:key|and|on|for|please|pls)\b)/#

    // A modifier next to a one-letter word can be prose, as in “Shift a Control”.
    static func isUnmarkedLetterChord(_ text: String) -> Bool {
        text.contains(#/\s[\p{L}]$/#) && !text.contains(where: { "+–-⌘⌃⌥⇧".contains($0) })
    }

    private static func keyMentions(in command: String, excluding controls: [Range<String.Index>],
                                    keyboard: DocumentedShortcutKeyboard, requireLiteralSeparators: Bool) -> [Mention<String>] {
        var result: [Mention<String>] = []
        let characters = command.matches(of: characterKey).map { $0.1.startIndex..<$0.1.endIndex }
        for range in command.matches(of: AssistantRequestSyntax.chord).map(\.range) + command.matches(of: namedKey).map(\.range) + characters {
            if range.lowerBound > command.startIndex {
                let previous = command[command.index(before: range.lowerBound)]
                guard !previous.isLetter, !previous.isNumber, previous != "+", !"⌘⌃⌥⇧".contains(previous) else { continue }
            }
            guard !controls.contains(where: { $0.overlaps(range) }),
                  !result.contains(where: { $0.range.overlaps(range) }) else { continue }
            let span = String(command[range])
            guard !requireLiteralSeparators || !isUnmarkedLetterChord(span) else { continue }
            let key = keyName(span)
            if keyboard.parse(key) != nil { result.append(Mention(range: range, value: key)) }
        }
        return result
    }

    private static func keyName(_ name: String) -> String {
        switch name {
        case "esc", "echap": return "Escape"
        case "espace", "espacio", "leertaste": return "Space"
        case "flecha izquierda", "pfeil links", "←", "left": return "Left Arrow"
        case "flecha derecha", "pfeil rechts", "→", "right": return "Right Arrow"
        case "↑", "up": return "Up Arrow"
        case "↓", "down": return "Down Arrow"
        default: break
        }
        return AssistantRequestSyntax.canonicalChord(name)
    }

    private static let assignmentWords: Set<String> = [
        "please", "pls", "map", "bind", "assign", "set", "change", "make", "give", "put", "hit", "send",
        "when", "press", "turn", "to", "on", "a", "the", "key", "shortcut", "and", "thats", "that", "s", "it", "should",
        "just", "only", "button", "control", "for", "use", "with", "instead", "stp", "tap",
        "boutons", "gauche", "droite", "annuler", "retablir", "undo", "redo",
        "associe", "a", "place", "pour", "envoie", "et",
        "mets", "mettre", "assigne", "la", "le", "touche", "sur", "bouton", "juste", "celui", "reste", "pareil",
        "pon", "asigna", "el", "tecla", "al", "con", "solo", "y", "otro", "sentido", "dejalo", "como", "esta",
        "hacia", "lado", "tal", "cual", "mach", "setze", "leg", "die", "taste", "auf", "nur", "und", "bitte",
    ]
}
