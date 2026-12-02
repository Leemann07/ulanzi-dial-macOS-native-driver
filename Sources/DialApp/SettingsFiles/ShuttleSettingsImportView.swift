import SwiftUI

struct ShuttleSettingsImportView: View {
    let backup: ShuttleSettingsBackup
    let filename: String
    let defaultShuttleTrigger: VirtualShuttleTrigger
    let onBack: () -> Void
    let onImport: (ShuttleSettingsImport) -> Void

    @ViewState private var model: ShuttleSettingsBackup.Model
    @ViewState private var selected: Set<String>
    @ViewState private var includeDefaults = true
    @ViewState private var sides = ShuttleSettingsImport.XpressSides()
    @ViewState private var ringMapping: ShuttleSettingsImport.RingMapping = .defaultSelection
    @ViewState private var expanded: Set<String> = []
    @ViewState private var focus: ShuttleImportFocus?

    init(backup: ShuttleSettingsBackup, filename: String, initialModel: ShuttleSettingsBackup.Model,
         defaultShuttleTrigger: VirtualShuttleTrigger = .off,
         onBack: @escaping () -> Void, onImport: @escaping (ShuttleSettingsImport) -> Void) {
        self.backup = backup
        self.filename = filename
        self.defaultShuttleTrigger = defaultShuttleTrigger
        self.onBack = onBack
        self.onImport = onImport
        let initial = Set(backup.profiles.filter { $0.devices[initialModel] != nil }.map(\.id))
        _model = ViewState(wrappedValue: initialModel)
        _selected = ViewState(wrappedValue: initial)
    }

    #if DOCUMENTATION_SCREENSHOTS
    init(documentationBackup backup: ShuttleSettingsBackup, filename: String,
         model: ShuttleSettingsBackup.Model, focus: ShuttleImportFocus) {
        self.init(backup: backup, filename: filename, initialModel: model, onBack: {}, onImport: { _ in })
        _expanded = ViewState(wrappedValue: [focus.profileID ?? ""])
        _focus = ViewState(wrappedValue: focus)
    }
    #endif

    private var profiles: [ShuttleSettingsBackup.Profile] {
        backup.profiles.filter { $0.devices[model] != nil }
    }

