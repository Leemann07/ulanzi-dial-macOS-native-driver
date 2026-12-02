import Foundation

enum ButtonGesture: String, Codable, CaseIterable {
    case doublePress, longPress, clockwise, counterclockwise

    var title: String {
        switch self {
        case .doublePress: String(localized: "Double Press")
        case .longPress: String(localized: "Long Press")
        case .clockwise: String(localized: "Hold and Turn Clockwise")
        case .counterclockwise: String(localized: "Hold and Turn Counterclockwise")
        }
    }

    var dialControl: D100HControl? {
        switch self {
        case .clockwise: .clockwise
        case .counterclockwise: .counterclockwise
        case .doublePress, .longPress: nil
        }
    }
}

typealias ButtonGestureMappings = [D100HControl: [ButtonGesture: DialAction]]

extension Dictionary where Key == D100HControl, Value == [ButtonGesture: DialAction] {
    var configuredActions: [DialAction] { values.flatMap(\.values) }
}

extension DialMappings {
    func gestureAction(for gesture: ButtonGesture, control: D100HControl, profileID: String?) -> DialAction {
        let profile = profile(withID: profileID)
        if let action = profile?.gestures?[control]?[gesture] { return action }
        if profile?.inheritsGestures == false { return .none }
        return fallbackGestures?[control]?[gesture] ?? .none
    }

    func enabledGestures(for control: D100HControl, profileID: String?) -> Set<ButtonGesture> {
        guard control.supportsHold else { return [] }
        return Set(ButtonGesture.allCases.filter { gesture in
            isActionAssigned(gestureAction(for: gesture, control: control, profileID: profileID))
        })
    }

    func isActionAssigned(_ action: DialAction) -> Bool {
        switch action {
        case .none, .shortcutDraft, .openApp(nil): false
        case .text(let text): !text.isEmpty
        case .modifierHold(let modifiers): !modifiers.isEmpty
        case .openWebsite(let address): DialAction.websiteURL(from: address) != nil
        case .switchProfile(.profile(let id)): profile(withID: id) != nil
        case .macro(let id): id.map { id in macros?.contains(where: { $0.id == id }) == true } ?? false
        default: true
        }
    }

    mutating func setGestureAction(_ action: DialAction?, for gesture: ButtonGesture, control: D100HControl,
                                   profileID: String?) {
        guard control.supportsHold else { return }

        func updated(_ mappings: ButtonGestureMappings?, action: DialAction?) -> ButtonGestureMappings? {
            var mappings = mappings ?? [:]
            var actions = mappings[control] ?? [:]
            actions[gesture] = action
            mappings[control] = actions.isEmpty ? nil : actions
            return mappings.isEmpty ? nil : mappings
        }

        if let profileID {
            guard let index = profiles.firstIndex(where: { $0.id == profileID }) else { return }
            if action == nil, profiles[index].inheritsGestures == false {
                // Restore inheritance for this trigger while keeping every other trigger independent.
                let snapshot = gestureSnapshot(profileID: profileID)
                profiles[index].gestures = snapshot
                profiles[index].inheritsGestures = nil
            }
            profiles[index].gestures = updated(profiles[index].gestures, action: action)
        } else {
            fallbackGestures = updated(fallbackGestures, action: action == DialAction.none ? nil : action)
        }
    }

    /// Freeze extra triggers when a profile is copied independently of All Applications.
    func gestureSnapshot(profileID: String?, includeEmpty: Bool = false) -> ButtonGestureMappings? {
        let profile = profile(withID: profileID)
        guard includeEmpty || fallbackGestures?.isEmpty == false ||
                profile?.gestures?.isEmpty == false || profile?.inheritsGestures == false else { return nil }
        var snapshot: ButtonGestureMappings = [:]
        for control in D100HControl.allCases where control.supportsHold {
            snapshot[control] = Dictionary(uniqueKeysWithValues: ButtonGesture.allCases.map { gesture in
                (gesture, gestureAction(for: gesture, control: control, profileID: profileID))
            })
        }
        return snapshot
    }
}
