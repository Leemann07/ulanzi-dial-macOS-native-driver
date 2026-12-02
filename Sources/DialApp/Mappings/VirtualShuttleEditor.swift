import SwiftUI

struct VirtualShuttleActivationPicker: View {
    @ObservedObject var model: DialModel
    let profileID: String?
    var title: LocalizedStringKey = "Activation"

    private var selection: Binding<VirtualShuttleTrigger?> {
        Binding(get: {
            if let profileID { return model.mappings.profile(withID: profileID)?.virtualShuttle?.trigger }
            return model.mappings.effectiveVirtualShuttle(profileID: nil).trigger
        }, set: { trigger in
            model.setVirtualShuttleTrigger(trigger, profileID: profileID)
        })
    }

    var body: some View {
        let defaultTrigger = model.mappings.effectiveVirtualShuttle(profileID: nil).trigger
        let selection = selection
        NativeSettingsPicker(title, selection: selection, fallback: .menu) {
            if profileID != nil {
                Text("Use Driver Default").tag(Optional<VirtualShuttleTrigger>.none)
            }
            ForEach(VirtualShuttleTrigger.allCases, id: \.self) { trigger in
                Text(trigger.title).tag(Optional(trigger))
            }
        }
        .help(selection.wrappedValue == nil ? Text("Use Driver Default (\(defaultTrigger.title))") : Text(verbatim: ""))
    }
}

struct VirtualShuttleMappingGroup: Identifiable {
    enum Kind: Hashable {
        case positions, clockwise, counterclockwise, longer
    }

    let id: Kind
    let controls: [VirtualShuttleControl]

    var title: LocalizedStringKey {
        switch id {
        case .positions: "Shuttle Positions"
        case .clockwise: "Clockwise Transitions"
        case .counterclockwise: "Counterclockwise Transitions"
        case .longer: "Longer Transitions"
        }
    }

    static func groups(mapped: Set<VirtualShuttleControl>, selection: VirtualShuttleControl?) -> [Self] {
        let positions = VirtualShuttleControl.zoneRange
        let edges = positions.lowerBound..<positions.upperBound
        var groups: [Self] = [
            .init(id: .positions, controls: positions.map(VirtualShuttleControl.zone)),
            .init(id: .clockwise, controls: edges.map { .transition(from: $0, to: $0 + 1) }),
            .init(id: .counterclockwise, controls: edges.reversed().map { .transition(from: $0 + 1, to: $0) })
        ]
        var visible = mapped
        if let selection { visible.insert(selection) }
        let longer = visible.filter {
            if case .transition(let from, let to) = $0 { return abs(to - from) > 1 }
            return false
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        if !longer.isEmpty { groups.append(.init(id: .longer, controls: longer)) }
        return groups
    }
}

struct VirtualShuttleMappingFields: View {
    @ObservedObject var model: DialModel
    let profileID: String?
    let selection: VirtualShuttleControl
    let onSelect: (VirtualShuttleControl) -> Void
    let onShowMacros: () -> Void

    private enum RepeatRate: Hashable { case zoneRate, custom }

    private var settings: VirtualShuttleSettings { model.mappings.effectiveVirtualShuttle(profileID: profileID) }
    private var selectedBinding: VirtualShuttleBinding { settings.bindings[selection] ?? .init() }
    private var ownsBinding: Bool {
        if let profileID {
            return model.mappings.profile(withID: profileID)?.virtualShuttle?.bindings[selection] != nil
        }
        return model.mappings.virtualShuttle?.bindings[selection] != nil
    }
    private var isOuterZone: Bool { selection.defaultRepeatMilliseconds != nil }
    private var selectionIsLive: Bool {
        guard model.showsVirtualShuttleActivity(for: profileID) else { return false }
        switch selection {
        case .zone(let position):
            return model.virtualShuttlePosition == position
                || (position == 0 && model.virtualShuttleMovement?.destinationPosition == 0)
        case .transition:
            return model.virtualShuttleTransitions.contains(selection)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Mapping").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(selection.mappingTitle)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(selectionIsLive ? Color.accentColor : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                if profileID != nil, !ownsBinding, settings.bindings[selection] != nil {
                    Text("Inherited from All Applications").font(.caption).foregroundStyle(.secondary)
                }
            }

