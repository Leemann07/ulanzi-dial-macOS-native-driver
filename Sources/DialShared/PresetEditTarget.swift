import Foundation

enum PresetEditTarget: Hashable {
    case control(D100HControl)
    case gesture(D100HControl, ButtonGesture)
    case combination(ButtonCombination)
    case shuttle(VirtualShuttleControl)
    case activation

    static let controlIDs = D100HControl.allCases.map { String(describing: $0) }

    static func explicitActivation(in request: String) -> VirtualShuttleTrigger? {
        let terminal = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!"))
        let command = request.trimmingCharacters(in: terminal).lowercased()
        guard let match = command.wholeMatch(of: #/(?:set|change) (?:the )?virtual shuttle (?:activation|trigger) to (.+)/#)
        else { return nil }
        let value = String(match.1).trimmingCharacters(in: .whitespaces)
        switch value {
        case "click dial to toggle": return .dialToggle
        case "press and turn dial": return .dial
        default:
            return VirtualShuttleTrigger.allCases.first {
                $0.title.lowercased() == value || $0.rawValue.lowercased() == value
            }
        }
    }

    init?(_ identifier: String) {
        func control(_ name: String) -> D100HControl? {
            D100HControl.allCases.first { String(describing: $0) == name }
        }
        let parts = identifier.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        switch (parts.first, parts.count) {
        case ("virtualShuttle", 1):
            self = .activation
        case ("gesture", 3):
            guard let button = control(parts[1]), button.supportsHold, let gesture = ButtonGesture(rawValue: parts[2]) else { return nil }
            self = .gesture(button, gesture)
        case ("zone", 2):
            guard let position = Int(parts[1]), VirtualShuttleControl.zoneRange.contains(position) else { return nil }
            self = .shuttle(.zone(position))
        case ("transition", 3):
            guard let from = Int(parts[1]), let to = Int(parts[2]) else { return nil }
            let transition = VirtualShuttleControl.transition(from: from, to: to)
            guard transition.isValid else { return nil }
            self = .shuttle(transition)
        case ("combination", 2), ("combination", 3):
            let key = parts.dropFirst().joined(separator: ":")
            guard let combination = ButtonCombination(codingKey: CombinationKey(stringValue: key)) else { return nil }
            self = .combination(combination)
        case (_, 1):
            if let input = control(identifier) { self = .control(input); return }
            let gestureParts = identifier.split(separator: ".").map(String.init)
            if gestureParts.count == 2 {
                self.init("gesture:" + gestureParts.joined(separator: ":"))
                return
            }
            let names = identifier.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
            let controls = names.compactMap(control)
            guard names.count == controls.count, controls.count > 1, Set(controls).count == controls.count else { return nil }
            let dial = controls.filter { !$0.supportsHold }
            guard dial.count <= 1 else { return nil }
            let combination = ButtonCombination(buttons: Set(controls.filter(\.supportsHold)), dial: dial.first)
            guard combination.isValid else { return nil }
            self = .combination(combination)
        default:
            return nil
        }
    }

    var title: String {
        switch self {
        case .control(let control): control.displayName
        case .gesture(let control, let gesture):
            String(localized: "\(control.displayName) · \(gesture.title)", comment: "Physical button and its gesture.")
        case .combination(let combination): combination.title
        case .shuttle(let control): String(localized: "Virtual Shuttle · \(control.title)")
        case .activation: String(localized: "Virtual Shuttle Trigger")
        }
    }

    private struct CombinationKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }
}
