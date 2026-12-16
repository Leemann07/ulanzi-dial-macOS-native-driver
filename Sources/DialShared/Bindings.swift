import AppKit
import Carbon.HIToolbox
import CoreGraphics

struct Shortcut: Codable, Hashable, Sendable {
    var keyCode: UInt16
    var modifiers: UInt64
    var keyName: String

    static let supportedModifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    static let defaultShortcut = Shortcut(keyCode: UInt16(kVK_Space), modifiers: 0, keyName: "Space")

    init(keyCode: UInt16, modifiers: UInt64, keyName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyName = keyName
    }

    init(event: NSEvent) {
        let code = Int(event.keyCode)
        keyCode = event.keyCode
        modifiers = UInt64(event.modifierFlags.intersection(Self.supportedModifiers).rawValue)
        keyName = Self.specialKeys.first(where: { $0.code == code })?.label
            ?? Self.functionKeys.first(where: { $0.code == code })?.label
            ?? event.characters(byApplyingModifiers: [])?.uppercased()
            ?? "Key \(keyCode)"
        if keyName.isEmpty { keyName = "Key \(keyCode)" }
    }

    var flags: CGEventFlags {
        let allowed: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
        return CGEventFlags(rawValue: modifiers).intersection(allowed)
    }

    var label: String {
        KeyboardModifiers(rawValue: modifiers).label + displayKeyLabel
    }

    var displayKeyLabel: String {
        let code = Int(keyCode)
        if keyName == "Key \(code)" { return String(localized: "Key \(code)") }
        guard let special = Self.specialKeys.first(where: { $0.code == code }) else { return keyName }
        if keyName == special.name { return Self.displayName(forSpecialKeyCode: code) }
        if code == kVK_Escape, keyName == special.label {
            return String(localized: "Esc", comment: "Abbreviated Escape key label.")
        }
        return keyName
    }

    // The preset importer also uses these names, so keep the English names and recorded labels stable.
    static let specialKeys: [(code: Int, name: String, label: String)] = [
        (kVK_Escape, "Escape", "Esc"),
        (kVK_Delete, "Delete", "⌫"),
        (kVK_ForwardDelete, "Forward Delete", "⌦"),
        (kVK_Return, "Return", "↩"),
        (kVK_ANSI_KeypadEnter, "Enter", "⌤"),
        (kVK_Tab, "Tab", "⇥"),
        (kVK_Space, "Space", "Space"),
        (kVK_Home, "Home", "↖"),
        (kVK_End, "End", "↘"),
        (kVK_PageUp, "Page Up", "⇞"),
        (kVK_PageDown, "Page Down", "⇟"),
        (kVK_LeftArrow, "Left Arrow", "←"),
        (kVK_RightArrow, "Right Arrow", "→"),
        (kVK_UpArrow, "Up Arrow", "↑"),
        (kVK_DownArrow, "Down Arrow", "↓"),
        (kVK_Help, "Help", "Help"),
        (kVK_ANSI_KeypadClear, "Clear", "Clear")
    ]

    static func displayName(forSpecialKeyCode code: Int) -> String {
        switch code {
        case kVK_Escape: String(localized: "Escape", comment: "Escape key.")
        case kVK_Delete: String(localized: "keyboard.delete", defaultValue: "Delete", comment: "Delete key.")
        case kVK_ForwardDelete: String(localized: "Forward Delete", comment: "Forward Delete key.")
        case kVK_Return: String(localized: "Return", comment: "Return key.")
        case kVK_ANSI_KeypadEnter: String(localized: "Enter", comment: "Numeric keypad Enter key.")
        case kVK_Tab: String(localized: "Tab", comment: "Tab key.")
        case kVK_Space: String(localized: "Space", comment: "Space bar key.")
        case kVK_Home: String(localized: "Home", comment: "Home key.")
        case kVK_End: String(localized: "End", comment: "End key.")
        case kVK_PageUp: String(localized: "Page Up", comment: "Page Up key.")
        case kVK_PageDown: String(localized: "Page Down", comment: "Page Down key.")
        case kVK_LeftArrow: String(localized: "Left Arrow", comment: "Left Arrow key.")
        case kVK_RightArrow: String(localized: "Right Arrow", comment: "Right Arrow key.")
        case kVK_UpArrow: String(localized: "Up Arrow", comment: "Up Arrow key.")
        case kVK_DownArrow: String(localized: "Down Arrow", comment: "Down Arrow key.")
        case kVK_Help: String(localized: "keyboard.help", defaultValue: "Help", comment: "Help key.")
        case kVK_ANSI_KeypadClear: String(localized: "keyboard.clear", defaultValue: "Clear", comment: "Numeric keypad Clear key.")
        default: String(localized: "Key \(code)")
        }
    }

