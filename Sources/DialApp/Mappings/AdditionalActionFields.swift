import SwiftUI

struct AdditionalActionFields: View {
    @Binding var action: DialAction
    let profiles: [DialProfile]
    let control: D100HControl?
    var holdsModifiers = true

    var body: some View {
        switch action {
        case .smoothScroll(let direction, let pixels, let modifiers):
            NativeSettingsPicker("Direction", selection: Binding(
                get: { direction }, set: { action = .smoothScroll($0, pixels: pixels, modifiers: modifiers) }
            )) {
                ForEach(ScrollDirection.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Stepper(value: Binding(
                get: { pixels }, set: { action = .smoothScroll(direction, pixels: $0, modifiers: modifiers) }
            ), in: DetentScrollMotion.pixelsPerStepRange, step: 4) {
                Text("\(pixels) pixels per step")
            }
            ModifierFields(modifiers: Binding(
                get: { modifiers ?? [] },
                set: { action = .smoothScroll(direction, pixels: pixels, modifiers: $0.actionValue) }
            ))
        case .modifierHold(let modifiers):
            ModifierFields(modifiers: Binding(get: { modifiers }, set: { action = .modifierHold($0) }))
            if holdsModifiers, control?.supportsHold == true {
                Text("The modifier keys stay down until you release this button.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .system, .media:
            SystemControlFields(action: $action)
        case .switchProfile(let target):
            NativeSettingsPicker("Profile", selection: Binding(get: { target }, set: { action = .switchProfile($0) })) {
                Section("Current App") {
                    ForEach([ProfileSwitchTarget.nextForApp, .previousForApp, .automatic], id: \.self) { setting in
                        Text(setting.title(in: profiles)).tag(setting)
                    }
                }
                Section("Current App and Manual Profiles") {
                    ForEach([ProfileSwitchTarget.next, .previous], id: \.self) { setting in
                        Text(setting.title(in: profiles)).tag(setting)
                    }
                }
                if !profiles.isEmpty {
                    Section("Named Profiles") {
                        ForEach(profiles) { profile in
                            Text(profile.name).tag(ProfileSwitchTarget.profile(profile.id))
                        }
                    }
                }
                if case .profile(let id) = target, !profiles.contains(where: { $0.id == id }) {
                    Text("Missing Profile").tag(target)
                }
            }
        default:
            EmptyView()
        }
    }
}

private struct SystemControlFields: View {
    enum Selection: Hashable {
        case command(SystemCommand)
        case media(MediaKey)
    }

    @Binding var action: DialAction

    private var selection: Binding<Selection> {
        Binding(
            get: {
                switch action {
                case .system(let command): .command(command)
                case .media(let key): .media(key)
                default: .media(.playPause)
                }
            },
            set: {
                switch $0 {
                case .command(let command): action = .system(command)
                case .media(let key): action = .media(key)
                }
            }
        )
    }

    var body: some View {
        NativeSettingsPicker("Control", selection: selection, fallback: .menu) {
            ForEach(SystemCommand.Category.allCases, id: \.self) { category in
                Section(category.title) {
                    ForEach(MediaKey.allCases.filter { $0.category == category }, id: \.self) { key in
                        Text(key.title).tag(Selection.media(key))
                    }
                    ForEach(SystemCommand.allCases.filter { $0.category == category }, id: \.self) { command in
                        Text(command.title).tag(Selection.command(command))
                    }
                }
            }
        }
        if action == .system(.energyMode) {
            Text("Opens macOS settings where you can choose an energy mode.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ModifierFields: View {
    @Binding var modifiers: KeyboardModifiers

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(KeyboardModifiers.choices, id: \.flag.rawValue) { choice in
                Toggle(choice.title, isOn: Binding(
                    get: { modifiers.contains(choice.flag) },
                    set: { if $0 { modifiers.insert(choice.flag) } else { modifiers.remove(choice.flag) } }
                ))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Modifier Keys")
    }
}

struct ModifierButtons: View {
    @Binding var modifiers: KeyboardModifiers

    var body: some View {
        HStack(spacing: 6) {
            ForEach(KeyboardModifiers.choices, id: \.flag.rawValue) { choice in
                Toggle(isOn: Binding(
                    get: { modifiers.contains(choice.flag) },
                    set: { if $0 { modifiers.insert(choice.flag) } else { modifiers.remove(choice.flag) } }
                )) {
                    Text(choice.symbol).frame(minWidth: 12)
                }
                .toggleStyle(.button)
                .nativeSettingsButton(fallback: .automatic)
                .help(choice.title)
                .accessibilityLabel(choice.title)
            }
        }
    }
}

struct MappingOptionsFields: View {
    let control: D100HControl
    let action: DialAction
    @Binding var options: MappingOptions
    let onFinishTextEdit: () -> Void
    var allowsRepetition = true
    @FocusState private var descriptionFocused: Bool

    private enum Repetition: Hashable {
        case once, hold, rate(Int), seconds(Int), custom
    }

    private static let repeatRates = [60, 45, 30, 15, 10, 5, 2]
    private static let repeatSeconds = 1...4

    var body: some View {
        if allowsRepetition && control.supportsHold && (action.supportsHold || action.supportsInterval) {
            NativeSettingsPicker("Repetition", selection: Binding(get: { repetition }, set: setRepetition), fallback: .menu) {
                Text("Once Only").tag(Repetition.once)
                if action.supportsHold { Text("Hold Key Down").tag(Repetition.hold) }
                if action.supportsInterval {
                    Section("Repeats per Second") {
                        ForEach(Self.repeatRates, id: \.self) { rate in
                            Text("\(rate) per second").tag(Repetition.rate(rate))
                        }
                    }
                    Section("Slower Repeats") {
                        ForEach(Self.repeatSeconds, id: \.self) { seconds in
                            Text(seconds == 1 ? String(localized: "Every second") : String(localized: "Every \(seconds) seconds"))
                                .tag(Repetition.seconds(seconds))
                        }
                    }
                    Text("Custom Interval…").tag(Repetition.custom)
                }
            }
            if repetition == .custom, case .interval(let milliseconds) = options.repeatMode {
                LabeledContent("Interval (ms)") {
                    TextField("Interval (ms)", value: Binding(
                        get: { milliseconds }, set: { options.repeatMode = .interval(milliseconds: clampedInterval($0)) }
                    ), format: .number.grouping(.never))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 64)
                    .help("Custom interval from 17 to 10,000 milliseconds")
                }
            }
        }
        TextField("Description", text: Binding(
            get: { options.note }, set: { options.note = String($0.prefix(256)) }
        ), prompt: Text("Description (optional)"))
        .textFieldStyle(.roundedBorder)
        .focused($descriptionFocused)
        .onChange(of: descriptionFocused) { _, focused in
            if !focused { onFinishTextEdit() }
        }
        .onSubmit(onFinishTextEdit)
        .onDisappear(perform: onFinishTextEdit)
    }

    private var repetition: Repetition {
        switch options.repeatMode {
        case .once: return .once
        case .hold: return action.supportsHold ? .hold : .once
        case .interval(let milliseconds):
            guard action.supportsInterval else { return .once }
            if let rate = Self.repeatRates.first(where: { Self.interval(forRate: $0) == milliseconds }) {
                return .rate(rate)
            }
            if milliseconds % 1_000 == 0, Self.repeatSeconds.contains(milliseconds / 1_000) {
                return .seconds(milliseconds / 1_000)
            }
            return .custom
        }
    }

    private func setRepetition(_ value: Repetition) {
        guard repetition != value else { return }
        switch value {
        case .once: options.repeatMode = .once
        case .hold: options.repeatMode = .hold
        case .rate(let rate): options.repeatMode = .interval(milliseconds: Self.interval(forRate: rate))
        case .seconds(let seconds): options.repeatMode = .interval(milliseconds: seconds * 1_000)
        case .custom: options.repeatMode = .interval(milliseconds: ButtonRepeatMode.defaultInterval)
        }
    }

    private static func interval(forRate rate: Int) -> Int {
        Int((1_000.0 / Double(rate)).rounded())
    }

    private func clampedInterval(_ interval: Int) -> Int {
        let range = ButtonRepeatMode.intervalRange
        return min(max(interval, range.lowerBound), range.upperBound)
    }
}
