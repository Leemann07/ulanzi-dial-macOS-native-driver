struct ButtonCombination: Hashable, Codable, CodingKeyRepresentable, Sendable {
    let buttons: Set<D100HControl>
    let dial: D100HControl?

    init(buttons: Set<D100HControl>, dial: D100HControl? = nil) {
        self.buttons = buttons
        self.dial = dial
    }

    var isValid: Bool {
        guard buttons.allSatisfy(\.supportsHold) else { return false }
        if let dial { return !buttons.isEmpty && (dial == .dialPress || dial.isRotation) }
        return buttons.count >= 2
    }

    var title: String {
        (orderedButtons.map(\.displayName) + [dial?.displayName].compactMap { $0 })
            .joined(separator: String(localized: " + ", comment: "Separator between controls in a button combination."))
    }

    private var orderedButtons: [D100HControl] {
        buttons.sorted { $0.rawValue < $1.rawValue }
    }

    private var code: String {
        let names = orderedButtons.map { String($0.rawValue) }.joined(separator: "+")
        return dial.map { names + ":" + String($0.rawValue) } ?? names
    }

    private init?(code: String) {
        let parts = code.split(separator: ":", omittingEmptySubsequences: false)
        guard let first = parts.first, parts.count <= 2 else { return nil }
        let values = first.split(separator: "+", omittingEmptySubsequences: false)
        let parsedButtons = values.compactMap { UInt8($0).flatMap(D100HControl.init(rawValue:)) }
        guard parsedButtons.count == values.count else { return nil }
        let dial = parts.count == 2 ? UInt8(parts[1]).flatMap(D100HControl.init(rawValue:)) : nil
        self.init(buttons: Set(parsedButtons), dial: dial)
        guard isValid, self.code == code else { return nil }
    }

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }

        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    var codingKey: any CodingKey { Key(stringValue: code) }

    init?(codingKey: some CodingKey) {
        self.init(code: codingKey.stringValue)
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let combination = Self(code: try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid D100H button combination.")
        }
        self = combination
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(code)
    }
}

extension DialMappings {
    func effectiveCombinations(profileID: String?) -> [ButtonCombination: DialAction] {
        let profile = profile(withID: profileID)
        let local = profile?.combinations ?? [:]
        guard profile?.inheritsCombinations != false, let fallbackCombinations else { return local }
        return fallbackCombinations.merging(local) { _, action in action }
    }

    mutating func setCombinationAction(_ action: DialAction?, for combination: ButtonCombination, profileID: String?) {
        guard combination.isValid else { return }
        if let profileID {
            guard let index = profiles.firstIndex(where: { $0.id == profileID }) else { return }
            var actions = profiles[index].combinations ?? [:]
            actions[combination] = action
            profiles[index].combinations = actions.isEmpty ? nil : actions
        } else {
            var actions = fallbackCombinations ?? [:]
            actions[combination] = action == DialAction.none ? nil : action
            fallbackCombinations = actions.isEmpty ? nil : actions
        }
    }

    func combinationSnapshot(profileID: String?) -> [ButtonCombination: DialAction]? {
        let effective = effectiveCombinations(profileID: profileID)
        guard !effective.isEmpty || profile(withID: profileID)?.inheritsCombinations == false else { return nil }
        return effective
    }
}
