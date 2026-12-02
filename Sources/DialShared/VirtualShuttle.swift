import Foundation

enum VirtualShuttleTrigger: String, Codable, CaseIterable, Sendable {
    case off, upperLeft, lowerLeft, upperRight, lowerRight, dial, dialToggle

    var title: String {
        switch self {
        case .off: String(localized: "Off")
        case .dial: String(localized: "Press and Turn Dial")
        case .dialToggle: String(localized: "Click Dial to Toggle")
        case .upperLeft, .lowerLeft, .upperRight, .lowerRight: button?.displayName ?? String(localized: "Off")
        }
    }

    var button: D100HControl? {
        switch self {
        case .upperLeft: .upperLeft
        case .lowerLeft: .lowerLeft
        case .upperRight: .upperRight
        case .lowerRight: .lowerRight
        case .off, .dial, .dialToggle: nil
        }
    }

    var activationControl: D100HControl? {
        self == .dialToggle ? .dialPress : button
    }

    func reserves(_ control: D100HControl) -> Bool {
        activationControl == control || (self == .dial && (control == .heldClockwise || control == .heldCounterclockwise))
    }

    func reserves(_ combination: ButtonCombination) -> Bool {
        if let button, combination.buttons.contains(button) { return true }
        return combination.dial.map { reserves($0) } == true
    }
}

enum VirtualShuttleControl: Hashable, Codable, Sendable {
    case zone(Int)
    case transition(from: Int, to: Int)

    static let zoneRange = -7...7

    static let allControls = zoneRange.map(Self.zone) + zoneRange.flatMap { from in
        zoneRange.filter { $0 != from }.map { Self.transition(from: from, to: $0) }
    }

    var isValid: Bool {
        switch self {
        case .zone(let position): Self.zoneRange.contains(position)
        case .transition(let from, let to): from != to && Self.zoneRange.contains(from) && Self.zoneRange.contains(to)
        }
    }

    var title: String {
        switch self {
        case .zone(let position): Self.positionTitle(position)
        case .transition(let from, let to):
            String(localized: "\(Self.positionTitle(from)) → \(Self.positionTitle(to))",
                   comment: "Virtual Shuttle transition, from its starting position to its destination.")
        }
    }

    var mappingTitle: String {
        switch self {
        case .zone(let position): String(localized: "Shuttle \(Self.positionTitle(position))")
        case .transition(let from, let to): String(localized: "Shuttle \(Self.detentLabel(from)) → \(Self.detentLabel(to))")
        }
    }

    var destinationPosition: Int {
        switch self {
        case .zone(let position): position
        case .transition(_, let to): to
        }
    }

    static func detentLabel(_ position: Int) -> String {
        if position == 0 { return String(localized: "Center") }
        return position < 0
            ? String(localized: "L\(position.magnitude)", comment: "Abbreviated left shuttle-ring position.")
            : String(localized: "R\(position)", comment: "Abbreviated right shuttle-ring position.")
    }

    static func positionTitle(_ position: Int) -> String {
        if position == 0 { return String(localized: "Center", comment: "Neutral position of the Virtual Shuttle.") }
        return position < 0
            ? String(localized: "Left \(position.magnitude)", comment: "Numbered Virtual Shuttle position to the left.")
            : String(localized: "Right \(position)", comment: "Numbered Virtual Shuttle position to the right.")
    }

    static func detentAngle(for position: Int) -> Double {
        Double(position) * .pi / 18
    }

    static func detent(_ detent: Int, isLitThrough position: Int) -> Bool {
        detent >= min(0, position) && detent <= max(0, position)
    }

    var defaultRepeatMilliseconds: Int? {
        guard case .zone(let position) = self, position != 0, Self.zoneRange.contains(position) else { return nil }
        return [550, 380, 260, 170, 110, 75, 45][abs(position) - 1]
    }
}

struct VirtualShuttleEventRepetition: Codable, Equatable {
    var count: Int
    var intervalMilliseconds: Int
    var startDelayMilliseconds: Int