    static let functionKeys: [(code: Int, label: String)] = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ].enumerated().map { ($0.element, "F\($0.offset + 1)") }

    static let menuKeyNames = Dictionary(uniqueKeysWithValues:
        specialKeys.map { ($0.code, $0.label) } + functionKeys.map { ($0.code, $0.label) })

    static let ansiPrintableKeyCodes: [String: Int] = [
        "A": kVK_ANSI_A, "B": kVK_ANSI_B, "C": kVK_ANSI_C, "D": kVK_ANSI_D,
        "E": kVK_ANSI_E, "F": kVK_ANSI_F, "G": kVK_ANSI_G, "H": kVK_ANSI_H,
        "I": kVK_ANSI_I, "J": kVK_ANSI_J, "K": kVK_ANSI_K, "L": kVK_ANSI_L,
        "M": kVK_ANSI_M, "N": kVK_ANSI_N, "O": kVK_ANSI_O, "P": kVK_ANSI_P,
        "Q": kVK_ANSI_Q, "R": kVK_ANSI_R, "S": kVK_ANSI_S, "T": kVK_ANSI_T,
        "U": kVK_ANSI_U, "V": kVK_ANSI_V, "W": kVK_ANSI_W, "X": kVK_ANSI_X,
        "Y": kVK_ANSI_Y, "Z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1,
        "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5,
        "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket,
        "]": kVK_ANSI_RightBracket, "\\": kVK_ANSI_Backslash, ";": kVK_ANSI_Semicolon,
        "'": kVK_ANSI_Quote, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period,
        "/": kVK_ANSI_Slash, "`": kVK_ANSI_Grave,
    ]
}

enum ScrollDirection: String, Codable, CaseIterable {
    case up, down, left, right

    var title: String {
        switch self {
        case .up: String(localized: "Up", comment: "Scroll direction.")
        case .down: String(localized: "Down", comment: "Scroll direction.")
        case .left: String(localized: "Left", comment: "Scroll direction.")
        case .right: String(localized: "Right", comment: "Scroll direction.")
        }
    }

    var scrollTitle: String {
        switch self {
        case .up: String(localized: "Scroll up")
        case .down: String(localized: "Scroll down")
        case .left: String(localized: "Scroll left")
        case .right: String(localized: "Scroll right")
        }
    }

    var smoothScrollTitle: String {
        switch self {
        case .up: String(localized: "Smooth scroll up")
        case .down: String(localized: "Smooth scroll down")
        case .left: String(localized: "Smooth scroll left")
        case .right: String(localized: "Smooth scroll right")
        }
    }

    var axes: (vertical: Int32, horizontal: Int32) {
        switch self {
        case .up: (1, 0)
        case .down: (-1, 0)
        case .left: (0, 1)
        case .right: (0, -1)
        }
    }
}

enum MouseClick: String, Codable, CaseIterable {
    case left, right, middle, double, triple, rightDouble, fourth, fifth, leftLock, rightLock

    var title: String {
        switch self {
        case .left: String(localized: "Left Click")
        case .right: String(localized: "Right Click")
        case .middle: String(localized: "Middle Click")
        case .double: String(localized: "Double Click")
        case .triple: String(localized: "Triple Click")
        case .rightDouble: String(localized: "Right Double Click")
        case .fourth: String(localized: "Button 4 Click")
        case .fifth: String(localized: "Button 5 Click")
        case .leftLock: String(localized: "Toggle Left Button Hold")
        case .rightLock: String(localized: "Toggle Right Button Hold")
        }
    }

