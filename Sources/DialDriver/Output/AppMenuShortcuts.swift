import AppKit
import ApplicationServices
import Carbon

enum AppMenuShortcuts {
    private enum MenuAttribute: String, CaseIterable {
        case role = "AXRole"
        case title = "AXTitle"
        case enabled = "AXEnabled"
        case children = "AXChildren"
        case identifier = "AXIdentifier"
        case primaryElement = "AXMenuItemPrimaryUIElement"
        case character = "AXMenuItemCmdChar"
        case virtualKey = "AXMenuItemCmdVirtualKey"
        case glyph = "AXMenuItemCmdGlyph"
        case modifiers = "AXMenuItemCmdModifiers"
    }

    private static let attributes = MenuAttribute.allCases.map(\.rawValue) as CFArray
    private static let messagingTimeout: Float = 0.1
    private static let dynamicMenus: Set<String> = [
        "openrecent", "recentdocuments", "recentfiles", "recentprojects", "nsrecentdocumentsmenu",
        "bookmarksbar", "favoritesbar", "allbookmarks", "recentlyclosed", "recentlyvisited"
    ]

    static func read(bundleID: String) -> DriverResponse {
        guard AppShortcutLookup.isValidBundleID(bundleID), !SharedDriverSettings.ownsBundleID(bundleID) else {
            return DriverResponse(error: String(localized: "Choose an application to look up its shortcuts."))
        }
        let exact = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        let candidates = exact.isEmpty ? NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier?.caseInsensitiveCompare(bundleID) == .orderedSame
        } : exact
        let running = candidates
            .filter { !$0.isTerminated && $0.activationPolicy != .prohibited }
        guard let application = running.first(where: \.isActive) ?? running.first(where: \.isFinishedLaunching) ?? running.first else {
            return DriverResponse(error: String(localized: "The selected app isn’t running."))
        }
        guard AXIsProcessTrusted() else {
            return DriverResponse(error: String(localized: "Allow Accessibility access for Dial OSS Driver to read app menus."))
        }

        let app = AXUIElementCreateApplication(application.processIdentifier)
        _ = AXUIElementSetMessagingTimeout(app, messagingTimeout)
        guard let menuBar = element(attribute(kAXMenuBarAttribute, on: app)) else {
            return DriverResponse(error: String(localized: "The selected app’s menus weren’t available."))
        }

        _ = AXUIElementSetMessagingTimeout(menuBar, messagingTimeout)
        guard let menus = attribute(kAXChildrenAttribute, on: menuBar) as? [AXUIElement] else {
            return DriverResponse(error: String(localized: "The selected app’s menus weren’t available."))
        }
        let source = AppShortcutSource(kind: .liveMenu, title: application.localizedName ?? bundleID, url: nil)
        let layout = AppShortcutKeyboardLayout.current()
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(2)
        var pending = menus.reversed().map { (node: $0, path: [String](), depth: 0) }
        var matches: [AppShortcutMatch] = []
        var inspected = 0
        var incomplete = false

        while let entry = pending.popLast() {
            guard clock.now < deadline, inspected < 1600, matches.count < 600 else {
                incomplete = true
                break
            }
            inspected += 1
            guard entry.depth < 12 else { continue }
            _ = AXUIElementSetMessagingTimeout(entry.node, messagingTimeout)
            var values: CFArray?
            let result = AXUIElementCopyMultipleAttributeValues(entry.node, attributes, [], &values)
            guard result == .success, let values = values as? [AnyObject] else {
                incomplete = true
                continue
            }
            let fields = Dictionary(uniqueKeysWithValues: zip(MenuAttribute.allCases, values))
            let role = fields[.role] as? String
            guard role == kAXMenuBarItemRole || role == kAXMenuRole || role == kAXMenuItemRole else { continue }
            let title = (fields[.title] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let children = fields[.children] as? [AXUIElement] ?? []
            guard !isDynamicMenu(title: title, identifier: fields[.identifier] as? String,
                                 role: role, hasChildren: !children.isEmpty) else { continue }

            if role == kAXMenuItemRole, !title.isEmpty, title.count <= 150,
               let shortcut = shortcut(from: fields, layout: layout),
               !isDocumentWindowItem(fields[.primaryElement]) {
                let match = AppShortcutMatch(command: title, menuPath: entry.path, shortcut: shortcut, source: source,
                                             isEnabled: (fields[.enabled] as? NSNumber)?.boolValue)
                if !matches.contains(match) { matches.append(match) }
            }

            guard !children.isEmpty else { continue }
            let addsTitle = !title.isEmpty && (role != kAXMenuRole || entry.path.isEmpty)
            let path = addsTitle ? entry.path + [String(title.prefix(100))] : entry.path
            pending.append(contentsOf: children.reversed().map { ($0, path, entry.depth + 1) })
        }
        let error = incomplete ? String(localized: "Some of the selected app’s menu shortcuts couldn’t be read.") : nil
        return DriverResponse(error: error, appMenuShortcuts: matches)
    }