    var body: some View {
        let plan = ShuttleSettingsImport(backup: backup, model: model, selectedProfileIDs: selected,
                                         includeDefaults: includeDefaults, xpressSides: sides, ringMapping: ringMapping,
                                         defaultShuttleTrigger: defaultShuttleTrigger)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Import Shuttle Settings").font(.headline)
                Text(verbatim: filename).foregroundStyle(.secondary).lineLimit(1)
            }
            NativeSettingsPicker("Shuttle Model", selection: $model) {
                ForEach(backup.models) { item in Text(verbatim: item.name).tag(item) }
            }
            .fixedSize()
            ringMappingPicker
            if model == .express { sideChoices }
            ScrollViewReader { scroll in
                diagramReview(plan) { id in scroll.scrollTo(id, anchor: .top) }
                profileReview(plan)
            }
            if profiles.count > 4 { selectionButtons }
            if plan.hasImportableSettings {
                let profiles = String(localized: "\(plan.mappings.profiles.count) profiles")
                let macros = String(localized: "\(plan.mappings.macros?.count ?? 0) macros")
                Text(plan.includesFallback
                     ? String(localized: "\(profiles), \(macros), and All Applications mappings to import")
                     : String(localized: "\(profiles) and \(macros) to import"))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text("No mappings are ready to import.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Back", action: onBack).keyboardShortcut(.cancelAction)
                Spacer()
                Button(plan.includesFallback ? String(localized: "Import Settings") : String(localized: "Import Profiles")) {
                    onImport(plan)
                }
                    .keyboardShortcut(.defaultAction)
                    .nativeSettingsButton(prominent: true, fallback: .automatic)
                    .disabled(!plan.hasImportableSettings)
            }
        }
        .onChange(of: model) {
            selected = Set(profiles.map(\.id))
            expanded.removeAll()
            focus = nil
        }
        .onChange(of: sides.left) { focusSideButton(1, in: plan.previews) }
        .onChange(of: sides.right) { focusSideButton(5, in: plan.previews) }
    }

    private var ringMappingPicker: some View {
        NativeSettingsPicker("Shuttle Ring", selection: $ringMapping) {
            Text("Press and Turn Actions").tag(ShuttleSettingsImport.RingMapping.pressAndTurn)
            Text("Virtual Shuttle · Driver Default (\(defaultShuttleTrigger.title))")
                .tag(ShuttleSettingsImport.RingMapping.virtualShuttle(nil))
            ForEach(VirtualShuttleTrigger.allCases.filter { $0 != .off }, id: \.self) { trigger in
                Text("Virtual Shuttle · \(trigger.title)").tag(ShuttleSettingsImport.RingMapping.virtualShuttle(trigger))
            }
        }
        .fixedSize()
    }

    private var selectionButtons: some View {
        HStack(spacing: 8) {
            Button("Select All Profiles") { selected = Set(profiles.map(\.id)) }
            Button("Clear Profile Selection") { selected.removeAll() }.disabled(selected.isEmpty)
        }
        .controlSize(.small)
    }

    private var sideChoices: some View {
        HStack(spacing: 14) {
            NativeSettingsPicker("Button 1", selection: $sides.left) {
                Text(D100HControl.lowerLeft.displayName).tag(ShuttleSettingsImport.SidePosition.lower)
                Text(D100HControl.upperLeft.displayName).tag(ShuttleSettingsImport.SidePosition.upper)
            }
            NativeSettingsPicker("Button 5", selection: $sides.right) {
                Text(D100HControl.lowerRight.displayName).tag(ShuttleSettingsImport.SidePosition.lower)
                Text(D100HControl.upperRight.displayName).tag(ShuttleSettingsImport.SidePosition.upper)
            }
        }
        .fixedSize()
    }

    private func diagramReview(_ plan: ShuttleSettingsImport, reveal: @escaping (String) -> Void) -> some View {
        let review = ShuttleImportFocus.review(focus, in: plan.previews)
        let preview = review.profile
        let rows = preview?.rows ?? []
        let virtualRows = preview?.virtualRows ?? []
        let mappedShuttleControls = Set(rows.compactMap(\.sourceControl) + virtualRows.compactMap(\.sourceControl))
        let shuttlePositions = virtualRows.isEmpty ? nil : DeviceDiagram.ShuttlePositions(
            selection: review.virtual, mapped: Set(virtualRows.map(\.destination))
        ) { control in
            if let id = select(.virtual(control), in: preview) { reveal(id) }
        }
        return VStack(spacing: 7) {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 4) {
                    Text(verbatim: model.name).font(.caption.weight(.semibold))
                    ShuttleImportDiagram(model: model, selected: review.shuttle, mapped: mappedShuttleControls) { control in
                        if let id = select(.shuttle(control), in: preview) { reveal(id) }
                    }
                    .frame(height: 172)
                }
                .frame(maxWidth: .infinity)

                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    .padding(.top, 78).accessibilityHidden(true)

                VStack(spacing: 4) {
                    Text("Ulanzi D100H").font(.caption.weight(.semibold))
                    DeviceDiagram(selection: review.dial, active: [], compact: true,
                                  mapped: Set(rows.map(\.destination)), showsPhysicalLabels: false,
                                  shuttlePositions: shuttlePositions) { control in
                        if let id = select(.dial(control), in: preview) { reveal(id) }
                    }
                    .frame(height: 172)
                }
                .frame(maxWidth: .infinity)
            }
            if let preview {
                let mapping = review.row.map { String(localized: "\($0.source) → \($0.destination.displayName)") }
                    ?? review.virtualRow.map { String(localized: "\($0.source) → Virtual Shuttle · \($0.destination.title)") }
                let label = mapping.map { String(localized: "\(preview.name) · \($0)") } ?? preview.name
                Text(verbatim: label)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private func focusSideButton(_ number: Int, in previews: [ShuttleSettingsImport.ProfilePreview]) {
        let control = ShuttleImportFocus.Control.shuttle(.button(number))
        let current = focus.flatMap { selection in previews.first { $0.id == selection.profileID } }
        let preview = if let current, current.rows.contains(where: control.matches) { current }
            else { previews.first { $0.rows.contains(where: control.matches) } }
        _ = select(control, in: preview)
    }

    private func select(_ control: ShuttleImportFocus.Control, in preview: ShuttleSettingsImport.ProfilePreview?) -> String? {
        guard let preview else { return nil }
        let selected = ShuttleImportFocus(selecting: control, in: preview)
        focus = selected
        guard preview.rows.contains(where: selected.control.matches) || preview.virtualRows.contains(where: selected.control.matches)
        else { return nil }
        let id = preview.id ?? ""
        expanded.insert(id)
        return id
    }

    private func profileReview(_ plan: ShuttleSettingsImport) -> some View {
        let previews = Dictionary(uniqueKeysWithValues: plan.previews.compactMap { item in item.id.map { ($0, item) } })
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if backup.defaults[model] != nil {
                    Toggle("Replace All Applications Mappings", isOn: $includeDefaults)
                        .toggleStyle(.checkbox)
                        .id("")
                    if let preview = plan.previews.first(where: { $0.id == nil }) {
                        details(preview, mappings: plan.mappings)
                            .padding(.leading, 18)
                    }
                }
                ForEach(profiles, id: \.id) { profile in
                    Toggle(isOn: selectedProfile(profile.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: profile.name)
                            Text(verbatim: profile.bundleID.isEmpty ? String(localized: "Manual Profile") : profile.bundleID)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .id(profile.id)
                    if let preview = previews[profile.id] {
                        details(preview, mappings: plan.mappings)
                            .padding(.leading, 18)
                    }
                }
            }
            .padding(10)
        }
        .frame(height: 202)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
    }

    private func selectedProfile(_ id: String) -> Binding<Bool> {
        Binding(get: { selected.contains(id) }, set: { value in
            if value { selected.insert(id) } else { selected.remove(id) }
        })
    }

    private func details(_ preview: ShuttleSettingsImport.ProfilePreview, mappings: DialMappings) -> some View {
        let id = preview.id ?? ""
        let disclosure = Binding(get: { expanded.contains(id) }, set: { value in
            if value { expanded.insert(id) } else { expanded.remove(id) }
        })
        return DisclosureGroup(isExpanded: disclosure) {
            VStack(alignment: .leading, spacing: 7) {
                if !preview.rows.isEmpty || !preview.virtualRows.isEmpty || !preview.combinationRows.isEmpty {
                    reviewColumns {
                        Text("Note").accessibilityAddTraits(.isHeader)
                    } mapping: {
                        Text("Mapping").accessibilityAddTraits(.isHeader)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                }
                ForEach(preview.rows) { row in
                    let highlighted = focus?.profileID == preview.id && focus?.control.matches(row) == true
                    reviewRow(note: row.note,
                              mapping: String(localized: "\(row.source) → \(row.destination.displayName)"),
                              action: actionName(row.action, mappings: mappings),
                              repetition: repeatSummary(row.repeatMode), highlighted: highlighted) {
                        _ = select(.dial(row.destination), in: preview)
                    }
                }
                if !preview.virtualRows.isEmpty {
                    Text("Virtual Shuttle · \((preview.shuttleTrigger ?? defaultShuttleTrigger).title)")
                        .font(.caption.weight(.semibold))
                    ForEach(preview.virtualRows) { row in
                        let highlighted = focus?.profileID == preview.id && focus?.control.matches(row) == true
                        reviewRow(note: row.note,
                                  mapping: row.destination.mappingTitle,
                                  action: actionName(row.binding.action, mappings: mappings),
                                  repetition: row.binding.repetitionSummary(for: row.destination),
                                  highlighted: highlighted) {
                            _ = select(.virtual(row.destination), in: preview)
                        }
                    }
                }
                if !preview.combinationRows.isEmpty {
                    Text("Button Combinations").font(.caption.weight(.semibold))
                    ForEach(preview.combinationRows) { row in
                        reviewRow(note: row.note,
                                  mapping: String(localized: "\(row.source) → \(row.destination.title)"),
                                  action: actionName(row.action, mappings: mappings), repetition: nil, highlighted: false)
                    }
                }
                ForEach(Array(preview.issues.enumerated()), id: \.offset) { _, issue in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: issue.kind == .skipped ? String(localized: "Skipped · \(issue.source)")
                            : String(localized: "Adjusted · \(issue.source)"))
                            .font(.callout)
                        Text(verbatim: issue.message).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 5)
        } label: {
            Text("\(preview.rows.count + preview.virtualRows.count + preview.combinationRows.count) mapped · \(preview.issues.count) to review")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func reviewRow(note: String?, mapping: String, action: String, repetition: String?, highlighted: Bool,
                           select: (() -> Void)? = nil) -> some View {
        let content = reviewColumns {
            Text(verbatim: note ?? "")
                .font(.callout)
                .lineLimit(3)
                .help(note ?? "")
                .accessibilityHidden(note == nil)
        } mapping: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: mapping).font(.callout)
                Text(verbatim: action)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if let repetition {
                    Text(verbatim: repetition).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .nativeSettingsGlass(in: RoundedRectangle(cornerRadius: 5), tint: .accentColor.opacity(0.20),
                             fallback: Color.accentColor.opacity(highlighted ? 0.17 : 0), visible: highlighted)
        .contentShape(Rectangle())
        if let select {
            Button(action: select) { content }
                .buttonStyle(.plain)
                .accessibilityAddTraits(highlighted ? .isSelected : [])
        } else {
            content
        }
    }

    private func reviewColumns<Note: View, Mapping: View>(@ViewBuilder note: () -> Note,
                                                          @ViewBuilder mapping: () -> Mapping) -> some View {
        HStack(alignment: .top, spacing: 12) {
            note().frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            mapping().frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
    }

    private func repeatSummary(_ mode: ButtonRepeatMode) -> String? {
        switch mode {
        case .once: nil
        case .hold: String(localized: "Hold Key Down")
        case .interval(let interval): String(localized: "Repeat every \(interval) ms")
        }
    }

    private func actionName(_ action: DialAction, mappings: DialMappings) -> String {
        if case .macro(let id) = action, let macro = mappings.macros?.first(where: { $0.id == id }) { return macro.name }
        if case .switchProfile(let target) = action { return target.title(in: mappings.profiles) }
        if case .text(let value) = action { return String(value.prefix(100)) }
        return String(action.summary.prefix(100))
    }
}