    var button: UInt32 {
        switch self {
        case .left, .double, .triple, .leftLock: 0
        case .right, .rightDouble, .rightLock: 1
        case .middle: 2
        case .fourth: 3
        case .fifth: 4
        }
    }

    var count: Int {
        switch self {
        case .double, .rightDouble: 2
        case .triple: 3
        default: 1
        }
    }

    var isLock: Bool { self == .leftLock || self == .rightLock }
}

enum MediaKey: String, Codable, CaseIterable {
    case playPause, previous, next, volumeDown, volumeUp, mute

    var title: String {
        switch self {
        case .playPause: String(localized: "Play / Pause")
        case .previous: String(localized: "Previous Track")
        case .next: String(localized: "Next Track")
        case .volumeDown: String(localized: "Volume Down")
        case .volumeUp: String(localized: "Volume Up")
        case .mute: String(localized: "Mute")
        }
    }
}

struct ApplicationTarget: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var path: String

    init?(url: URL) {
        guard let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier else { return nil }
        id = identifier
        name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        path = url.path
    }

    var location: URL? {
        if !path.isEmpty {
            let savedURL = URL(fileURLWithPath: path)
            if Bundle(url: savedURL)?.bundleIdentifier == id { return savedURL }
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    }
}

enum DialAction: Codable, Hashable {
    case none
    case shortcut(Shortcut)
    case shortcutDraft(KeyboardModifiers)
    case scroll(ScrollDirection, lines: Int, modifiers: KeyboardModifiers? = nil)
    case smoothScroll(ScrollDirection, pixels: Int, modifiers: KeyboardModifiers? = nil)
    case modifierHold(KeyboardModifiers)
    case system(SystemCommand)
    case switchProfile(ProfileSwitchTarget)
    case macro(String?)
    case mouse(MouseClick, modifiers: KeyboardModifiers? = nil)
    case media(MediaKey)
    case text(String)
    case openApp(ApplicationTarget?)
    case openWebsite(String)

    static func websiteURL(from value: String) -> URL? {
        let address = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: address),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else { return nil }
        return components.url
    }

    var kind: ActionKind {
        switch self {
        case .none: .none
        case .shortcut, .shortcutDraft: .shortcut
        case .scroll: .scroll
        case .smoothScroll: .smoothScroll
        case .modifierHold: .modifierHold
        case .system: .system
        case .switchProfile: .switchProfile
        case .macro: .macro
        case .mouse: .mouse
        case .media: .media
        case .text: .text
        case .openApp: .openApp
        case .openWebsite: .openWebsite
        }
    }

    var supportsInterval: Bool {
        switch self {
        case .shortcut, .scroll, .text, .media, .system(.brightnessUp), .system(.brightnessDown): true
        case .mouse(let click, _): !click.isLock
        default: false
        }
    }

    var supportsHold: Bool {
        if case .shortcut = self { return true }
        return false
    }

    var summary: String {
        switch self {
        case .none: String(localized: "Unassigned")
        case .shortcut(let shortcut): shortcut.label
        case .shortcutDraft: String(localized: "No key recorded")
        case .scroll(let direction, let lines, let modifiers):
            modifierSummary(String(localized: "\(direction.scrollTitle) · \(Self.lineCountText(lines))",
                                   comment: "Scroll action summary: direction, then amount in lines."), modifiers)
        case .smoothScroll(let direction, let pixels, let modifiers):
            modifierSummary(String(localized: "\(direction.smoothScrollTitle) · \(pixels) px",
                                   comment: "Smooth scroll action summary: direction, then distance in pixels."), modifiers)
        case .modifierHold(let modifiers):
            modifiers.label.isEmpty ? String(localized: "Choose modifiers") : String(localized: "Modifier keys \(modifiers.label)")
        case .system(let command): command.title
        case .switchProfile(.profile): String(localized: "Switch Profile")
        case .switchProfile(let target): target.title(in: [])
        case .macro(let id): id == nil ? String(localized: "Choose a macro") : String(localized: "Run Macro")
        case .mouse(let click, let modifiers): modifierSummary(click.title, modifiers)
        case .media(let key): key.title
        case .text(let text): text.isEmpty ? String(localized: "Type text") : text.components(separatedBy: .newlines).joined(separator: " ")
        case .openApp(let application): application?.name ?? String(localized: "Choose an application")
        case .openWebsite(let address): Self.websiteURL(from: address)?.absoluteString ?? String(localized: "Enter a website URL")
        }
    }

    static func lineCountText(_ lines: Int) -> String {
        String(localized: "\(lines) lines", comment: "Amount of scrolling measured in lines.")
    }

    private func modifierSummary(_ title: String, _ modifiers: KeyboardModifiers?) -> String {
        let label = modifiers?.label ?? ""
        return label.isEmpty ? title : String(localized: "\(label) \(title)", comment: "Modifier symbols followed by an action summary.")
    }
}