    private static func isDynamicMenu(title: String, identifier: String?, role: String?, hasChildren: Bool) -> Bool {
        guard hasChildren, role == kAXMenuItemRole else { return false }
        return [title, identifier ?? ""].contains { value in
            let name = value.lowercased().filter(\.isLetter)
            return dynamicMenus.contains(name) || name.hasSuffix("recentdocumentsmenu")
        }
    }

    private static func isDocumentWindowItem(_ value: AnyObject?) -> Bool {
        guard let window = element(value) else { return false }
        _ = AXUIElementSetMessagingTimeout(window, messagingTimeout)
        return attribute(kAXRoleAttribute, on: window) as? String == kAXWindowRole
    }

    private static func element(_ value: AnyObject?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func attribute(_ name: String, on node: AXUIElement) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func shortcut(from fields: [MenuAttribute: AnyObject], layout: AppShortcutKeyboardLayout?) -> Shortcut? {
        guard let encodedModifiers = (fields[.modifiers] as? NSNumber)?.uint32Value else { return nil }
        let axModifiers = AXMenuItemModifiers(rawValue: encodedModifiers)
        let supported: AXMenuItemModifiers = [.noCommand, .control, .option, .shift]
        guard supported.isSuperset(of: axModifiers) else { return nil }
        var flags: NSEvent.ModifierFlags = axModifiers.contains(.noCommand) ? [] : .command
        if axModifiers.contains(.control) { flags.insert(.control) }
        if axModifiers.contains(.option) { flags.insert(.option) }
        if axModifiers.contains(.shift) { flags.insert(.shift) }

        let character = (fields[.character] as? String) ?? ""
        let virtualKey = (fields[.virtualKey] as? NSNumber)?.intValue
        let glyph = (fields[.glyph] as? NSNumber)?.intValue
        let keyLabel = character.unicodeScalars.allSatisfy {
            !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .privateUse
        } && !character.isEmpty ? character.uppercased() : nil

        if let virtualKey, 0..<128 ~= virtualKey,
           let label = Shortcut.menuKeyNames[virtualKey] ?? keyLabel {
            return Shortcut(keyCode: UInt16(virtualKey), modifiers: UInt64(flags.rawValue), keyName: label)
        }
        if let glyph, let code = glyphKeyCodes[glyph] {
            return Shortcut(keyCode: UInt16(code), modifiers: UInt64(flags.rawValue), keyName: Shortcut.menuKeyNames[code] ?? "Key \(code)")
        }
        guard let keyLabel else { return nil }
        guard let key = layout?.key(for: keyLabel, flags: flags) else { return nil }
        return Shortcut(keyCode: key.code, modifiers: UInt64(key.flags.rawValue), keyName: keyLabel)
    }

    private static let glyphKeyCodes: [Int: Int] = {
        var keys = [
            kMenuTabRightGlyph: kVK_Tab, kMenuTabLeftGlyph: kVK_Tab, kMenuEnterGlyph: kVK_ANSI_KeypadEnter,
            kMenuSpaceGlyph: kVK_Space, kMenuDeleteRightGlyph: kVK_ForwardDelete, kMenuDeleteLeftGlyph: kVK_Delete,
            kMenuReturnGlyph: kVK_Return, kMenuReturnR2LGlyph: kVK_Return, kMenuNonmarkingReturnGlyph: kVK_Return,
            kMenuEscapeGlyph: kVK_Escape, kMenuClearGlyph: kVK_ANSI_KeypadClear, kMenuPageUpGlyph: kVK_PageUp,
            kMenuLeftArrowGlyph: kVK_LeftArrow, kMenuRightArrowGlyph: kVK_RightArrow, kMenuHelpGlyph: kVK_Help,
            kMenuUpArrowGlyph: kVK_UpArrow, kMenuDownArrowGlyph: kVK_DownArrow, kMenuPageDownGlyph: kVK_PageDown,
            kMenuNorthwestArrowGlyph: kVK_Home, kMenuSoutheastArrowGlyph: kVK_End
        ]
        let functionGlyphs = Array(kMenuF1Glyph...kMenuF12Glyph) + Array(kMenuF13Glyph...kMenuF15Glyph)
            + Array(kMenuF16Glyph...kMenuF19Glyph)
        for (index, glyph) in functionGlyphs.enumerated() {
            keys[glyph] = Shortcut.menuKeyNames.first(where: { $0.value == "F\(index + 1)" })?.key
        }
        return keys
    }()
}
