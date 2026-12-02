import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ShortcutRecorder: ObservableObject {
    @Published private(set) var recording = false
    private var monitor: Any?

    func start(_ capture: @escaping (Shortcut) -> Void) {
        stop()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.stop()
            if Int(event.keyCode) != kVK_Escape || !event.modifierFlags.intersection(Shortcut.supportedModifiers).isEmpty {
                capture(Shortcut(event: event))
            }
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}

enum MappingSelection: Hashable {
    case physical(D100HControl)
    case shuttle(VirtualShuttleControl)

    var physical: D100HControl? { if case .physical(let item) = self { item } else { nil } }
    var shuttle: VirtualShuttleControl? { if case .shuttle(let item) = self { item } else { nil } }
}

struct MappingInspector<Content: View>: View {
    @Binding var selection: MappingSelection
    let showsShuttleControls: Bool
    let mappedShuttleControls: Set<VirtualShuttleControl>
    let shuttleActivation: VirtualShuttleActivationPicker
    let onShowCombinations: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                controlPicker
                shuttleActivation
                Button(action: onShowCombinations) {
                    Label("Combinations…", systemImage: "keyboard")
                }
                .controlSize(.small)
                Divider()
                content()
            }
            .padding(17)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.background.secondary)
    }

    private var controlPicker: some View {
        NativeSettingsPicker("Control", selection: $selection, fallback: .menu) {
            ForEach(ControlGroup.allCases, id: \.self) { group in
                Section(group.title) {
                    ForEach(group.controls, id: \.self) { item in
                        Text(item.displayName).tag(MappingSelection.physical(item))
                    }
                }
            }
            if showsShuttleControls {
                ForEach(VirtualShuttleMappingGroup.groups(mapped: mappedShuttleControls, selection: selection.shuttle)) { group in
                    Section(group.title) {
                        ForEach(group.controls, id: \.self) { item in
                            Text(item.mappingTitle).tag(MappingSelection.shuttle(item))
                        }
                    }
                }
            }
        }
    }
}

struct ActionEditor: View {
    let control: D100HControl
    let inherited: Bool
    let applicationProfile: Bool
    let resetTitle: LocalizedStringKey
    let reset: () -> Void
    let hasExtraTriggers: Bool
    let gestureAction: (ButtonGesture) -> Binding<DialAction>
    let hasGestureOverride: (ButtonGesture) -> Bool
    let resetGesture: (ButtonGesture) -> Void
    let profiles: [DialProfile]
    let macros: [DialMacro]
    let onShowMacros: () -> Void
    let onFinishTextEdit: () -> Void
    @Binding var action: DialAction
    @Binding var options: MappingOptions
    let virtualShuttleTrigger: VirtualShuttleTrigger
    @ViewState private var gesture: ButtonGesture?

    private struct Selection: Hashable {
        let control: D100HControl
        let gesture: ButtonGesture?
    }

    private var selectedGesture: ButtonGesture? { control.supportsHold ? gesture : nil }