enum ActionKind: String, CaseIterable {
    case none, shortcut, scroll, smoothScroll, mouse, media, system, text, openApp, openWebsite
    case modifierHold, switchProfile, macro

    var title: String {
        switch self {
        case .none: String(localized: "Unassigned")
        case .shortcut: String(localized: "Keyboard Shortcut")
        case .scroll: String(localized: "Scroll")
        case .smoothScroll: String(localized: "Smooth Scroll")
        case .modifierHold: String(localized: "Modifier Keys")
        case .system: String(localized: "System Control")
        case .switchProfile: String(localized: "Switch Profile")
        case .macro: String(localized: "Run Macro")
        case .mouse: String(localized: "Mouse Click")
        case .media: String(localized: "Media and Volume")
        case .text: String(localized: "Type Text")
        case .openApp: String(localized: "Open Application")
        case .openWebsite: String(localized: "Open Website")
        }
    }

    var initialAction: DialAction {
        switch self {
        case .none: .none
        case .shortcut: .shortcutDraft([])
        case .scroll: .scroll(.down, lines: 1)
        case .smoothScroll: .smoothScroll(.down, pixels: 48)
        case .modifierHold: .modifierHold([])
        case .system: .media(.playPause)
        case .switchProfile: .switchProfile(.nextForApp)
        case .macro: .macro(nil)
        case .mouse: .mouse(.left)
        case .media: .media(.playPause)
        case .text: .text("")
        case .openApp: .openApp(nil)
        case .openWebsite: .openWebsite("")
        }
    }
}

struct DialProfile: Codable, Equatable, Identifiable {
    var application: ApplicationTarget?
    var name: String
    var overrides: [D100HControl: DialAction] = [:]
    var options: [D100HControl: MappingOptions]?
    // Older profiles were keyed directly by their application bundle ID.
    var identifier: String?
    var gestures: ButtonGestureMappings?
    var virtualShuttle: VirtualShuttleProfile?
    var combinations: [ButtonCombination: DialAction]?
    var inheritsCombinations: Bool?
    var inheritsGestures: Bool?

    var id: String { identifier ?? application?.id ?? "" }
}

// Swift String equality treats composed and decomposed Unicode as equal.
// Only share tables with unambiguous string representations so a profile's
// typed text, labels, and notes always retain their original UTF-8 bytes.
private extension String {
    var canShareInProfile: Bool { utf8.allSatisfy { $0 < 128 } }
}

private extension DialAction {
    var canShareInProfile: Bool {
        switch self {
        case .shortcut(let shortcut): shortcut.keyName.canShareInProfile
        case .text(let value), .openWebsite(let value), .macro(let value?), .switchProfile(.profile(let value)):
            value.canShareInProfile
        case .openApp(let app?):
            app.id.canShareInProfile && app.name.canShareInProfile && app.path.canShareInProfile
        case .none, .shortcutDraft, .scroll, .smoothScroll, .modifierHold, .system, .switchProfile,
             .macro(nil), .mouse, .media, .openApp(nil): true
        }
    }
}

