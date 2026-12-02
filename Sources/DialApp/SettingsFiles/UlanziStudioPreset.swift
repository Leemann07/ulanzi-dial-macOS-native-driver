import Carbon.HIToolbox
import CoreFoundation
import Foundation

struct UlanziStudioPreset {
    struct Issue {
        let control: D100HControl?
        let source: String
        let message: String
    }

    let name: String
    let applicationBundleID: String?
    private(set) var bindings: [D100HControl: DialAction] = [:]
    private(set) var gestures: ButtonGestureMappings = [:]
    private(set) var macros: [DialMacro] = []
    private(set) var issues: [Issue] = []

    func makeProfile(application: ApplicationTarget?) -> DialProfile {
        let overrides = Dictionary(uniqueKeysWithValues: D100HControl.allCases.map { control in
            (control, bindings[control] ?? DialAction.none)
        })
        let gestures = Dictionary(uniqueKeysWithValues: D100HControl.allCases.filter(\.supportsHold).map { control in
            let actions = Dictionary(uniqueKeysWithValues: ButtonGesture.allCases.map { gesture in
                (gesture, self.gestures[control]?[gesture] ?? DialAction.none)
            })
            return (control, actions)
        })
        return DialProfile(application: application, name: name, overrides: overrides,
                           identifier: UUID().uuidString, gestures: gestures,
                           virtualShuttle: VirtualShuttleProfile(trigger: .off, inheritsBindings: false),
                           inheritsCombinations: false)
    }

