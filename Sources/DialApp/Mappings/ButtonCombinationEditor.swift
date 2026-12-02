import SwiftUI

struct ButtonCombinationEditor: View {
    @ObservedObject var model: DialModel
    let profileID: String?

    @Environment(\.dismiss) private var dismiss
    @ViewState private var selection = ButtonCombination(buttons: [])
    @ViewState private var isRecording = false
    @ViewState private var recordingError = false
    @ViewState private var showsMacros = false

    private var profile: DialProfile? { model.mappings.profile(withID: profileID) }
    private var combinations: [ButtonCombination: DialAction] { model.mappings.effectiveCombinations(profileID: profileID) }
    private var localCombinations: [ButtonCombination: DialAction]? {
        profileID == nil ? model.mappings.fallbackCombinations : profile?.combinations
    }
    private var shuttleTrigger: VirtualShuttleTrigger { model.mappings.effectiveVirtualShuttle(profileID: profileID).trigger }
    private var canRecord: Bool { !model.preview && model.status.connection == .connected }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Combinations").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(profile?.name ?? DialMappings.defaultProfileDisplayName).foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 14) {
                savedCombinations.frame(width: 220)
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    controls
                    Divider()
                    if selection.isValid {
                        actionEditor(for: selection)
                            .disabled(isRecording)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 372)

            HStack {
                if localCombinations?[selection] != nil {
                    Button(hasFallback(selection) ? String(localized: "Use All Applications") : String(localized: "Remove Combination")) {
                        model.setCombinationAction(nil, for: selection, profileID: profileID)
                    }
                    .disabled(isRecording)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .nativeSettingsButton(prominent: true, fallback: .automatic)
            }
        }
        .padding(20)
        .frame(width: 720)
        .nativeSettingsButton(fallback: .automatic)
        .onChange(of: selection) { model.history.finishCoalescing() }
        .onChange(of: canRecord) { _, connected in
            if !connected { stopRecording() }
        }
        .onChange(of: model.capturedCombination) { _, combination in
            guard isRecording, let combination, combination.isValid else { return }
            stopRecording()
            selection = combination
        }
        .onDisappear {
            stopRecording()
            model.history.finishCoalescing()
        }
        .sheet(isPresented: $showsMacros) {
            MacroEditor(macros: model.mappings.macros ?? [], profiles: model.mappings.profiles, onSave: model.setMacros)
        }
    }

    private var savedCombinations: some View {
        let saved = combinations
        let sorted = saved.keys.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Saved Combinations").font(.headline)
            Group {
                if sorted.isEmpty {
                    Text("No combinations yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(10)
                } else {
                    List(sorted, id: \.self, selection: Binding<ButtonCombination?>(
                        get: { saved[selection] == nil ? nil : selection },
                        set: { if let combination = $0 { selection = combination } }
                    )) { combination in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(combination.title).font(.callout.weight(.medium)).lineLimit(2)
                            Text(details(for: combination, action: saved[combination] ?? .none))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        .padding(.vertical, 3)
                        .tag(combination)
                        .help(combination.title)
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("Saved combinations")
                }
            }
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 7))
            Button {
                selection = ButtonCombination(buttons: [])
            } label: {
                Label("New Combination", systemImage: "plus")
            }
            .disabled(selection.buttons.isEmpty && selection.dial == nil)
        }
        .disabled(isRecording)
    }

    private var controls: some View {
        HStack(alignment: .top, spacing: 11) {
            DeviceDiagram(selection: selection.dial, active: [], compact: true,
                          selectedButtons: selection.buttons, select: toggle)
                .frame(width: 179)
                .disabled(isRecording)

            VStack(alignment: .leading, spacing: 8) {
                Button(isRecording ? String(localized: "Cancel Recording") : String(localized: "Record Combination…"),
                       systemImage: "record.circle") {
                    if isRecording {
                        stopRecording()
                    } else {
                        model.history.finishCoalescing()
                        isRecording = model.beginCombinationCapture()
                        recordingError = !isRecording
                    }
                }
                .disabled(!canRecord)
                .help(canRecord ? String(localized: "Record a combination from the D100H") : String(localized: "Connect a D100H to record"))

                if isRecording {
                    Text("Hold the buttons, then use the dial or release a button to finish.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    if recordingError {
                        Text("Recording couldn’t start. Select controls on the diagram.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Text(selection.isValid ? selection.title : String(localized: "Select at least two buttons, or a button and a dial input."))
                        .font(selection.isValid ? .headline : .callout)
                        .foregroundStyle(selection.isValid ? .primary : .secondary)
                    if selection.isValid && shuttleTrigger.reserves(selection) {
                        Text("Virtual Shuttle reserves one of these controls in this profile.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func actionEditor(for combination: ButtonCombination) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                if profileID != nil, localCombinations?[combination] == nil, combinations[combination] != nil {
                    Text("Inherited from All Applications").font(.caption).foregroundStyle(.secondary)
                }
                ActionFields(action: Binding(
                    get: { model.mappings.effectiveCombinations(profileID: profileID)[combination] ?? .none },
                    set: { model.setCombinationAction($0, for: combination, profileID: profileID) }
                ), control: combination.dial ?? combination.buttons.first,
                   profiles: model.mappings.profiles, macros: model.mappings.macros ?? [],
                   onShowMacros: { showsMacros = true }, onFinishTextEdit: model.history.finishCoalescing,
                   holdsModifiers: false)
            }
            .id(combination)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 3)
        }
    }

    private func hasFallback(_ combination: ButtonCombination) -> Bool {
        profileID != nil && profile?.inheritsCombinations != false && model.mappings.fallbackCombinations?[combination] != nil
    }

    private func details(for combination: ButtonCombination, action: DialAction) -> String {
        if action == .none { return String(localized: "Disabled") }
        if shuttleTrigger.reserves(combination) { return String(localized: "Reserved by Virtual Shuttle") }
        return model.mappings.actionTitle(for: action)
    }

    private func toggle(_ control: D100HControl) {
        if control.supportsHold {
            var buttons = selection.buttons
            if buttons.remove(control) == nil { buttons.insert(control) }
            selection = ButtonCombination(buttons: buttons, dial: selection.dial)
        } else {
            selection = ButtonCombination(buttons: selection.buttons, dial: selection.dial == control ? nil : control)
        }
    }

    private func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        model.endCombinationCapture()
    }
}

#if DOCUMENTATION_SCREENSHOTS
extension ButtonCombinationEditor {
    init(documentationModel model: DialModel, profileID: String, combination: ButtonCombination) {
        self.init(model: model, profileID: profileID)
        _selection = ViewState(wrappedValue: combination)
    }
}
#endif