/// Keep the ordinary profile array on disk and over IPC. Sharing identical
/// tables as each profile decodes avoids allocating the full set of duplicate
/// buffers at once. Swift's copy-on-write keeps edits independent afterwards.
@propertyWrapper
struct SharedProfileTables: Codable, Equatable {
    var wrappedValue: [DialProfile]

    init(wrappedValue: [DialProfile]) {
        self.wrappedValue = wrappedValue
    }

    func encode(to encoder: Encoder) throws {
        try wrappedValue.encode(to: encoder)
    }

    init(from decoder: Decoder) throws {
        var profiles = try decoder.unkeyedContainer()
        wrappedValue = []
        wrappedValue.reserveCapacity(profiles.count ?? 0)
        var gestureActions = Set<[ButtonGesture: DialAction]>()
        var gestures = Set<ButtonGestureMappings>()
        var shuttles = Set<[VirtualShuttleControl: VirtualShuttleBinding]>()
        var overrides = Set<[D100HControl: DialAction]>()
        var combinations = Set<[ButtonCombination: DialAction]>()
        while !profiles.isAtEnd {
            var profile = try profiles.decode(DialProfile.self)
            if profile.overrides.values.allSatisfy(\.canShareInProfile) {
                profile.overrides = overrides.insert(profile.overrides).memberAfterInsert
            }
            if let table = profile.gestures, table.values.allSatisfy({ $0.values.allSatisfy(\.canShareInProfile) }) {
                let shared = table.mapValues { gestureActions.insert($0).memberAfterInsert }
                profile.gestures = gestures.insert(shared).memberAfterInsert
            }
            if let table = profile.virtualShuttle?.bindings,
               table.values.allSatisfy({ $0.action.canShareInProfile && $0.note?.canShareInProfile != false }) {
                profile.virtualShuttle?.bindings = shuttles.insert(table).memberAfterInsert
            }
            if let table = profile.combinations, table.values.allSatisfy(\.canShareInProfile) {
                profile.combinations = combinations.insert(table).memberAfterInsert
            }
            wrappedValue.append(profile)
        }
    }
}

struct DialMappings: Codable, Equatable {
    static let fallbackProfileName = "All Applications"
    static var defaultProfileDisplayName: String { String(localized: "All Applications") }

    static let defaults: [D100HControl: DialAction] = [
        .counterclockwise: .scroll(.up, lines: 1),
        .clockwise: .scroll(.down, lines: 1)
    ]

    var fallback: [D100HControl: DialAction] = Self.defaults
    @SharedProfileTables var profiles: [DialProfile] = []
    var fallbackOptions: [D100HControl: MappingOptions]?
    var macros: [DialMacro]?
    var defaultProfiles: [String: String]?
    var fallbackGestures: ButtonGestureMappings?
    var virtualShuttle: VirtualShuttleSettings?
    var fallbackCombinations: [ButtonCombination: DialAction]?

    func profile(withID id: String?) -> DialProfile? {
        guard let id else { return nil }
        return profiles.first(where: { $0.id == id })
    }

    func applicationProfiles(for application: String?) -> [DialProfile] {
        guard let bundleID = application?.lowercased(), !bundleID.isEmpty else { return [] }
        return profiles.filter { $0.application?.id.lowercased() == bundleID }
    }

    func automaticProfile(for application: String?) -> String? {
        let candidates = applicationProfiles(for: application)
        if let bundleID = application?.lowercased(), let id = defaultProfiles?[bundleID],
           candidates.contains(where: { $0.id == id }) {
            return id
        }
        // Older settings picked the first matching profile, so keep that default on upgrade.
        return candidates.first?.id
    }