    var body: some View {
        let trigger = selectedGesture
        let gestureOverride = trigger.map(hasGestureOverride)
        let showsInherited = gestureOverride.map { applicationProfile && !$0 } ?? inherited
        let reserved = virtualShuttleTrigger.reserves(control)
        VStack(alignment: .leading, spacing: 17) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Mapping")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(control.displayName)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if !reserved && showsInherited {
                    Text("Inherited from All Applications")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if reserved {
                Text(virtualShuttleTrigger == .dialToggle
                     ? String(localized: "Click the dial to enter Virtual Shuttle. Click again to return to Center and exit.")
                     : String(localized: "This control activates Virtual Shuttle for this profile."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                if control.supportsHold { triggerPicker }
                ActionFields(action: trigger.map(gestureAction) ?? $action, control: trigger?.dialControl ?? control,
                             profiles: profiles, macros: macros, onShowMacros: onShowMacros,
                             onFinishTextEdit: onFinishTextEdit, holdsModifiers: trigger == nil && !hasExtraTriggers)
                    .id(Selection(control: control, gesture: trigger))
                if trigger == nil {
                    MappingOptionsFields(control: control, action: action, options: $options, onFinishTextEdit: onFinishTextEdit,
                                         allowsRepetition: !hasExtraTriggers)
                        .id(control)
                    if hasExtraTriggers {
                        Text("With another trigger assigned, Press sends a single action after you release this button.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()
                Button(resetTitle) {
                    onFinishTextEdit()
                    if let trigger { resetGesture(trigger) } else { reset() }
                }
                .controlSize(.small)
                .disabled(gestureOverride.map { !$0 } ?? inherited)
            }
        }
        .onChange(of: control) { gesture = nil }
        .onChange(of: gesture) { onFinishTextEdit() }
    }

    private var triggerPicker: some View {
        NativeSettingsPicker("Trigger", selection: $gesture, fallback: .menu) {
            Text("Press").tag(Optional<ButtonGesture>.none)
            ForEach(ButtonGesture.allCases, id: \.self) { gesture in
                Text(gesture.title).tag(Optional(gesture))
            }
        }
    }

}

struct ActionFields: View {
    @Binding var action: DialAction
    let control: D100HControl?
    let profiles: [DialProfile]
    let macros: [DialMacro]
    var onShowMacros: (() -> Void)? = nil
    var onFinishTextEdit: () -> Void = {}
    var holdsModifiers = true
    var allowsModifierHold = true

    @StateObject private var recorder = ShortcutRecorder()
    @ViewState private var selectingApp = false
    @ViewState private var appError = false
    @FocusState private var editingWebsite: Bool

    private var availableActions: [ActionKind] {
        ActionKind.allCases.filter { kind in
            guard kind != .media else { return false }
            guard allowsModifierHold || kind != .modifierHold || action.kind == .modifierHold else { return false }
            guard let control else { return MacroStep.accepts(kind) }
            return kind != .smoothScroll || control.isRotation
        }
    }

    private var selectedKind: ActionKind { action.kind == .media ? .system : action.kind }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NativeSettingsPicker("Action", selection: Binding(get: { selectedKind }, set: chooseKind)) {
                ForEach(availableActions, id: \.self) { kind in
                    Text(control == nil && kind == .none ? String(localized: "Wait") : kind.title).tag(kind)
                }
            }
            .help("Choose which action to send")

            actionOptions
        }
        .onChange(of: action.kind) { recorder.stop() }
        .onDisappear { recorder.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in recorder.stop() }
        .fileImporter(isPresented: $selectingApp, allowedContentTypes: [.applicationBundle]) { result in
            guard case .success(let url) = result, let target = ApplicationTarget(url: url) else {
                appError = true
                return
            }
            action = .openApp(target)
        }
        .alert("This application could not be opened.", isPresented: $appError) {
            Button("OK", role: .cancel) {}
        }
    }

    private func chooseKind(_ kind: ActionKind) {
        guard selectedKind != kind else { return }
        recorder.stop()
        onFinishTextEdit()
        switch (action, kind) {
        case (.scroll(let direction, _, let modifiers), .smoothScroll):
            action = .smoothScroll(direction, pixels: 48, modifiers: modifiers)
        case (.smoothScroll(let direction, _, let modifiers), .scroll):
            action = .scroll(direction, lines: 1, modifiers: modifiers)
        default: action = kind.initialAction
        }
    }

    @ViewBuilder
    private var actionOptions: some View {
        switch action {
        case .none:
            EmptyView()
        case .shortcut, .shortcutDraft:
            ShortcutFields(action: $action, recorder: recorder)
        case .scroll(let direction, let lines, let modifiers):
            NativeSettingsPicker("Direction", selection: Binding(
                get: { direction },
                set: { action = .scroll($0, lines: lines, modifiers: modifiers) }
            )) {
                ForEach(ScrollDirection.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Stepper(value: Binding(
                get: { lines },
                set: { action = .scroll(direction, lines: $0, modifiers: modifiers) }
            ), in: 1...200) {
                Text("\(lines) lines per step")
            }
            ModifierFields(modifiers: Binding(
                get: { modifiers ?? [] },
                set: { action = .scroll(direction, lines: lines, modifiers: $0.actionValue) }
            ))
        case .mouse(let click, let modifiers):
            NativeSettingsPicker("Click", selection: Binding(
                get: { click },
                set: { action = .mouse($0, modifiers: modifiers) }
            )) {
                ForEach(MouseClick.allCases.filter { control != nil || !$0.isLock }, id: \.self) {
                    Text($0.title).tag($0)
                }
            }
            ModifierFields(modifiers: Binding(
                get: { modifiers ?? [] },
                set: { action = .mouse(click, modifiers: $0.actionValue) }
            ))
        case .text:
            TypedTextField(action: $action, onFinishTextEdit: onFinishTextEdit)
        case .openApp(let target):
            if let target {
                Label(target.name, systemImage: "app")
                    .lineLimit(2)
                    .help(target.path)
            }
            Button("Choose Application…") { selectingApp = true }
        case .openWebsite(let address):
            TextField("Website URL", text: Binding(get: { address }, set: { action = .openWebsite($0) }),
                      prompt: Text(verbatim: "https://example.com"))
                .focused($editingWebsite)
                .onChange(of: editingWebsite) { _, focused in
                    if !focused { onFinishTextEdit() }
                }
                .onDisappear(perform: onFinishTextEdit)
            if !address.isEmpty && DialAction.websiteURL(from: address) == nil {
                Text("Enter an HTTP or HTTPS URL.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .macro(let id):
            NativeSettingsPicker("Macro", selection: Binding(get: { id }, set: { action = .macro($0) })) {
                Text("Choose a Macro").tag(nil as String?)
                ForEach(macros) { Text($0.name).tag(Optional($0.id)) }
                if let id, !macros.contains(where: { $0.id == id }) {
                    Text("Missing Macro").tag(Optional(id))
                }
            }
            if let macro = macros.first(where: { $0.id == id }), macro.groups.count > 1 {
                Text("Each activation runs the next group.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let onShowMacros {
                Button("Manage Macros…", action: onShowMacros)
            }
        case .smoothScroll, .modifierHold, .system, .media, .switchProfile:
            AdditionalActionFields(action: $action, profiles: profiles, control: control, holdsModifiers: holdsModifiers)
        }
    }
}

private struct ShortcutFields: View {
    @Binding var action: DialAction
    @ObservedObject var recorder: ShortcutRecorder

    private var shortcut: Shortcut? {
        if case .shortcut(let shortcut) = action { return shortcut }
        return nil
    }

    private var modifiers: KeyboardModifiers {
        switch action {
        case .shortcut(let shortcut): KeyboardModifiers(rawValue: shortcut.modifiers)
        case .shortcutDraft(let modifiers): modifiers
        default: []
        }
    }

    private var recordingTitle: String {
        recorder.recording ? String(localized: "Cancel Recording") : String(localized: "Record Shortcut")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Shortcut").font(.callout)
            ModifierButtons(modifiers: Binding(
                get: { modifiers },
                set: { value in
                    recorder.stop()
                    if var updated = shortcut {
                        updated.modifiers = value.rawValue
                        action = .shortcut(updated)
                    } else {
                        action = .shortcutDraft(value)
                    }
                }
            ))
            HStack(spacing: 6) {
                Button {
                    if recorder.recording {
                        recorder.stop()
                    } else {
                        recorder.start { action = .shortcut($0) }
                    }
                } label: {
                    Label(recorder.recording ? recordingTitle : shortcut?.displayKeyLabel ?? String(localized: "Record Shortcut…"),
                          systemImage: "record.circle")
                        .frame(maxWidth: .infinity)
                }
                .accessibilityLabel(recordingTitle)
                .accessibilityValue(shortcut?.label ?? String(localized: "No Key"))
                .help(recordingTitle)

                Menu {
                    Button("No Key") {
                        recorder.stop()
                        action = .shortcutDraft(modifiers)
                    }
                    Section("Special Keys") {
                        ForEach(Shortcut.specialKeys, id: \.code) { key in
                            Button(Shortcut.displayName(forSpecialKeyCode: key.code)) { selectKey(key.code, label: key.label) }
                        }
                    }
                    Section("Function Keys") {
                        ForEach(Shortcut.functionKeys, id: \.code) { key in
                            Button(key.label) { selectKey(key.code, label: key.label) }
                        }
                    }
                } label: {
                    Image(systemName: "keyboard")
                }
                .nativeSettingsMenu(compact: true)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Choose Special Key")
                .help("Choose Special Key")
            }
            if recorder.recording {
                Text("Press a key or shortcut. Escape cancels.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
        }
    }

    private func selectKey(_ code: Int, label: String) {
        recorder.stop()
        action = .shortcut(Shortcut(keyCode: UInt16(code), modifiers: modifiers.rawValue, keyName: label))
    }
}

private struct TypedTextField: View {
    @Binding var action: DialAction
    let onFinishTextEdit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Text").font(.callout)
            TextEditor(text: Binding(
                get: {
                    if case .text(let text) = action { return text }
                    return ""
                },
                set: { action = .text(String($0.prefix(1024))) }
            ))
            .font(.body)
            .frame(minHeight: 68)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.quaternary))
            .accessibilityLabel("Text to type")
            .focused($focused)
            .onChange(of: focused) { _, focused in
                if !focused { onFinishTextEdit() }
            }
            .onDisappear(perform: onFinishTextEdit)
        }
    }
}
