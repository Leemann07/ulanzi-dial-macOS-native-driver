struct ShuttleImportFocus {
    enum Control {
        case shuttle(ShuttleDiagramControl), dial(D100HControl), virtual(VirtualShuttleControl)

        func matches(_ row: ShuttleSettingsImport.Row) -> Bool {
            switch self {
            case .shuttle(let control): row.sourceControl == control
            case .dial(let control): row.destination == control
            case .virtual: false
            }
        }

        func matches(_ row: ShuttleSettingsImport.VirtualRow) -> Bool {
            switch self {
            case .shuttle(let control): row.sourceControl == control
            case .dial: false
            case .virtual(let control): row.destination == control
            }
        }
    }

    struct Review {
        let profile: ShuttleSettingsImport.ProfilePreview?
        let row: ShuttleSettingsImport.Row?
        let virtualRow: ShuttleSettingsImport.VirtualRow?
        let shuttle: ShuttleDiagramControl?
        let dial: D100HControl?
        let virtual: VirtualShuttleControl?
    }

    let profileID: String?
    let control: Control

    init(selecting control: Control, in profile: ShuttleSettingsImport.ProfilePreview) {
        profileID = profile.id
        let source = profile.rows.first(where: control.matches)?.sourceControl
        self.control = source.map(Control.shuttle) ?? control
    }

    static func review(_ focus: Self?, in profiles: [ShuttleSettingsImport.ProfilePreview]) -> Review {
        let focusedProfile = focus.flatMap { focus in profiles.first { $0.id == focus.profileID } }
        let control = focusedProfile == nil ? nil : focus?.control
        let row = focusedProfile?.rows.first { control?.matches($0) == true }
        let virtualRow = focusedProfile?.virtualRows.first { control?.matches($0) == true }
        let shuttle: ShuttleDiagramControl? = if case .shuttle(let selected) = control { selected }
            else { row?.sourceControl ?? virtualRow?.sourceControl }
        let dial: D100HControl? = if case .dial(let selected) = control { selected } else { row?.destination }
        let virtual: VirtualShuttleControl? = if case .virtual(let selected) = control { selected }
            else { virtualRow?.destination }
        return Review(profile: focusedProfile ?? profiles.first, row: row, virtualRow: virtualRow,
                      shuttle: shuttle, dial: dial, virtual: virtual)
    }
}
