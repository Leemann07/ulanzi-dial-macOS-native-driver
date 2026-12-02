import Foundation

enum DialMappingViewMode: String {
    case diagram, preview, list

    init(savedValue: String?, legacyList: Bool) {
        self = savedValue.flatMap(Self.init(rawValue:)) ?? (legacyList ? .list : .diagram)
    }
}

struct DiagramPreview {
    struct Entry: Identifiable {
        enum ID: Hashable {
            case physical(D100HControl)
            case gesture(D100HControl, ButtonGesture)
            case shuttle(VirtualShuttleControl)
            case combination(ButtonCombination)

            var components: (control: D100HControl?, buttons: Set<D100HControl>, shuttle: VirtualShuttleControl?) {
                switch self {
                case .physical(let control): (control, [], nil)
                case .gesture(let button, let gesture): (gesture.dialControl, [button], nil)
                case .shuttle(let control): (nil, [], control)
                case .combination(let combination): (combination.dial, combination.buttons, nil)
                }
            }
        }

        let id: ID
        let title: String
        let assignment: String
        var note: String? = nil
        let isAssigned: Bool

        var caption: String { note ?? assignment }
        var details: String { [note, assignment].compactMap { $0 }.joined(separator: "\n") }
    }

    struct Activity: Equatable {
        var physical: Set<D100HControl> = []
        var lastInput: D100HControl? = nil
        var combination: ButtonCombination? = nil
        var shuttlePosition: Int? = nil
        var shuttleMovement: VirtualShuttleControl? = nil
        var shuttleTransitions: Set<VirtualShuttleControl> = []
    }

    let buttons: [Entry]
    let wheel: [Entry]
    let gestures: [Entry]
    let combinations: [Entry]
    let showsShuttleControls: Bool

    init(mappings: DialMappings, profileID: String?) {
        let shuttle = mappings.effectiveVirtualShuttle(profileID: profileID)
        let trigger = shuttle.trigger
        showsShuttleControls = trigger != .off

        func summary(_ action: DialAction) -> String {
            mappings.isActionAssigned(action) ? mappings.actionTitle(for: action) : String(localized: "Unassigned")
        }

        func physical(_ control: D100HControl) -> Entry {
            if trigger.reserves(control) {
                let assignment = trigger == .dialToggle
                    ? String(localized: "Virtual Shuttle toggle")
                    : String(localized: "Virtual Shuttle activation")
                return Entry(id: .physical(control), title: control.displayName, assignment: assignment, isAssigned: true)
            }
            let action = mappings.action(for: control, profileID: profileID)
            let note = mappings.options(for: control, profileID: profileID).note.trimmingCharacters(in: .whitespacesAndNewlines)
            return Entry(id: .physical(control), title: control.displayName, assignment: summary(action),
                         note: note.isEmpty ? nil : note, isAssigned: mappings.isActionAssigned(action))
        }

        buttons = D100HControl.allCases.filter { !$0.isRotation }.map(physical)
        var wheel = D100HControl.allCases.filter(\.isRotation).map(physical)
        if showsShuttleControls {
            for control in VirtualShuttleControl.allControls {
                let binding = shuttle.bindings[control]
                if case .transition = control, binding == nil || binding == VirtualShuttleBinding() { continue }
                let action = binding?.action ?? .none
                let note = binding?.note?.trimmingCharacters(in: .whitespacesAndNewlines)
                wheel.append(Entry(id: .shuttle(control), title: control.mappingTitle,
                                   assignment: summary(action), note: note?.isEmpty == false ? note : nil,
                                   isAssigned: mappings.isActionAssigned(action)))
            }
        }
        self.wheel = wheel

        gestures = D100HControl.allCases.filter(\.supportsHold).flatMap { control in
            ButtonGesture.allCases.compactMap { gesture in
                let action = mappings.gestureAction(for: gesture, control: control, profileID: profileID)
                guard mappings.isActionAssigned(action) else { return nil }
                let reserved = trigger.reserves(control)
                let description = reserved ? String(localized: "Reserved by Virtual Shuttle") : mappings.actionTitle(for: action)
                return Entry(id: .gesture(control, gesture),
                             title: String(localized: "\(control.displayName) · \(gesture.title)", comment: "Button followed by its trigger in the preview."),
                             assignment: description, isAssigned: !reserved)
            }
        }

        combinations = mappings.effectiveCombinations(profileID: profileID).compactMap { combination, action in
            guard combination.isValid else { return nil }
            let reserved = trigger.reserves(combination)
            let assignment = if action == .none {
                String(localized: "Disabled")
            } else if reserved {
                String(localized: "Reserved by Virtual Shuttle")
            } else {
                summary(action)
            }
            return Entry(id: .combination(combination), title: combination.title,
                         assignment: assignment, isAssigned: !reserved && mappings.isActionAssigned(action))
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func liveRows(_ activity: Activity) -> [Entry.ID] {
        var live = [Entry.ID]()
        if let combination = activity.combination,
           combination.dial == nil || (activity.shuttlePosition == nil && activity.shuttleMovement == nil),
           combinations.contains(where: { $0.id == .combination(combination) && $0.isAssigned }) {
            live.append(.combination(combination))
        }
        let visibleWheel = Set(wheel.map(\.id))
        let position = activity.shuttlePosition ?? activity.shuttleMovement?.destinationPosition
        if let movement = activity.shuttleMovement, visibleWheel.contains(.shuttle(movement)) {
            live.append(.shuttle(movement))
        }
        if let position, visibleWheel.contains(.shuttle(.zone(position))) {
            live.append(.shuttle(.zone(position)))
        }
        for entry in wheel {
            if case .shuttle(let control) = entry.id, activity.shuttleTransitions.contains(control), !live.contains(entry.id) {
                live.append(entry.id)
            }
        }
        let preferred = activity.lastInput.flatMap { activity.physical.contains($0) ? [$0] : nil } ?? []
        let physical = preferred + D100HControl.allCases.filter { $0 != activity.lastInput && activity.physical.contains($0) }
        let handledDial = live.first?.components.control
        live += physical.compactMap { control in
            guard !control.isRotation || (position == nil && handledDial != control) else { return nil }
            return .physical(control)
        }
        return live
    }
}