    var repetitions: Int { min(max(count, 1), MacroStep.repetitionRange.upperBound) }
    var interval: Int { min(max(intervalMilliseconds, 0), MacroStep.delayRange.upperBound) }
    var startDelay: Int { min(max(startDelayMilliseconds, 0), MacroStep.delayRange.upperBound) }
}

struct VirtualShuttleBinding: Codable, Equatable {
    var action: DialAction = .none
    var repeats = false
    var repeatIntervalMilliseconds: Int?
    var holdsShortcut: Bool?
    var eventRepetition: VirtualShuttleEventRepetition?
    var note: String?

    var canRepeat: Bool { action.supportsInterval || action.kind == .smoothScroll }

    func heldShortcut(for control: VirtualShuttleControl) -> Shortcut? {
        guard holdsShortcut == true, control.defaultRepeatMilliseconds != nil,
              case .shortcut(let shortcut) = action else { return nil }
        return shortcut
    }

    func repeatInterval(for control: VirtualShuttleControl) -> Int? {
        guard repeats, canRepeat, heldShortcut(for: control) == nil,
              let fallback = control.defaultRepeatMilliseconds else { return nil }
        let range = ButtonRepeatMode.intervalRange
        return min(max(repeatIntervalMilliseconds ?? fallback, range.lowerBound), range.upperBound)
    }

    func finiteRepetition(for control: VirtualShuttleControl) -> VirtualShuttleEventRepetition? {
        guard control.defaultRepeatMilliseconds == nil, canRepeat,
              let eventRepetition, eventRepetition.repetitions > 1 else { return nil }
        return eventRepetition
    }

    func repetitionSummary(for control: VirtualShuttleControl) -> String? {
        if heldShortcut(for: control) != nil { return String(localized: "Hold Key Down") }
        if let repeatEvent = finiteRepetition(for: control) {
            let count = repeatEvent.repetitions
            let interval = repeatEvent.interval
            let delay = repeatEvent.startDelay
            if delay > 0 { return String(localized: "\(count) times, \(interval) ms apart after a \(delay) ms delay") }
            return String(localized: "\(count) times, \(interval) ms apart")
        }
        guard let interval = repeatInterval(for: control) else { return nil }
        if action.kind == .smoothScroll && repeatIntervalMilliseconds == nil { return String(localized: "Smooth Scroll") }
        return String(localized: "Repeat every \(interval) ms")
    }
}

struct VirtualShuttleSettings: Codable, Equatable {
    static let idleRange = 250...2_000
    static let defaultIdleMilliseconds = 650

    var trigger: VirtualShuttleTrigger = .off
    var idleMilliseconds = Self.defaultIdleMilliseconds
    var showsOverlay = true
    var bindings: [VirtualShuttleControl: VirtualShuttleBinding] = [:]
}

struct VirtualShuttleProfile: Codable, Equatable {
    var trigger: VirtualShuttleTrigger?
    var bindings: [VirtualShuttleControl: VirtualShuttleBinding] = [:]
    var inheritsBindings: Bool?
}

extension DialMappings {
    func effectiveVirtualShuttle(profileID: String?) -> VirtualShuttleSettings {
        var settings = virtualShuttle ?? VirtualShuttleSettings()
        let idleRange = VirtualShuttleSettings.idleRange
        settings.idleMilliseconds = min(max(settings.idleMilliseconds, idleRange.lowerBound), idleRange.upperBound)
        if let override = profile(withID: profileID)?.virtualShuttle {
            settings.trigger = override.trigger ?? settings.trigger
            if override.inheritsBindings == false {
                settings.bindings = override.bindings
            } else {
                settings.bindings.merge(override.bindings) { _, binding in binding }
            }
        }
        return settings
    }

    func virtualShuttleSnapshot(profileID: String?) -> VirtualShuttleProfile? {
        guard virtualShuttle != nil || profile(withID: profileID)?.virtualShuttle != nil else { return nil }
        let effective = effectiveVirtualShuttle(profileID: profileID)
        let bindings = effective.bindings.filter { $0.value != VirtualShuttleBinding() }
        return VirtualShuttleProfile(trigger: effective.trigger, bindings: bindings, inheritsBindings: false)
    }
}