    static func decode(profileManifest: Data, pageManifest: Data?, fallbackName: String,
                       resolveApplication: (URL) -> ApplicationTarget? = { _ in nil }) throws -> Self {
        guard let profile = dictionary(from: profileManifest),
              let device = profile["Device"] as? [String: Any],
              let model = (device["Model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !model.isEmpty else { throw Failure.invalidProfile }
        guard ["dial", "d100h"].contains(model.lowercased()) else { throw Failure.unsupportedDevice(model) }
        if let version = profile["Version"], !isSupportedVersion(version) { throw Failure.unsupportedVersion }

        let page = if let pageManifest { dictionary(from: pageManifest) } else { profile }
        guard let controllers = page?["Controllers"] as? [Any] else { throw Failure.invalidPage }

        let profileName = (profile["Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let appPath = profile["App"] as? String
        let application = appPath.flatMap { Self.installedApplication(at: $0, resolve: resolveApplication) }
        var preset = Self(name: profileName.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName,
                          applicationBundleID: application?.id)
        if let appPath, !appPath.isEmpty, application == nil {
            preset.report(String(localized: "Application"),
                          String(localized: "The preset's application is unavailable. You can choose an application for this profile."))
        }
        for (index, entry) in controllers.enumerated() {
            guard let controller = entry as? [String: Any], let type = controller["Type"] as? String,
                  let actions = controller["Actions"] as? [String: Any] else {
                preset.report(String(localized: "Controller \(index + 1)"),
                              String(localized: "The controller has no readable action list."))
                continue
            }
            for slot in actions.keys.sorted() {
                guard let entry = actions[slot], !isEmptySlot(entry) else { continue }
                let source = "\(type) \(slot)"
                switch type {
                case "Keypad":
                    guard let control = keypadControls[slot] else {
                        preset.report(source, String(localized: "This slot has no matching D100H button."))
                        continue
                    }
                    preset.readKeypad(entry, control: control, source: source, resolveApplication: resolveApplication)
                case "Encoder" where slot == "0_2":
                    preset.readEncoder(entry, source: source, resolveApplication: resolveApplication)
                default:
                    preset.report(source, String(localized: "This slot has no matching D100H control."))
                }
            }
        }
        return preset
    }

    private static func dictionary(from data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func isSupportedVersion(_ value: Any) -> Bool {
        if let text = value as? String { return text == "2.0" || text == "2" }
        return (value as? Int) == 2
    }

    private static func isEmptySlot(_ value: Any) -> Bool {
        guard let entry = value as? [String: Any] else { return value is NSNull }
        return entry.isEmpty || (entry["Action"] as? String) == ""
    }

    // Calibrated against the D100H default preset bundled with Studio 3.4.16 for macOS.
    private static let keypadControls: [String: D100HControl] = [
        "0_0": .topLeft, "1_0": .topMiddle, "2_0": .topRight,
        "0_1": .upperLeft, "1_1": .upperRight, "2_1": .lowerLeft, "1_2": .lowerRight
    ]

    private static let encoderControls: [(slot: String, control: D100HControl)] = [
        ("knob_press", .dialPress), ("knob_rotate_left", .counterclockwise),
        ("knob_rotate_right", .clockwise), ("knob_hold_left", .heldCounterclockwise),
        ("knob_hold_right", .heldClockwise)
    ]

    private static let buttonCombinationAction = "com.ulanzi.ulanzideck.keylogic.combo"
    private static let buttonRotationAction = "com.ulanzi.dial.system.combo"
    private static let encoderTriggerAction = "com.ulanzi.ulanzideck.keylogic.trigger"
    private static let dialHotkeyAction = "com.ulanzi.dial.system.hotkey"

    private static let buttonCombinationOrder: [ButtonGesture?] = [nil, .doublePress, .longPress]
    private static let encoderTriggerOrder: [D100HControl] = [
        .heldCounterclockwise, .counterclockwise, .dialPress, .clockwise, .heldClockwise
    ]

    private static let hotkeyActions: Set<String> = [
        dialHotkeyAction, "com.ulanzi.ulanzideck.system.hotkey", "com.ulanzi.deck.system.hotkey"
    ]

    private mutating func readKeypad(_ value: Any, control: D100HControl, source: String,
                                     resolveApplication: (URL) -> ApplicationTarget?) {
        guard let entry = value as? [String: Any], let identifier = entry["Action"] as? String else {
            assign(value, to: control, source: source, resolveApplication: resolveApplication)
            return
        }
        switch identifier {
        case Self.buttonCombinationAction:
            guard let entries = Self.gestureActions(from: entry), entries.count <= Self.buttonCombinationOrder.count else {
                report(source, String(localized: "The button combination has no readable list of press actions."), control: control)
                return
            }
            for (value, gesture) in zip(entries, Self.buttonCombinationOrder) where !Self.isEmptySlot(value) {
                assign(value, to: control, source: source, gesture: gesture, resolveApplication: resolveApplication)
            }
        case Self.buttonRotationAction:
            let rotations: [(slot: String, gesture: ButtonGesture)] = [
                ("knob_rotate_left", .counterclockwise), ("knob_rotate_right", .clockwise)
            ]
            guard let parameters = entry["ActionParam"] as? [String: Any],
                  rotations.contains(where: { parameters[$0.slot] != nil }) else {
                report(source, String(localized: "The button and dial combination has no readable rotation directions."), control: control)
                return
            }
            for (slot, gesture) in rotations {
                guard let value = parameters[slot], !Self.isEmptyHotkey(value) else { continue }
                assign(["Action": Self.dialHotkeyAction, "ActionParam": value], to: control, source: source,
                       gesture: gesture, resolveApplication: resolveApplication)
            }
        default:
            assign(value, to: control, source: source, resolveApplication: resolveApplication)
        }
    }

    private static func gestureActions(from entry: [String: Any]) -> [Any]? {
        guard let parameters = entry["ActionParam"] as? [String: Any] else { return nil }
        if let wrapper = parameters["KEY_MULTI_INFO"] {
            return (wrapper as? [String: Any])?["Actions"] as? [Any]
        }
        // Stock Studio exports have also stored the gesture array directly in ActionParam.
        return parameters["Actions"] as? [Any]
    }

    private mutating func readEncoder(_ value: Any, source: String,
                                      resolveApplication: (URL) -> ApplicationTarget?) {
        guard let action = value as? [String: Any], let identifier = action["Action"] as? String else {
            report(source, String(localized: "The dial action has no readable action identifier."))
            return
        }
        if identifier == Self.encoderTriggerAction {
            guard let entries = Self.gestureActions(from: action), entries.count <= Self.encoderTriggerOrder.count else {
                report(source, String(localized: "The dial trigger has no readable list of press and rotation actions."))
                return
            }
            for (value, control) in zip(entries, Self.encoderTriggerOrder) where !Self.isEmptySlot(value) {
                assign(value, to: control, source: source, resolveApplication: resolveApplication)
            }
            return
        }
        guard Self.hotkeyActions.contains(identifier) else {
            report(source, Self.unsupportedAction(identifier))
            return
        }
        guard let parameters = action["ActionParam"] as? [String: Any],
              Self.encoderControls.contains(where: { parameters[$0.slot] != nil }) else {
            report(source, String(localized: "The dial action has no readable press or rotation directions."))
            return
        }
        for (slot, control) in Self.encoderControls {
            guard let value = parameters[slot], !Self.isEmptyHotkey(value) else { continue }
            let entry: [String: Any] = ["Action": identifier, "ActionParam": value]
            assign(entry, to: control, source: slot, resolveApplication: resolveApplication)
        }
        let known = Set(Self.encoderControls.map(\.slot))
        for slot in parameters.keys.sorted() where slot.hasPrefix("knob_") && !known.contains(slot) {
            report(slot, String(localized: "The dial direction is unsupported."))
        }
    }

    private static func isEmptyHotkey(_ value: Any) -> Bool {
        guard let parameters = value as? [String: Any] else { return value is NSNull }
        return parameters.isEmpty || (parameters["Hotkey"] as? String) == ""
    }

    private mutating func assign(_ value: Any, to control: D100HControl, source: String,
                                 gesture: ButtonGesture? = nil, resolveApplication: (URL) -> ApplicationTarget?) {
        let existing = if let gesture { gestures[control]?[gesture] } else { bindings[control] }
        guard existing == nil else {
            report(source, String(localized: "This control already has a mapping earlier in the preset."), control: control)
            return
        }
        do throws(ActionFailure) {
            let action: DialAction
            switch try Self.translate(value, resolveApplication: resolveApplication) {
            case .empty: return
            case .direct(let translated): action = translated
            case .macro(let groups):
                let macroName = if let gesture {
                    String(localized: "\(name) · \(control.displayName) · \(gesture.title)",
                           comment: "A generated macro name with the imported preset, control, and gesture.")
                } else {
                    String(localized: "\(name) · \(control.displayName)",
                           comment: "A generated macro name with the imported preset and control.")
                }
                let macro = DialMacro(name: macroName, groups: groups)
                macros.append(macro)
                action = .macro(macro.id)
            }
            if let gesture {
                gestures[control, default: [:]][gesture] = action
            } else {
                bindings[control] = action
            }
        } catch {
            let message = gesture.map { String(localized: "\($0.title) · \(error.message)") } ?? error.message
            report(source, message, control: control)
        }
    }

    private enum Translation {
        case empty
        case direct(DialAction)
        case macro([[MacroStep]])
    }

    private struct ActionFailure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    private static func translate(_ value: Any, inSequence: Bool = false,
                                  resolveApplication: (URL) -> ApplicationTarget?) throws(ActionFailure) -> Translation {
        guard !isEmptySlot(value) else { return .empty }
        guard let entry = value as? [String: Any], let identifier = entry["Action"] as? String else {
            throw ActionFailure(String(localized: "The slot has no readable action identifier."))
        }
        guard let kind = actionKind(identifier), !inSequence || !kind.isRoutine else {
            throw ActionFailure(unsupportedAction(identifier))
        }
        guard let parameters = entry["ActionParam"] as? [String: Any] else {
            throw ActionFailure(String(localized: "The action has no readable parameters."))
        }

        let action: DialAction?
        switch kind {
        case .hotkey:
            action = (parameters["Hotkey"] as? String).flatMap(hotkey)
        case .media:
            action = (parameters["Hotkey"] as? String).flatMap(mediaKey).map(DialAction.media)
        case .website:
            action = ((parameters["Url"] ?? parameters["URL"]) as? String)
                .flatMap(DialAction.websiteURL(from:)).map { .openWebsite($0.absoluteString) }
        case .text:
            guard let value = parameters["Text"] as? String else {
                throw ActionFailure(kind.invalidParameters)
            }
            if let enter = parameters["Enter"] {
                guard let number = enter as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                    throw ActionFailure(String(localized: "The text action has an unrecognized Return setting."))
                }
                if number.boolValue {
                    let key = DialAction.shortcut(Shortcut(keyCode: UInt16(kVK_Return), modifiers: 0, keyName: "↩"))
                    if value.isEmpty { return .direct(key) }
                    return .macro([[MacroStep(action: .text(value)), MacroStep(action: key)]])
                }
            }
            guard !value.isEmpty else { return .empty }
            action = .text(value)
        case .open:
            action = (parameters["Path"] as? String).flatMap { installedApplication(at: $0, resolve: resolveApplication) }
                .map { .openApp($0) }
        case .routine, .routineSwitch:
            return try readRoutine(parameters, alternates: kind == .routineSwitch, resolveApplication: resolveApplication)
        }
        guard let action else { throw ActionFailure(kind.invalidParameters) }
        return .direct(action)
    }

    private static func installedApplication(at path: String, resolve: (URL) -> ApplicationTarget?) -> ApplicationTarget? {
        guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
        let url = URL(fileURLWithPath: path)
        return url.pathExtension.lowercased() == "app" ? resolve(url) : nil
    }

    private static func readRoutine(_ parameters: [String: Any], alternates: Bool,
                                    resolveApplication: (URL) -> ApplicationTarget?) throws(ActionFailure) -> Translation {
        guard let options = parameters["KEY_MULTI_INFO"] as? [String: Any],
              let entries = options["Actions"] as? [Any] else { throw ActionFailure(Kind.routine.invalidParameters) }
        let groups: [[Any]]
        if alternates {
            guard let states = entries as? [[Any]], states.count == 2 else {
                throw ActionFailure(String(localized: "The switching sequence must have two readable action lists."))
            }
            groups = states
        } else {
            groups = [entries]
        }
        var translated: [[MacroStep]] = []
        for (index, group) in groups.enumerated() {
            do throws(ActionFailure) {
                translated.append(try readSteps(group, resolveApplication: resolveApplication))
            } catch {
                throw ActionFailure(alternates ? String(localized: "Sequence group \(index + 1) · \(error.message)") : error.message)
            }
        }
        return translated.allSatisfy(\.isEmpty) ? .empty : .macro(translated)
    }

    private static func readSteps(_ entries: [Any],
                                  resolveApplication: (URL) -> ApplicationTarget?) throws(ActionFailure) -> [MacroStep] {
        var steps: [MacroStep] = []
        for (index, entry) in entries.enumerated() {
            do throws(ActionFailure) {
                if let action = entry as? [String: Any], (action["Action"] as? String) == delayAction {
                    guard let options = action["ActionParam"] as? [String: Any],
                          let number = options["Value"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                          let delay = options["Value"] as? Int, MacroStep.delayRange.contains(delay) else {
                        throw ActionFailure(String(localized: "The delay must be a whole number from 0 to 60,000 milliseconds."))
                    }
                    if delay > 0 { steps.append(MacroStep(delayMilliseconds: delay)) }
                    continue
                }
                switch try translate(entry, inSequence: true, resolveApplication: resolveApplication) {
                case .empty: break
                case .direct(let action): steps.append(MacroStep(action: action))
                case .macro(let groups):
                    if let first = groups.first { steps.append(contentsOf: first) } // Text followed by Return.
                }
            } catch {
                throw ActionFailure(String(localized: "Sequence step \(index + 1) · \(error.message)"))
            }
        }
        guard steps.dropLast().allSatisfy({ $0.action.kind != .openApp && $0.action.kind != .openWebsite }) else {
            throw ActionFailure(String(localized: "An Open or Website action must be the last step of a sequence."))
        }
        return steps
    }

    private mutating func report(_ source: String, _ message: String, control: D100HControl? = nil) {
        issues.append(Issue(control: control, source: source, message: message))
    }

    private enum Kind: String {
        case hotkey, media = "multimedia", website, text, open, routine, routineSwitch

        var isRoutine: Bool { self == .routine || self == .routineSwitch }

        var invalidParameters: String {
            switch self {
            case .hotkey: String(localized: "The shortcut contains an unrecognized key or modifier.")
            case .media: String(localized: "The media action is unsupported.")
            case .website: String(localized: "The website action needs a valid HTTP or HTTPS URL.")
            case .text: String(localized: "The text action has no readable text.")
            case .open: String(localized: "Open can import an installed macOS application. Choose the application after import.")
            case .routine, .routineSwitch: String(localized: "The sequence has no readable action list.")
            }
        }
    }

    private static let routineAction = "com.ulanzi.ulanzideck.multiactions.routine"
    private static let routineSwitchAction = "com.ulanzi.ulanzideck.multiactions.routine2"
    private static let delayAction = "com.ulanzi.ulanzideck.multiactions.delay"

    private static func actionKind(_ identifier: String) -> Kind? {
        if hotkeyActions.contains(identifier) { return .hotkey }
        if identifier == routineAction { return .routine }
        if identifier == routineSwitchAction { return .routineSwitch }
        for prefix in ["com.ulanzi.ulanzideck.system.", "com.ulanzi.deck.system."] where identifier.hasPrefix(prefix) {
            let kind = Kind(rawValue: String(identifier.dropFirst(prefix.count)))
            return kind?.isRoutine == true ? nil : kind
        }
        return nil
    }

    private static func unsupportedAction(_ identifier: String) -> String {
        let displayID = identifier.prefix(160)
        switch identifier {
        case encoderTriggerAction, buttonCombinationAction, buttonRotationAction, routineAction, routineSwitchAction, delayAction:
            return String(localized: "This Studio action cannot be used in this position (\(displayID)).")
        case "com.ulanzi.ulanzideck.multiactions.random":
            return String(localized: "This Studio action is unsupported (\(displayID)).")
        default:
            return String(localized: "This Studio or plugin action is unsupported (\(displayID)).")
        }
    }

    private static func mediaKey(_ value: String) -> MediaKey? {
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "play_pause": .playPause
        case "next_track": .next
        case "prev_track": .previous
        case "volumn_down", "volume_down": .volumeDown
        case "volumn_up", "volume_up": .volumeUp
        case "volumn_mute", "volume_mute": .mute
        default: nil
        }
    }

    private static func hotkey(_ value: String) -> DialAction? {
        if let media = mediaKey(value) { return .media(media) }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        var key = trimmed[...]
        var modifiers: KeyboardModifiers = []
        while let match = KeyboardModifiers.choices.first(where: { key.hasPrefix($0.symbol) }) {
            modifiers.insert(match.flag)
            key = key.dropFirst(match.symbol.count).drop(while: \.isWhitespace)
        }

        // Studio on Windows writes names separated by plus signs. On macOS it uses modifier glyphs.
        while let plus = key.firstIndex(of: "+"), plus != key.startIndex {
            let word = key[..<plus].trimmingCharacters(in: .whitespaces).lowercased()
            guard let modifier = namedModifiers[word] else { break }
            modifiers.insert(modifier)
            key = key[key.index(after: plus)...].drop(while: \.isWhitespace)
        }

        let keyName = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = keyName.lowercased()
        let name = keyAliases[lower] ?? lower
        let match = Shortcut.specialKeys.first { name == $0.name.lowercased() || name == $0.label.lowercased() }
            .map { (code: $0.code, label: $0.label) }
            ?? Shortcut.functionKeys.first { name == $0.label.lowercased() }
            ?? ansiKeys[name].map { (code: $0, label: keyName.uppercased()) }
        guard let match else { return nil }
        return .shortcut(Shortcut(keyCode: UInt16(match.code), modifiers: modifiers.rawValue, keyName: match.label))
    }

    private static let namedModifiers: [String: KeyboardModifiers] = [
        "alt": .option, "option": .option, "ctrl": .control, "control": .control,
        "shift": .shift, "cmd": .command, "command": .command
    ]

    private static let keyAliases: [String: String] = [
        "backspace": "delete", "del": "forward delete",
        "left": "left arrow", "right": "right arrow", "up": "up arrow", "down": "down arrow",
        "pgup": "page up", "pgdown": "page down", "pgdn": "page down"
    ]

    private static let ansiKeys: [String: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
        "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
        "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
        "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
        "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
        "\\": kVK_ANSI_Backslash, ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, "`": kVK_ANSI_Grave,
        ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash
    ]

    enum Failure: LocalizedError {
        case invalidProfile
        case unsupportedDevice(String)
        case unsupportedVersion
        case invalidPage

        var errorDescription: String? {
            switch self {
            case .invalidProfile: String(localized: "The Ulanzi Studio preset has no readable device manifest.")
            case .unsupportedDevice(let device): String(localized: "This preset is for \(device.prefix(100)). Choose a D100H preset.")
            case .unsupportedVersion: String(localized: "This Ulanzi Studio preset version is unsupported.")
            case .invalidPage: String(localized: "The Ulanzi Studio preset has no readable D100H page.")
            }
        }
    }
}
