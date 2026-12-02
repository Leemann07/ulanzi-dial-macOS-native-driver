import AppKit
import SwiftUI
import UniformTypeIdentifiers

private extension UTType {
    static let dialOSSSettings = UTType(exportedAs: "io.github.clementmouchet.dial-oss.settings", conformingTo: .json)
    static let ulanziStudioPreset = UTType(filenameExtension: "ulanziDeckProfile")
        ?? UTType(importedAs: "io.github.clementmouchet.dial-oss.ulanzi-studio-preset", conformingTo: .archive)
    static let shuttleOSSBackup = UTType(importedAs: "io.github.clementmouchet.shuttle-oss.backup", conformingTo: .json)
}

private struct SettingsDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.dialOSSSettings]
    let data: Data

    init(_ archive: DialSettingsArchive) throws { data = try archive.encode() }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw DialSettingsArchiveError.invalidFormat }
        _ = try DialSettingsArchive.decode(data)
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct SettingsFilesView: View {
    enum EntryPoint: String, Identifiable {
        case dial, studio, shuttle, exportAll, exportProfile

        var id: Self { self }
    }

    private enum FileSelection {
        case settings, studioPreset, shuttleSettings, application

        var contentTypes: [UTType] {
            switch self {
            case .settings: [.dialOSSSettings]
            case .studioPreset: [.ulanziStudioPreset, .zip]
            case .shuttleSettings: [.shuttleOSSBackup]
            case .application: [.applicationBundle]
            }
        }
    }

    private enum ExternalSettings {
        case studio(UlanziStudioPreset)
        case shuttle(ShuttleSettingsBackup)
    }

    private enum ImportMode {
        case all
        case selectedProfiles
    }

    private struct ImportPreview {
        let archive: DialSettingsArchive
        let filename: String
    }

    private struct StudioImportPreview {
        let preset: UlanziStudioPreset
        let filename: String

        var hasActions: Bool {
            preset.bindings.values.contains { $0 != .none }
                || preset.gestures.values.contains { $0.values.contains { $0 != .none } }
        }
    }

    @ObservedObject var model: DialModel
    let profileID: String?
    let entryPoint: EntryPoint

    @Environment(\.dismiss) private var dismiss
    @ViewState private var started = false
    @ViewState private var isImporting = false
    @ViewState private var fileSelection = FileSelection.settings
    @ViewState private var studioPreview: StudioImportPreview?
    @ViewState private var studioApplication: ApplicationTarget?
    @ViewState private var studioControl: D100HControl?
    @ViewState private var shuttleBackup: ShuttleSettingsBackup?
    @ViewState private var shuttleFilename = ""
    @ViewState private var externalRead: Task<Void, Never>?
    @ViewState private var isExporting = false
    @ViewState private var exportDocument: SettingsDocument?
    @ViewState private var exportName = String(localized: "Dial OSS Settings", comment: "Default filename for a settings backup.")
    @ViewState private var importPreview: ImportPreview?
    @ViewState private var importMode = ImportMode.all
    @ViewState private var selectedProfileIDs: Set<String> = []
    @ViewState private var profileQuery = ""
    @ViewState private var includeFallback = false
    @ViewState private var confirmReplacement = false
    @ViewState private var errorMessage: String?
    @ViewState private var status: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Settings Files")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if let importPreview {
                importView(importPreview)
            } else if let studioPreview {
                studioImportView(studioPreview)
            } else if let shuttleBackup, let initialModel = shuttleBackup.models.first {
                ShuttleSettingsImportView(backup: shuttleBackup, filename: shuttleFilename, initialModel: initialModel,
                                          defaultShuttleTrigger: model.mappings.effectiveVirtualShuttle(profileID: nil).trigger,
                                          onBack: { self.shuttleBackup = nil }, onImport: applyShuttleSettings)
            } else if externalRead != nil {
                ProgressView("Reading settings file…")
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else {
                fileActions
            }
        }
        .padding(20)
        .frame(width: 515)
        .nativeSettingsButton(fallback: .automatic)
        .onAppear {
            guard !started else { return }
            started = true
            switch entryPoint {
            case .dial: choose(.settings)
            case .studio: choose(.studioPreset)
            case .shuttle: choose(.shuttleSettings)
            case .exportAll: export(all: true)
            case .exportProfile: export(all: false)
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: fileSelection.contentTypes, onCompletion: readSelection)
        .onDisappear { externalRead?.cancel() }
        .fileExporter(isPresented: $isExporting, document: exportDocument, contentType: .dialOSSSettings,
                      defaultFilename: exportName) { result in
            switch result {
            case .success(let url): status = String(localized: "Exported \(url.lastPathComponent).")
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
        .alert("Settings File Error", isPresented: Binding(get: { errorMessage != nil }, set: {
            if !$0 { errorMessage = nil }
        })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
        .alert("Replace all settings?", isPresented: $confirmReplacement) {
            Button("Cancel", role: .cancel) {}
            Button("Replace Settings", role: .destructive) {
                if let plan = importPreview?.archive.replacement() { apply(plan) }
            }
        } message: {
            Text("The backup will replace your All Applications mappings, profiles, and macros. You can undo this in Settings.")
        }
    }

    private var fileActions: some View {
        VStack(alignment: .leading, spacing: 13) {
            GroupBox {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Review mappings before adding them to Dial OSS.")
                        .foregroundStyle(.secondary)
                    Button("Choose Settings File…") { choose(.settings) }
                    Button("Import Ulanzi Studio Preset…") { choose(.studioPreset) }
                    Button("Import Shuttle Settings…") { choose(.shuttleSettings) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(5)
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Save all mappings or just the selected profile and its dependencies.")
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button("Export All Settings…") { export(all: true) }
                        Button("Export Current Profile…") { export(all: false) }
                    }
                    Text(verbatim: model.mappings.profile(withID: profileID)?.name ?? DialMappings.defaultProfileDisplayName)
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(5)
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }

            HStack {
                if let status { Text(status).foregroundStyle(.secondary).font(.callout) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func choose(_ selection: FileSelection) {
        fileSelection = selection
        isImporting = true
    }

    private func readSelection(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            switch fileSelection {
            case .settings:
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: DialSettingsArchive.maximumFileBytes + 1) ?? Data()
                let archive = try DialSettingsArchive.decode(data)
                importMode = .all
                selectedProfileIDs.removeAll()
                profileQuery = ""
                includeFallback = archive.scope == .allApplications
                importPreview = ImportPreview(archive: archive, filename: url.lastPathComponent)
            case .studioPreset, .shuttleSettings:
                readExternalSettings(url, source: fileSelection)
            case .application:
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                guard let application = Self.profileApplication(at: url) else {
                    errorMessage = String(localized: "Choose a macOS application bundle.")
                    return
                }
                studioApplication = application
            }
        } catch let error as CocoaError where error.code == .userCancelled {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func readExternalSettings(_ url: URL, source: FileSelection) {
        let loading = Task.detached(priority: .userInitiated) { () throws -> ExternalSettings in
            if source == .shuttleSettings {
                return .shuttle(try ShuttleSettingsBackup.read(url))
            }
            let archive = try UlanziPresetArchive.read(url)
            return .studio(try UlanziStudioPreset.decode(
                profileManifest: archive.profileManifest, pageManifest: archive.pageManifest,
                fallbackName: url.deletingPathExtension().lastPathComponent, resolveApplication: ApplicationTarget.init(url:)
            ))
        }
        externalRead = Task { @MainActor in
            let result = await withTaskCancellationHandler {
                await loading.result
            } onCancel: {
                loading.cancel()
            }
            guard !Task.isCancelled else { return }
            externalRead = nil
            do {
                switch try result.get() {
                case .studio(let preset):
                    studioControl = nil
                    studioApplication = preset.applicationBundleID.flatMap { identifier in
                        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier),
                              let target = Self.profileApplication(at: appURL), target.id == identifier else { return nil }
                        return target
                    }
                    studioPreview = StudioImportPreview(preset: preset, filename: url.lastPathComponent)
                case .shuttle(let backup):
                    guard !backup.models.isEmpty else {
                        errorMessage = String(localized: "This backup contains no mappings for a supported Shuttle model.")
                        return
                    }
                    shuttleBackup = backup
                    shuttleFilename = url.lastPathComponent
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func applyShuttleSettings(_ plan: ShuttleSettingsImport) {
        guard model.importShuttleProfiles(plan.mappings, includeFallback: plan.includesFallback) else {
            errorMessage = model.driverError ?? String(localized: "Dial OSS could not import the Shuttle settings.")
            return
        }
        shuttleBackup = nil
        let count = plan.mappings.profiles.count
        status = if plan.includesFallback {
            count == 0 ? String(localized: "Imported All Applications mappings.")
                : String(localized: "Imported \(count) Shuttle profiles and All Applications mappings.")
        } else {
            String(localized: "Imported \(count) Shuttle profiles.")
        }
    }

    private static func profileApplication(at url: URL) -> ApplicationTarget? {
        guard let application = ApplicationTarget(url: url), application.id != SharedDriverSettings.appIdentifier,
              application.id != SharedDriverSettings.driverIdentifier else { return nil }
        return application
    }

    private func studioImportView(_ preview: StudioImportPreview) -> some View {
        let preset = preview.preset
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(preset.name).font(.headline)
                Text(preview.filename).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 8) {
                Text(verbatim: studioApplication?.name ?? String(localized: "Manual Profile"))
                Spacer()
                if studioApplication != nil {
                    Button("Use Manual Profile") { studioApplication = nil }
                }
                Button("Choose Application…") { choose(.application) }
            }
            studioMappingReview(preset)
            if !preview.hasActions {
                Text("This preset has no actions Dial OSS can import.").foregroundStyle(.secondary)
            }
            HStack {
                Button("Back") { studioPreview = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Import Profile") { applyStudioPreset(preset) }
                    .keyboardShortcut(.defaultAction)
                    .nativeSettingsButton(prominent: true, fallback: .automatic)
                    .disabled(!preview.hasActions)
            }
        }
    }

    private func studioMappingReview(_ preset: UlanziStudioPreset) -> some View {
        let mapped = Set(D100HControl.allCases.filter { control in
            (preset.bindings[control] ?? .none) != .none || preset.gestures[control]?.values.contains { $0 != .none } == true
        })
        return ScrollViewReader { scroll in
            HStack(spacing: 11) {
                VStack(spacing: 7) {
                    Text("Ulanzi D100H").font(.caption.weight(.semibold))
                    DeviceDiagram(selection: studioControl, active: [], compact: true,
                                  mapped: mapped, showsPhysicalLabels: false) { control in
                        studioControl = control
                        scroll.scrollTo(control, anchor: .center)
                    }
                }
                .frame(width: 176)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(ControlGroup.allCases, id: \.self) { group in
                            Text(verbatim: group.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(group.controls, id: \.self) { control in
                                studioMappingRow(control, preset: preset).id(control)
                            }
                        }
                        if !preset.issues.isEmpty {
                            Divider()
                            Text("Not imported").font(.subheadline.weight(.semibold))
                            Text("Skipped controls stay unassigned in the imported profile.")
                                .font(.caption).foregroundStyle(.secondary)
                            ForEach(Array(preset.issues.enumerated()), id: \.offset) { _, issue in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(issue.control?.displayName ?? issue.source).font(.callout.weight(.medium))
                                    Text(issue.message).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(8)
                }
                .frame(height: 300)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
            }
        }
    }

    private func studioMappingRow(_ control: D100HControl, preset: UlanziStudioPreset) -> some View {
        let highlighted = studioControl == control
        return Button {
            studioControl = control
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                LabeledContent(control.displayName, value: studioActionSummary(preset.bindings[control], in: preset))
                ForEach(ButtonGesture.allCases, id: \.self) { gesture in
                    if let action = preset.gestures[control]?[gesture], action != .none {
                        LabeledContent(gesture.title, value: studioActionSummary(action, in: preset)).padding(.leading, 6)
                    }
                }
            }
            .font(.caption)
            .padding(5)
            .nativeSettingsGlass(in: RoundedRectangle(cornerRadius: 5), tint: .accentColor.opacity(0.20),
                                 fallback: Color.accentColor.opacity(highlighted ? 0.17 : 0), visible: highlighted)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    private func studioActionSummary(_ action: DialAction?, in preset: UlanziStudioPreset) -> String {
        if case .macro(let id) = action, let macro = preset.macros.first(where: { $0.id == id }) { return macro.name }
        let summary: String
        if case .text(let content) = action {
            summary = String(content.prefix(100)).components(separatedBy: .newlines).joined(separator: " ")
            if content.dropFirst(100).isEmpty { return summary }
            return summary + "…"
        }
        summary = (action ?? .none).summary
        return summary.dropFirst(100).isEmpty ? summary : String(summary.prefix(100)) + "…"
    }

    private func applyStudioPreset(_ preset: UlanziStudioPreset) {
        let profile = preset.makeProfile(application: studioApplication)
        guard let name = model.importStudioProfile(profile, macros: preset.macros) else {
            errorMessage = model.driverError ?? String(localized: "Dial OSS could not import the preset.")
            return
        }
        studioPreview = nil
        status = String(localized: "Imported \(name).", comment: "Shown after importing a preset. The value is the imported profile name.")
    }

    private func importView(_ preview: ImportPreview) -> some View {
        let archive = preview.archive
        let supportsSelection = archive.scope == .allSettings
        let selective = supportsSelection && importMode == .selectedProfiles
        let selection = selective ? selectedProfileIDs : nil
        let plan = archive.merge(into: model.mappings, includeFallback: includeFallback, selecting: selection)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(archive.title).font(.headline)
                Text(preview.filename).foregroundStyle(.secondary).lineLimit(1)
            }
            if supportsSelection {
                Picker("Import Scope", selection: $importMode) {
                    Text("All Profiles and Macros").tag(ImportMode.all)
                    Text("Select Profiles").tag(ImportMode.selectedProfiles)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            HStack(spacing: 14) {
                Label("\(plan.importedProfileIDs.count) profiles", systemImage: "square.stack")
                Label("\(plan.importedMacroCount) macros", systemImage: "list.number")
            }
            if !archive.mappings.profiles.isEmpty {
                if selective {
                    profileChecklist(archive.mappings.profiles, included: plan.importedProfileIDs)
                } else {
                    profileList(archive.mappings.profiles)
                }
            }
            if archive.includesFallback {
                Toggle("Include All Applications mappings", isOn: $includeFallback)
            }
            if plan.copiedProfiles + plan.copiedMacros > 0 {
                Text("Merging adds copies for \(plan.copiedProfiles) matching profiles and \(plan.copiedMacros) matching macros.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if plan.clearedReferences > 0 {
                Text("The file has \(plan.clearedReferences) missing profile or macro references. Import clears these assignments.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Button("Back") { importPreview = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                if supportsSelection && !selective {
                    Button("Replace All Settings…") { confirmReplacement = true }
                }
                Button(selective ? String(localized: "Import Selected") : String(localized: "Merge Settings")) {
                    apply(archive.merge(into: model.mappings, includeFallback: includeFallback, selecting: selection))
                }
                    .keyboardShortcut(.defaultAction)
                    .nativeSettingsButton(prominent: true, fallback: .automatic)
                    .disabled(!plan.hasImportableSettings)
            }
        }
    }

    private func profileList(_ profiles: [DialProfile]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(profiles) { profile in
                    LabeledContent(profile.name, value: profile.application?.name ?? String(localized: "Manual Profile"))
                }
            }
            .padding(8)
        }
        .frame(maxHeight: min(CGFloat(profiles.count * 26 + 14), 160))
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
    }

    private func profileChecklist(_ profiles: [DialProfile], included: Set<String>) -> some View {
        let query = profileQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let visibleProfiles = profiles.filter {
            query.isEmpty || $0.name.localizedStandardContains(query)
                || $0.application?.name.localizedStandardContains(query) == true
                || $0.application?.id.localizedStandardContains(query) == true
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Filter profiles", text: $profileQuery).textFieldStyle(.roundedBorder)
                Button("Select All") { selectedProfileIDs = Set(profiles.map(\.id)) }
                Button("Clear Selection") { selectedProfileIDs.removeAll() }
                    .disabled(selectedProfileIDs.isEmpty)
            }
            if visibleProfiles.isEmpty {
                Text("No profiles match your filter.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 48)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(visibleProfiles) { profile in
                            importProfileRow(profile, isLinked: included.contains(profile.id) && !selectedProfileIDs.contains(profile.id))
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: min(CGFloat(visibleProfiles.count * 34 + 16), 180))
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
            }
        }
    }

    private func importProfileRow(_ profile: DialProfile, isLinked: Bool) -> some View {
        Toggle(isOn: Binding(
            get: { selectedProfileIDs.contains(profile.id) },
            set: { selected in
                if selected { selectedProfileIDs.insert(profile.id) }
                else { selectedProfileIDs.remove(profile.id) }
            }
        )) {
            LabeledContent {
                Text(verbatim: isLinked ? String(localized: "Linked Profile")
                    : profile.application?.name ?? String(localized: "Manual Profile"))
                    .foregroundStyle(.secondary)
            } label: {
                Text(profile.name)
            }
        }
        .toggleStyle(.checkbox)
    }

    private func export(all: Bool) {
        do {
            let archive = all ? DialSettingsArchive.allSettings(model.mappings)
                : try DialSettingsArchive.currentProfile(profileID, in: model.mappings)
            exportDocument = try SettingsDocument(archive)
            let title = archive.title.replacingOccurrences(of: "/", with: "-")
            exportName = String(localized: "Dial OSS \(title)",
                                comment: "Suggested filename for a settings export. The value is the export scope or profile name.")
            isExporting = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func apply(_ plan: DialSettingsArchive.ImportPlan) {
        guard model.importMappings(plan.mappings, name: String(localized: "Import Settings")) else {
            errorMessage = model.driverError ?? String(localized: "Dial OSS could not apply these settings.")
            return
        }
        importPreview = nil
        status = String(localized: "Imported settings.")
    }
}