            if case .transition(let from, let to) = selection {
                transitionEditor(from: from, to: to)
            } else if selection == .zone(0), selectedBinding.finiteRepetition(for: selection) == nil {
                Text("Runs once when the shuttle returns to Center.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ActionFields(action: Binding(get: { selectedBinding.action }, set: setAction), control: .clockwise,
                         profiles: model.mappings.profiles, macros: model.mappings.macros ?? [],
                         onShowMacros: onShowMacros, onFinishTextEdit: model.history.finishCoalescing,
                         holdsModifiers: false, allowsModifierHold: isOuterZone)
                .id(selection)

            if isOuterZone && selectedBinding.canRepeat {
                if selectedBinding.action.supportsHold {
                    Toggle("Hold Key Down", isOn: Binding(get: {
                        selectedBinding.heldShortcut(for: selection) != nil
                    }, set: { hold in
                        updateBinding {
                            $0.holdsShortcut = hold ? true : nil
                            $0.repeats = false
                            $0.repeatIntervalMilliseconds = nil
                        }
                    }))
                }
                if selectedBinding.heldShortcut(for: selection) == nil { repetitionFields }
            } else if isOuterZone && selectedBinding.action.kind == .modifierHold {
                Text("Modifier keys stay down while this position is active.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let repetition = selectedBinding.repetitionSummary(for: selection) {
                Text(verbatim: repetition)
                    .font(.caption).foregroundStyle(.secondary)
                Button("Run Once") { updateBinding { $0.eventRepetition = nil } }
                    .controlSize(.small)
            }
            if ownsBinding {
                Divider()
                let inheritsBindings = profileID != nil
                    && model.mappings.profile(withID: profileID)?.virtualShuttle?.inheritsBindings != false
                Button(inheritsBindings ? String(localized: "Use All Applications") : String(localized: "Clear Mapping")) {
                    model.history.finishCoalescing()
                    model.setVirtualShuttleBinding(nil, for: selection, profileID: profileID)
                }
                .controlSize(.small)
            }
        }
    }

    private func transitionEditor(from: Int, to: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            positionPicker("From", position: from, excluding: to) {
                onSelect(.transition(from: $0, to: to))
            }
            positionPicker("To", position: to, excluding: from) {
                onSelect(.transition(from: from, to: $0))
            }
            Button("Swap", systemImage: "arrow.left.arrow.right") {
                onSelect(.transition(from: to, to: from))
            }
            .nativeSettingsButton()
            .help("Reverse the selected transition")

            if abs(to - from) > 1 {
                Text(to == 0 ? String(localized: "Turn to Center in one motion, or return to Center from the start position.")
                             : String(localized: "Turn from the start to the destination without pausing or reversing."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func positionPicker(_ title: LocalizedStringKey, position: Int, excluding other: Int,
                                onSelect: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 7) {
            Text(title)
                .frame(minWidth: 35, alignment: .leading)
                .accessibilityHidden(true)
            Picker(title, selection: Binding(get: { position }, set: onSelect)) {
                ForEach(VirtualShuttleControl.zoneRange.filter { $0 != other }, id: \.self) { value in
                    Text(VirtualShuttleControl.positionTitle(value)).tag(value)
                }
            }
            .nativeSettingsPicker()
            .labelsHidden()
        }
    }

    private var repetitionFields: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle("Repeat while active", isOn: Binding(get: { selectedBinding.repeats }, set: { repeats in
                updateBinding { $0.repeats = repeats }
            }))
            if selectedBinding.repeats {
                NativeSettingsPicker("Repeat interval", selection: Binding(get: {
                    selectedBinding.repeatIntervalMilliseconds == nil ? RepeatRate.zoneRate : .custom
                }, set: { rate in
                    updateBinding { $0.repeatIntervalMilliseconds = rate == .custom ? ButtonRepeatMode.defaultInterval : nil }
                })) {
                    Text("Position Rate").tag(RepeatRate.zoneRate)
                    Text("Custom…").tag(RepeatRate.custom)
                }
                if let interval = selectedBinding.repeatIntervalMilliseconds {
                    let range = ButtonRepeatMode.intervalRange
                    TextField("Interval (ms)", value: Binding(get: { interval }, set: { value in
                        updateBinding { $0.repeatIntervalMilliseconds = min(max(value, range.lowerBound), range.upperBound) }
                    }), format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 145)
                }
            }
        }
    }

    private func setAction(_ action: DialAction) {
        updateBinding { binding in
            binding.action = action
            if !action.supportsHold { binding.holdsShortcut = nil }
            if !binding.canRepeat {
                binding.repeats = false
                binding.repeatIntervalMilliseconds = nil
                binding.eventRepetition = nil
            }
        }
    }

    private func updateBinding(_ update: (inout VirtualShuttleBinding) -> Void) {
        var binding = selectedBinding
        update(&binding)
        model.setVirtualShuttleBinding(binding, for: selection, profileID: profileID)
    }
}
