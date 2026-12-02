import SwiftUI

struct MacroEditor: View {
    let profiles: [DialProfile]
    let onSave: ([DialMacro]) -> Void

    @Environment(\.dismiss) private var dismiss
    @ViewState private var macros: [DialMacro]
    @ViewState private var selectedID: String?
    @ViewState private var groupIndex = 0
    @ViewState private var stepIndex: Int?

    init(macros: [DialMacro], profiles: [DialProfile], onSave: @escaping ([DialMacro]) -> Void) {
        self.profiles = profiles
        self.onSave = onSave
        _macros = ViewState(wrappedValue: macros.map { macro in
            var macro = macro
            if macro.groups.isEmpty { macro.groups = [[]] }
            return macro
        })
        _selectedID = ViewState(wrappedValue: macros.first?.id)
    }

    #if DOCUMENTATION_SCREENSHOTS
    init(documentationMacros macros: [DialMacro], selectedStep: Int) {
        self.init(macros: macros, profiles: [], onSave: { _ in })
        _stepIndex = ViewState(wrappedValue: selectedStep)
    }
    #endif

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 195)

                Divider()

                if let selectedID, let index = macros.firstIndex(where: { $0.id == selectedID }) {
                    details(for: macros[index])
                } else {
                    ContentUnavailableView("No Macro Selected", systemImage: "list.bullet.rectangle",
                                           description: Text("Add a macro to assign it to a control."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Done") {
                    onSave(macros.map { macro in
                        var macro = macro
                        let name = macro.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        macro.name = name.isEmpty ? String(localized: "Untitled Macro") : name
                        return macro
                    })
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .nativeSettingsButton(prominent: true, fallback: .automatic)
            }
            .padding(12)
        }
        .frame(width: 805, height: 530)
        .nativeSettingsButton(fallback: .automatic)
        .onChange(of: selectedID) { selectGroup(0) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Macros")
                .font(.headline)
                .padding([.top, .horizontal], 14)
                .padding(.bottom, 5)
            List(macros, selection: $selectedID) { macro in
                Text(macro.name.isEmpty ? String(localized: "Untitled Macro") : macro.name)
                    .lineLimit(1)
                    .tag(macro.id)
            }
            .listStyle(.sidebar)
            .accessibilityLabel("Macros")
            Divider()
            HStack(spacing: 8) {
                Button(action: addMacro) { macroListIcon(adding: true) }
                    .help("Add macro")
                    .accessibilityLabel("Add macro")
                Button(action: removeMacro) { macroListIcon(adding: false) }
                    .help("Remove selected macro")
                    .accessibilityLabel("Remove selected macro")
                    .disabled(selectedID == nil)
                Spacer()
            }
            .padding(10)
        }
        .background(.regularMaterial)
    }

    private func details(for macro: DialMacro) -> some View {
        let name = Binding(
            get: { macros.first(where: { $0.id == macro.id })?.name ?? macro.name },
            set: { name in
                if let index = macros.firstIndex(where: { $0.id == macro.id }) {
                    macros[index].name = name
                }
            }
        )
        return VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Name") {
                TextField("Macro name", text: name).labelsHidden()
            }

            HStack(spacing: 8) {
                NativeSettingsPicker("Group", selection: Binding(get: { groupIndex }, set: selectGroup)) {
                    ForEach(macro.groups.indices, id: \.self) { index in
                        Text("Group \(index + 1)").tag(index)
                    }
                }
                Button("Add Group") {
                    if let index = macros.firstIndex(where: { $0.id == macro.id }) {
                        macros[index].groups.append([])
                        selectGroup(macros[index].groups.count - 1)
                    }
                }
                Button("Remove Group") {
                    if let index = macros.firstIndex(where: { $0.id == macro.id }),
                       macros[index].groups.count > 1,
                       macros[index].groups.indices.contains(groupIndex) {
                        macros[index].groups.remove(at: groupIndex)
                        selectGroup(min(groupIndex, macros[index].groups.count - 1))
                    }
                }
                .disabled(macro.groups.count <= 1)
            }
            if macro.groups.count > 1 {
                Text("Each activation runs the next group.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if macro.groups.indices.contains(groupIndex) {
                let currentGroup = groupIndex
                let steps = Binding<[MacroStep]>(
                    get: {
                        guard let current = macros.first(where: { $0.id == macro.id }),
                              current.groups.indices.contains(currentGroup) else { return [] }
                        return current.groups[currentGroup]
                    },
                    set: {
                        guard let index = macros.firstIndex(where: { $0.id == macro.id }),
                              macros[index].groups.indices.contains(currentGroup) else { return }
                        macros[index].groups[currentGroup] = $0
                    }
                )
                groupEditor(steps)
                    .id(GroupSelection(macroID: macro.id, index: currentGroup))
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private struct GroupSelection: Hashable {
        let macroID: String
        let index: Int
    }

    private func groupEditor(_ steps: Binding<[MacroStep]>) -> some View {
        let count = steps.wrappedValue.count
        return HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                List(selection: $stepIndex) {
                    ForEach(steps.wrappedValue.indices, id: \.self) { index in
                        let step = steps.wrappedValue[index]
                        VStack(alignment: .leading, spacing: 3) {
                            Text(step.action.kind == .none ? String(localized: "Wait") : step.action.summary)
                                .lineLimit(1)
                            if step.delay > 0 || step.repetitions > 1 {
                                Text(timingSummary(for: step))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .tag(index)
                    }
                }
                .listStyle(.inset)
                .accessibilityLabel("Group steps")
                HStack(spacing: 7) {
                    Button("Add Step") {
                        steps.wrappedValue.append(MacroStep())
                        stepIndex = steps.wrappedValue.count - 1
                    }
                    Button {
                        guard let stepIndex, steps.wrappedValue.indices.contains(stepIndex) else { return }
                        steps.wrappedValue.remove(at: stepIndex)
                        self.stepIndex = steps.wrappedValue.isEmpty ? nil : min(stepIndex, steps.wrappedValue.count - 1)
                    } label: { macroListIcon(adding: false) }
                        .help("Remove selected step")
                        .accessibilityLabel("Remove selected step")
                        .disabled(stepIndex == nil)
                    Button { moveStep(-1, in: steps) } label: { Image(systemName: "arrow.up") }
                        .help("Move selected step up")
                        .accessibilityLabel("Move selected step up")
                        .disabled((stepIndex ?? 0) <= 0)
                    Button { moveStep(1, in: steps) } label: { Image(systemName: "arrow.down") }
                        .help("Move selected step down")
                        .accessibilityLabel("Move selected step down")
                        .disabled((stepIndex ?? count) >= count - 1)
                }
            }
            .frame(width: 216)

            Divider()

            if let stepIndex, steps.wrappedValue.indices.contains(stepIndex) {
                let initial = steps.wrappedValue[stepIndex]
                let step = Binding(
                    get: { steps.wrappedValue.indices.contains(stepIndex) ? steps.wrappedValue[stepIndex] : initial },
                    set: { if steps.wrappedValue.indices.contains(stepIndex) { steps.wrappedValue[stepIndex] = $0 } }
                )
                stepEditor(step)
                    .id(stepIndex)
            } else {
                ContentUnavailableView("No Step Selected", systemImage: "list.number")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func stepEditor(_ step: Binding<MacroStep>) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ActionFields(action: step.action, control: nil, profiles: profiles, macros: [])
                Divider()
                delayField("Delay before step (ms)", milliseconds: step.delayMilliseconds)
                if step.wrappedValue.action.supportsInterval {
                    let repetition = Binding(
                        get: { step.wrappedValue.repetitions },
                        set: { step.repeatCount.wrappedValue = $0 }
                    )
                    Stepper(value: repetition, in: MacroStep.repetitionRange) {
                        Text("Repeat count: \(step.wrappedValue.repetitions)")
                    }
                    if step.wrappedValue.repetitions > 1 {
                        delayField("Delay between repeats (ms)", milliseconds: step.repeatIntervalMilliseconds)
                    }
                }
            }
            .padding(3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func timingSummary(for step: MacroStep) -> String {
        var details: [String] = []
        if step.delay > 0 { details.append(String(localized: "\(step.delay) ms delay")) }
        if step.repetitions > 1 { details.append(String(localized: "\(step.repetitions) repetitions")) }
        return details.joined(separator: " · ")
    }

    private func delayField(_ title: LocalizedStringKey, milliseconds: Binding<Int>) -> some View {
        let bounded = Binding(get: { milliseconds.wrappedValue }, set: {
            milliseconds.wrappedValue = min(max($0, MacroStep.delayRange.lowerBound), MacroStep.delayRange.upperBound)
        })
        return LabeledContent(title) {
            TextField(title, value: bounded, format: .number.grouping(.never))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 72)
        }
    }

    private func macroListIcon(adding: Bool) -> some View {
        ZStack {
            Capsule().frame(width: 11, height: 1.5)
            if adding {
                Capsule().frame(width: 1.5, height: 11)
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }

    private func addMacro() {
        let macro = DialMacro(name: String(localized: "Untitled Macro"))
        macros.append(macro)
        selectedID = macro.id
    }

    private func removeMacro() {
        guard let selectedID, let index = macros.firstIndex(where: { $0.id == selectedID }) else { return }
        macros.remove(at: index)
        self.selectedID = macros.isEmpty ? nil : macros[min(index, macros.count - 1)].id
    }

    private func selectGroup(_ index: Int) {
        groupIndex = index
        stepIndex = nil
    }

    private func moveStep(_ offset: Int, in steps: Binding<[MacroStep]>) {
        guard let stepIndex, steps.wrappedValue.indices.contains(stepIndex),
              steps.wrappedValue.indices.contains(stepIndex + offset) else { return }
        steps.wrappedValue.swapAt(stepIndex, stepIndex + offset)
        self.stepIndex = stepIndex + offset
    }
}
