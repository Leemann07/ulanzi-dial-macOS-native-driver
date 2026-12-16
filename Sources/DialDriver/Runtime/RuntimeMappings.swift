/// Keep one settings snapshot and resolve the current input bindings only when
/// the profile or the snapshot changes. Settings can preview a different profile.
struct RuntimeMappings {
    let settings: DialMappings
    private(set) var active: ResolvedProfile
    private(set) var requestedPreview: VirtualShuttlePreviewTarget?
    private(set) var previewShuttle: VirtualShuttleSettings?

    init(_ source: DialMappings, activeID: String? = nil, preview: VirtualShuttlePreviewTarget? = nil) {
        settings = source
        active = ResolvedProfile(settings, profileID: activeID)
        setPreview(preview)
    }

    mutating func activate(_ profileID: String?) {
        guard profileID != active.id else { return }
        active = ResolvedProfile(settings, profileID: profileID)
    }

    mutating func setPreview(_ target: VirtualShuttlePreviewTarget?) {
        requestedPreview = target
        guard let target, target.profileID == nil || settings.profile(withID: target.profileID) != nil else {
            previewShuttle = nil
            return
        }
        previewShuttle = target.profileID == active.id
            ? active.shuttle : settings.effectiveVirtualShuttle(profileID: target.profileID)
    }

    struct ResolvedProfile {
        let id: String?
        let shuttle: VirtualShuttleSettings
        let combinations: [ButtonCombination: DialAction]
        let combinationTriggers: Set<ButtonCombination>
        private(set) var actions: [D100HControl: DialAction] = [:]
        private(set) var repeatModes: [D100HControl: ButtonRepeatMode] = [:]
        private(set) var gestures: ButtonGestureMappings = [:]
        private(set) var enabledGestures: [D100HControl: Set<ButtonGesture>] = [:]
        private(set) var legacyTurnButtons: [D100HControl: Set<D100HControl>] = [:]

        init(_ settings: DialMappings, profileID: String?) {
            id = profileID
            shuttle = settings.effectiveVirtualShuttle(profileID: profileID)
            let trigger = shuttle.trigger
            combinations = settings.effectiveCombinations(profileID: profileID).filter { combination, action in
                combination.isValid && !trigger.reserves(combination) && settings.isActionAssigned(action)
            }
            combinationTriggers = Set(combinations.keys)

            // Limit control lookups to one profile, but validate macro and profile
            // references against the full settings snapshot.
            var local = settings
            local.profiles = settings.profile(withID: profileID).map { [$0] } ?? []
            for control in D100HControl.allCases {
                actions[control] = local.action(for: control, profileID: profileID)
                guard control.supportsHold else { continue }
                repeatModes[control] = local.options(for: control, profileID: profileID).repeatMode
                for gesture in ButtonGesture.allCases {
                    let action = local.gestureAction(for: gesture, control: control, profileID: profileID)
                    guard settings.isActionAssigned(action) else { continue }
                    gestures[control, default: [:]][gesture] = action
                    enabledGestures[control, default: []].insert(gesture)
                    if let turn = gesture.dialControl {
                        legacyTurnButtons[turn, default: []].insert(control)
                    }
                }
            }
        }
    }
}
