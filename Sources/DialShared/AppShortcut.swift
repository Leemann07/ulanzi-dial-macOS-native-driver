import AppKit
import Carbon.HIToolbox

struct AppShortcutSource: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case liveMenu, bundledHelp, standardMacOS
    }

    let kind: Kind
    let title: String
    let url: URL?
}

struct AppShortcutMatch: Codable, Equatable, Sendable {
    let command: String
    let menuPath: [String]?
    let shortcut: Shortcut
    let source: AppShortcutSource
    var isEnabled: Bool? = nil
    var bundleIdentifier: String? = nil
    var keyboardInputSourceID: String? = nil
}

enum StandardMacOSShortcuts {
    private static let commands = [
        ("Copy", "⌘C"), ("Cut", "⌘X"), ("Paste", "⌘V"), ("Undo", "⌘Z"),
        ("Redo", "⇧⌘Z"), ("Select All", "⌘A"), ("Save", "⌘S"), ("Close", "⌘W"),
    ]

    static let titles = commands.map(\.0)

    static func matches(layout: AppShortcutKeyboardLayout? = .current()) -> [AppShortcutMatch] {
        let keyboard = DocumentedShortcutKeyboard(layout: layout)
        let inputSourceID = AppShortcutKeyboardLayout.currentInputSourceID()
        let source = AppShortcutSource(kind: .standardMacOS, title: "Keyboard shortcuts on your Mac",
                                       url: URL(string: "https://support.apple.com/guide/mac-help/keyboard-shortcuts-mchlgtd_kbd01/mac"))
        return commands.compactMap { title, keys in
            keyboard.parse(keys).map { AppShortcutMatch(command: title, menuPath: nil, shortcut: $0,
                                                       source: source, keyboardInputSourceID: inputSourceID) }
        }
    }

    static func isTitle(_ title: String, of match: AppShortcutMatch) -> Bool {
        AppShortcutLookup.words(in: title) == AppShortcutLookup.words(in: match.command)
    }
}

struct AppShortcutLookupResult: Codable, Sendable {
    let bundleID: String
    let query: String
    let matches: [AppShortcutMatch]
    let liveMenuStatus: String?
}

struct AppShortcutSearchResult: Codable, Sendable {
    let bundleID: String
    let terms: [String]
    let matches: [AppShortcutMatch]
    let liveMenuStatus: String?
}

struct AppShortcutKeyboardLayout: Equatable, Sendable {
    private static let command = UInt32(cmdKey >> 8)
    private static let shift = UInt32(shiftKey >> 8)
    private static let option = UInt32(optionKey >> 8)
    private static let printableCodes = Set(Shortcut.ansiPrintableKeyCodes.values)
        .union([kVK_ISO_Section, kVK_JIS_Yen, kVK_JIS_Underscore, kVK_Space]).sorted()
    private let characters: [UInt32: [String: UInt16]]

    static func current() -> Self? {
        // Carbon's input-source queries must run on the main thread in an AppKit app.
        let snapshot = Thread.isMainThread ? inputSource() : DispatchQueue.main.sync(execute: inputSource)
        guard let (data, keyboardType) = snapshot else { return nil }
        return Self(characters: mapCharacters(data: data, keyboardType: keyboardType))
    }

    static func currentInputSourceID() -> String? {
        func read() -> String? {
            guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
                  let identifier = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
            return Unmanaged<CFString>.fromOpaque(identifier).takeUnretainedValue() as String
        }
        return Thread.isMainThread ? read() : DispatchQueue.main.sync(execute: read)
    }

    func key(for label: String, flags: NSEvent.ModifierFlags) -> (code: UInt16, flags: NSEvent.ModifierFlags)? {
        let commandState = flags.contains(.command) ? Self.command : 0
        let explicitState = flags.contains(.shift) ? commandState | Self.shift : commandState
        let optionState = flags.contains(.option) ? Self.option : 0
        let character = label.precomposedStringWithCanonicalMapping.uppercased()
        // Menu items and documentation can give the unshifted label with an explicit Shift
        // modifier or a shifted punctuation label without Shift.
        for state in [explicitState, commandState, explicitState | optionState, commandState | Self.shift] {
            if let code = characters[state]?[character] {
                let resolved = state & Self.shift != 0 ? flags.union(.shift) : flags
                return (code, resolved)
            }
        }
        return nil
    }

    private static func inputSource() -> (Data, UInt32)? {
        let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        let asciiSource = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
        for layout in [source, asciiSource].compactMap({ $0 }) {
            if let property = TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData) {
                let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
                return (data, UInt32(LMGetKbdType()))
            }
        }
        return nil
    }

    private static func mapCharacters(data: Data, keyboardType: UInt32) -> [UInt32: [String: UInt16]] {
        data.withUnsafeBytes { bytes in
            guard let keyboard = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return [:] }
            let states = [0, shift, option, shift | option, command, command | shift, command | option, command | shift | option]
            var characters: [UInt32: [String: UInt16]] = [:]
            var buffer = [UniChar](repeating: 0, count: 8)
            for state in states {
                var keys: [String: UInt16] = [:]
                for rawCode in printableCodes {
                    let code = UInt16(rawCode)
                    var deadKey: UInt32 = 0
                    var length = 0
                    let status = UCKeyTranslate(keyboard, code, UInt16(kUCKeyActionDown), state,
                                                keyboardType, OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                                &deadKey, buffer.count, &length, &buffer)
                    guard status == noErr, length > 0 else { continue }
                    let character = String(decoding: buffer.prefix(length), as: UTF16.self)
                        .precomposedStringWithCanonicalMapping.uppercased()
                    if keys[character] == nil { keys[character] = code }
                }
                characters[state] = keys
            }
            return characters
        }
    }
}