    mutating func preferProfile(_ id: String) -> Bool {
        guard let bundleID = profile(withID: id)?.application?.id.lowercased(), !bundleID.isEmpty,
              automaticProfile(for: bundleID) != id else { return false }
        var choices = defaultProfiles ?? [:]
        choices[bundleID] = id
        defaultProfiles = choices
        return true
    }

    mutating func pruneInvalidDefaultProfiles() {
        let valid = defaultProfiles?.filter { bundleID, id in
            profile(withID: id)?.application?.id.lowercased() == bundleID
        }
        defaultProfiles = valid?.isEmpty == false ? valid : nil
    }

    func profileID(for target: ProfileSwitchTarget, applicationID: String?, currentID: String?) -> String? {
        switch target {
        case .automatic: return automaticProfile(for: applicationID)
        case .profile(let id): return profile(withID: id)?.id ?? currentID
        case .nextForApp, .previousForApp:
            let profiles = applicationProfiles(for: applicationID)
            guard profiles.count > 1 else { return currentID }
            return cycle(profiles, from: currentID, forward: target == .nextForApp,
                         startingAt: automaticProfile(for: applicationID))
        case .next, .previous:
            let bundleID = applicationID?.lowercased()
            let candidates = profiles.filter { $0.application == nil || $0.application?.id.lowercased() == bundleID }
            return cycle(candidates, from: currentID, forward: target == .next)
        }
    }

    private func cycle(_ profiles: [DialProfile], from currentID: String?, forward: Bool,
                       startingAt defaultID: String? = nil) -> String? {
        let candidates = profiles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard !candidates.isEmpty else { return currentID }
        guard let index = candidates.firstIndex(where: { $0.id == currentID }) else {
            return defaultID ?? (forward ? candidates.first : candidates.last)?.id
        }
        let next = forward ? index + 1 : index + candidates.count - 1
        return candidates[next % candidates.count].id
    }

    func action(for control: D100HControl, profileID: String?) -> DialAction {
        profile(withID: profileID)?.overrides[control] ?? fallback[control] ?? .none
    }

    func actionTitle(for action: DialAction) -> String {
        switch action {
        case .macro(let id):
            macros?.first(where: { $0.id == id })?.name
                ?? (id == nil ? String(localized: "Choose a Macro") : String(localized: "Missing Macro"))
        case .switchProfile(let target): target.title(in: profiles)
        default: action.summary
        }
    }

    func options(for control: D100HControl, profileID: String?) -> MappingOptions {
        let profile = profile(withID: profileID)
        if let options = profile?.options?[control] { return options }
        if profile?.overrides[control] != nil { return MappingOptions() }
        return fallbackOptions?[control] ?? MappingOptions()
    }

    mutating func setOptions(_ options: MappingOptions, for control: D100HControl, profileID: String?) {
        if let profileID {
            guard let index = profiles.firstIndex(where: { $0.id == profileID }) else { return }
            var controls = profiles[index].options ?? [:]
            controls[control] = options
            profiles[index].options = controls
        } else {
            var controls = fallbackOptions ?? [:]
            controls[control] = options
            fallbackOptions = controls
        }
    }

    mutating func setAction(_ action: DialAction, for control: D100HControl, profileID: String?) {
        let previous = self.action(for: control, profileID: profileID)
        var options = self.options(for: control, profileID: profileID)
        if previous.kind != action.kind { options.repeatMode = .once }

        if let profileID {
            guard let index = profiles.firstIndex(where: { $0.id == profileID }) else { return }
            profiles[index].overrides[control] = action
        } else {
            fallback[control] = action
        }
        if previous.kind != action.kind || options != MappingOptions() {
            setOptions(options, for: control, profileID: profileID)
        }
    }

    mutating func reset(_ control: D100HControl, profileID: String?) {
        if let profileID {
            guard let index = profiles.firstIndex(where: { $0.id == profileID }) else { return }
            profiles[index].overrides.removeValue(forKey: control)
            profiles[index].options?.removeValue(forKey: control)
        } else {
            fallback[control] = Self.defaults[control]
            fallbackOptions?.removeValue(forKey: control)
        }
    }
}
