import AppKit
import Carbon.HIToolbox
import Foundation

enum AppShortcutDocumentation {
    static func referenceURLs(bundleID: String) -> [URL] {
        guard let app = installedApp(bundleID: bundleID) else { return [] }
        return AppShortcutGuideOrigins.urls(for: app, helpRoot: helpRoot(for: app))
    }

    static func lookUp(bundleID: String, query: String) async -> [AppShortcutMatch] {
        await documentedMatches(bundleID: bundleID, query: query)
    }

    static func catalog(bundleID: String) async -> [AppShortcutMatch] {
        await documentedMatches(bundleID: bundleID, query: nil)
    }

    private static func documentedMatches(bundleID: String, query: String?) async -> [AppShortcutMatch] {
        guard !Task.isCancelled, let app = installedApp(bundleID: bundleID),
              let root = helpRoot(for: app) else { return [] }
        let layout = await MainActor.run { AppShortcutKeyboardLayout.current() }
        let matches = bundledMatches(in: root, app: app, layout: layout)
        if let query { return AppShortcutLookup.rankedMatches(matches, query: query) }
        var catalog: [AppShortcutMatch] = []
        for match in matches {
            guard !catalog.contains(where: {
                $0.command == match.command && $0.menuPath == match.menuPath && $0.shortcut == match.shortcut
            }) else { continue }
            catalog.append(match)
            if catalog.count == 60 { break }
        }
        return catalog
    }

    private static func installedApp(bundleID: String) -> Bundle? {
        guard AppShortcutLookup.isValidBundleID(bundleID),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return Bundle(url: url)
    }

    private static let fileLimit = 768 * 1024
    private static let pageLimit = 4 * 1024 * 1024

    static func helpRoot(for app: Bundle) -> URL? {
        guard let folder = app.object(forInfoDictionaryKey: "CFBundleHelpBookFolder") as? String,
              !folder.isEmpty, folder == (folder as NSString).lastPathComponent, folder != ".", folder != "..",
              let resources = app.resourceURL?.resolvingSymlinksInPath() else { return nil }

        let root = (app.url(forResource: folder, withExtension: nil) ?? resources.appendingPathComponent(folder))
            .resolvingSymlinksInPath()
        return root.path.hasPrefix(resources.path + "/") ? root : nil
    }

    static func bundledMatches(in root: URL, app: Bundle, layout: AppShortcutKeyboardLayout?) -> [AppShortcutMatch] {
        guard let files = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]
        ) else { return [] }

        let localizations = Bundle(url: root)?.localizations ?? app.localizations
        let preferred = Set(Bundle.preferredLocalizations(from: localizations) + ["Base", "en", "en-US", "English"])
        var pages: [URL] = []
        for case let file as URL in files.prefix(3_000) {
            if Task.isCancelled { return [] }
            if file.pathExtension == "lproj", !preferred.contains(file.deletingPathExtension().lastPathComponent) {
                files.skipDescendants()
                continue
            }
            guard ["html", "htm", "xhtml"].contains(file.pathExtension.lowercased()) else { continue }
            let resolved = file.resolvingSymlinksInPath()
            guard resolved.path.hasPrefix(root.path + "/"),
                  let metadata = try? resolved.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  metadata.isRegularFile == true, let size = metadata.fileSize, (1...fileLimit).contains(size) else { continue }
            pages.append(resolved)
        }

        let priorityNames = ["shortcut", "keyboard", "hotkey", "key-command", "tastatur", "raccourci", "atajo"]
        let candidates = pages.sorted { lhs, rhs in
            let left = lhs.lastPathComponent.lowercased()
            let right = rhs.lastPathComponent.lowercased()
            let leftPriority = priorityNames.contains(where: left.contains)
            let rightPriority = priorityNames.contains(where: right.contains)
            return leftPriority == rightPriority ? lhs.path < rhs.path : leftPriority
        }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        var results: [AppShortcutMatch] = []
        var bytesRead = 0
        for page in candidates.prefix(100) {
            guard !Task.isCancelled, clock.now < deadline, bytesRead < pageLimit else { break }
            guard let html = try? Data(contentsOf: page), html.count <= fileLimit else { continue }
            bytesRead += html.count
            results.append(contentsOf: matches(in: html, layout: layout))
        }
        return results
    }

    /// Read only command and shortcut fields. HTML never reaches a model or a web view.
    static func matches(in html: Data, layout: AppShortcutKeyboardLayout? = nil) -> [AppShortcutMatch] {
        guard html.count <= pageLimit,
              let markup = String(data: html, encoding: .utf8) ?? String(data: html, encoding: .windowsCP1252) else { return [] }
        guard let document = try? XMLDocument(xmlString: affinityMacMarkup(markup),
                                              options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
              let root = document.rootElement() else { return [] }
        let title = clean((try? root.nodes(forXPath: "./head/title"))?.first?.stringValue ?? "")
        let sourceTitle = title.isEmpty ? String(localized: "Keyboard Shortcuts") : String(title.prefix(180))
        let source = AppShortcutSource(kind: .bundledHelp, title: sourceTitle, url: nil)
        var matches: [AppShortcutMatch] = []
        var seen: Set<String> = []
        let keyboard = DocumentedShortcutKeyboard(layout: layout)

        func append(_ title: String, keys: String, path: [String]? = nil) {
            let command = clean(title)
            guard !command.isEmpty, command.count <= 240, keys.count <= 300 else { return }
            let alternatives = keys.components(separatedBy: "\n").flatMap { $0.components(separatedBy: " or ") }
                .map(clean).filter { !$0.isEmpty }
            // A combined row can list opposing commands with two shortcuts. It needs a distinct row per command.
            if alternatives.count > 1, command.contains(" or ") { return }
            for alternative in alternatives.prefix(8) {
                guard let shortcut = keyboard.parse(alternative) else { continue }
                let id = "\(command)\n\(path?.joined(separator: "\n") ?? "")\n\(shortcut.keyCode)\n\(shortcut.modifiers)"
                guard seen.insert(id).inserted else { continue }
                matches.append(.init(command: command, menuPath: path, shortcut: shortcut, source: source))
            }
        }

        for table in ((try? root.nodes(forXPath: ".//table")) ?? []).prefix(200) {
            let heading = (try? table.nodes(forXPath: "preceding::*[self::h2 or self::h3 or self::h4][1]"))?.first
            let headingText = clean(heading?.stringValue ?? "")
            let context = headingText.isEmpty || headingText.count > 100 ? nil : headingText
            var macColumn: Int?
            var commandColumn = 0
            var sharedColumn: Int?
            var platformsInHeaders = false
            let rows = (try? table.nodes(forXPath: "./tr | ./thead/tr | ./tbody/tr | ./tfoot/tr")) ?? []
            for row in rows.prefix(1_500) {
                let cells = ((try? row.nodes(forXPath: "./th | ./td")) ?? []).compactMap { $0 as? XMLElement }
                guard cells.count >= 2 else { continue }
                let headers = cells.map { clean(text(in: $0)).lowercased() }
                if let index = headers.firstIndex(where: isMacHeader) {
                    macColumn = index
                    commandColumn = headers.firstIndex(of: "command") ?? headers.firstIndex(of: "action") ?? 0
                    platformsInHeaders = true
                    continue
                }
                if headers.contains(where: { $0.contains("windows") }) && (row.parent?.name == "thead" || cells.allSatisfy { $0.name == "th" }) {
                    platformsInHeaders = true
                    continue
                }
                if let index = headers.firstIndex(where: isShortcutHeader) {
                    sharedColumn = index
                    // Apple guides with both Action and Command use the more searchable Command field.
                    commandColumn = headers.firstIndex(of: "command") ?? headers.firstIndex(of: "action") ?? 0
                    continue
                }
                guard let keyColumn = macColumn ?? (platformsInHeaders ? nil : sharedColumn),
                      keyColumn < cells.count, commandColumn < cells.count, keyColumn != commandColumn else { continue }
                let command = text(in: cells[commandColumn])
                let description = commandColumn == 0 || keyColumn == 0 ? nil : clean(text(in: cells[0]))
                append(command, keys: macKeyVariant(text(in: cells[keyColumn])), path: (description ?? context).map { [$0] })
            }
        }

        // Help books can use definition lists with explicit keyboard markup instead of a shortcut table.
        let terms = (try? root.nodes(forXPath: ".//dt[following-sibling::*[1][self::dd][.//kbd]]")) ?? []
        for term in terms.prefix(200) {
            let keyElements = (try? term.nodes(forXPath: "following-sibling::*[1]//kbd")) ?? []
            append(text(in: term), keys: keyElements.map(text(in:)).joined(separator: "+"))
        }

        // Recognize help prose that explicitly pairs a menu path with its keyboard shortcut.
        let paragraphs = (try? root.nodes(forXPath: ".//p[contains(., '|')]")) ?? []
        for paragraph in paragraphs.prefix(400) {
            let prose = clean(text(in: paragraph))
            guard prose.utf8.count <= 2_048 else { continue }
            for match in menuShortcutPattern.matches(in: prose, range: NSRange(prose.startIndex..., in: prose)) {
                guard let pathRange = Range(match.range(at: 1), in: prose),
                      let keyRange = Range(match.range(at: 2), in: prose) else { continue }
                let path = prose[pathRange].split(separator: "|").map { clean(String($0)) }
                guard let command = path.last, path.count > 1 else { continue }
                append(command, keys: String(prose[keyRange]), path: Array(path.dropLast()))
            }
        }
        return matches
    }

    private static func isMacHeader(_ text: String) -> Bool {
        let label = text.split { !$0.isLetter }.joined(separator: " ")
        let platforms = ["mac", "macos", "mac os", "mac os x", "os x", "macintosh"]
        return platforms.contains { platform in
            label == platform || label == "shortcut \(platform)" || label == "\(platform) shortcut"
                || label == "\(platform) shortcuts"
        }
    }

    private static func isShortcutHeader(_ text: String) -> Bool {
        ["shortcut", "shortcut or gesture", "keyboard shortcut", "keyboard shortcuts", "key", "keys"].contains(text)
    }

    private static func macKeyVariant(_ text: String) -> String {
        let label = clean(text)
        let unwrapped = label.hasSuffix(")") ? String(label.dropLast()) : label
        guard let suffix = unwrapped.range(of: " for macOS", options: [.caseInsensitive, .anchored, .backwards]) else {
            return text
        }
        let keys = unwrapped[..<suffix.lowerBound]
        if let separator = keys.lastIndex(where: { $0 == "(" || $0 == "/" }) {
            return clean(String(keys[keys.index(after: separator)...]))
        }
        return clean(String(keys))
    }

    private static let menuShortcutPattern = try! NSRegularExpression(
        pattern: #"\b(?:choose|select(?:ing)?)\s+((?:[^|,.;]{1,80}\s+\|\s+){1,3}[^|,.;]{1,80}?)\s*[,–—-]\s*or\s+(?:hit(?:ting)?|press(?:ing)?|use|using)\s+(?:(?:its|the)\s+)?keyboard shortcut\s*,?\s*((?:[⌃⌥⇧⌘]\s*)*(?:F[0-9]{1,2}|[a-z0-9⎋⏎↩↵⇥↹←→↑↓⌫⌦]))(?=[\s.,;!?()]|$)"#,
        options: .caseInsensitive
    )

    private static func clean(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func text(in node: XMLNode) -> String {
        if let element = node as? XMLElement {
            let platform = (element.attribute(forName: "class")?.stringValue ?? "").lowercased()
            let classes = platform.components(separatedBy: .whitespacesAndNewlines)
            if classes.contains(where: { ["win", "windows", "win-only", "windows-only", "platform-win", "platform-windows", "ipad", "ipad-only"].contains($0) }) {
                return ""
            }
            switch element.name?.lowercased() {
            case "script", "style", "sup", "x-win32": return ""
            case "br": return "\n"
            case "img": return element.attribute(forName: "alt")?.stringValue ?? ""
            default: break
            }
        }
        guard let children = node.children else { return node.kind == .text ? node.stringValue ?? "" : "" }
        let contents = children.map(text(in:)).joined()
        return ["p", "li"].contains(node.name?.lowercased()) ? contents + "\n" : contents
    }

    private static let affinityGlyphs: [String: String] = [
        "cmd-tag": "⌘", "alt-tag": "⌥", "ctrl-tag": "⌃", "shift-tag": "⇧", "fn-tag": "Fn+",
        "left-tag": "←", "right-tag": "→", "up-tag": "↑", "down-tag": "↓", "spacebar-tag": "Space",
        "tab-tag": "Tab", "return-tag": "Return", "esc-tag": "Esc", "backspace-tag": "⌫",
    ]

    private static func affinityMacMarkup(_ markup: String) -> String {
        guard markup.contains("<x-osx>") else { return markup }
        // HTML tidy drops custom wrappers and empty spans. Preserve the Mac variants and render the glyph labels first.
        var result = markup.replacingOccurrences(
            of: "<x-win32\\b[^>]*>[\\s\\S]*?</x-win32\\s*>", with: "", options: .regularExpression
        )
        for (key, glyph) in affinityGlyphs {
            result = result.replacingOccurrences(of: "<span class=\"key \(key.uppercased())\"></span>", with: glyph)
        }
        return result
    }
}

struct DocumentedShortcutKeyboard {
    let layout: AppShortcutKeyboardLayout?

    private static let modifierPrefixes: [(String, NSEvent.ModifierFlags)] = [
        ("command", .command), ("cmd", .command), ("⌘", .command), ("option", .option), ("opt", .option), ("alt", .option), ("⌥", .option),
        ("control", .control), ("ctrl", .control), ("⌃", .control), ("shift", .shift), ("⇧", .shift),
    ]

    private static let names: [String: Int] = {
        var result = Dictionary(uniqueKeysWithValues: Shortcut.menuKeyNames.map { ($0.value.lowercased(), $0.key) })
        result.merge(Shortcut.specialKeys.map { ($0.name.lowercased(), $0.code) }) { label, _ in label }
        result.merge([
            "escape": kVK_Escape, "⎋": kVK_Escape, "⏎": kVK_Return, "↩": kVK_Return, "↵": kVK_Return,
            "enter": kVK_Return, "⇥": kVK_Tab, "↹": kVK_Tab, "space bar": kVK_Space, "spacebar": kVK_Space,
            "delete": kVK_Delete, "backspace": kVK_Delete, "forward delete": kVK_ForwardDelete,
            "page up": kVK_PageUp, "page down": kVK_PageDown, "left arrow": kVK_LeftArrow, "right arrow": kVK_RightArrow,
            "up arrow": kVK_UpArrow, "down arrow": kVK_DownArrow,
        ]) { _, documented in documented }
        return result
    }()

    private static let punctuation: [String: String] = [
        "hyphen": "-", "minus": "-", "minus sign": "-", "plus": "+", "plus sign": "+", "equal sign": "=",
        "left bracket": "[", "right bracket": "]", "backslash": "\\", "slash": "/", "forward slash": "/",
        "semicolon": ";", "apostrophe": "'", "’": "'", "‘": "'", "comma": ",", "period": ".", "backtick": "`",
        "grave accent": "`", "question mark": "?", "tilde": "~", "–": "-", "−": "-",
    ]

    private static let keypad: [String: Int] = [
        "enter": kVK_ANSI_KeypadEnter, "return": kVK_ANSI_KeypadEnter, "0": kVK_ANSI_Keypad0,
        "1": kVK_ANSI_Keypad1, "2": kVK_ANSI_Keypad2, "3": kVK_ANSI_Keypad3, "4": kVK_ANSI_Keypad4,
        "5": kVK_ANSI_Keypad5, "6": kVK_ANSI_Keypad6, "7": kVK_ANSI_Keypad7, "8": kVK_ANSI_Keypad8,
        "9": kVK_ANSI_Keypad9, ".": kVK_ANSI_KeypadDecimal, "+": kVK_ANSI_KeypadPlus,
        "-": kVK_ANSI_KeypadMinus, "*": kVK_ANSI_KeypadMultiply, "/": kVK_ANSI_KeypadDivide, "=": kVK_ANSI_KeypadEquals,
    ]

    func parse(_ text: String) -> Shortcut? {
        var key = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var modifiers: NSEvent.ModifierFlags = []
        if key.hasPrefix("press ") { key = String(key.dropFirst(6)) }
        for _ in Self.modifierPrefixes.indices {
            guard let (prefix, modifier) = Self.modifierPrefixes.first(where: { prefix, _ in
                guard key.hasPrefix(prefix), let next = key.dropFirst(prefix.count).first else { return false }
                return prefix.count == 1 || [" ", "+", "-", "–"].contains(next)
            }) else { break }
            guard !modifiers.contains(modifier) else { return nil }
            modifiers.insert(modifier)
            key = key.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if key.count > 1, let separator = key.first, ["+", "-", "–"].contains(separator) {
                key = key.dropFirst().trimmingCharacters(in: .whitespaces)
            }
        }
        if key.hasSuffix(" key"), key.count > 4 {
            key = String(key.dropLast(4))
        }
        // Keep punctuation as the key when a table adds a human-readable parenthetical label.
        let keypad = key.contains("numeric keypad") || key.hasPrefix("keypad ") || key.hasPrefix("numpad ")
        if let range = key.range(of: " on the numeric keypad") {
            key = String(key[..<range.lowerBound])
        }
        if key.hasPrefix("keypad ") || key.hasPrefix("numpad ") {
            key = String(key.dropFirst(7))
        }
        if let index = key.range(of: " ("), key.hasSuffix(")") {
            let leading = String(key[..<index.lowerBound])
            let aside = String(key[index.upperBound..<key.index(before: key.endIndex)])
            if aside.hasPrefix("on the numeric keypad") || aside.hasPrefix("or ") || aside == "above the tab key"
                || aside == leading || Self.punctuation[aside] == leading || Self.punctuation[leading] == aside {
                key = leading
            }
        }
        let modifierValue = UInt64(modifiers.rawValue)
        if keypad {
            guard let code = Self.keypad[Self.punctuation[key] ?? key] else { return nil }
            return Shortcut(keyCode: UInt16(code), modifiers: modifierValue, keyName: "Keypad \(key.capitalized)")
        }
        if let code = Self.names[key] { return Shortcut(keyCode: UInt16(code), modifiers: modifierValue, keyName: Shortcut.menuKeyNames[code] ?? key) }
        let character = (Self.punctuation[key] ?? key).uppercased()
        guard character.count == 1, let result = layout?.key(for: character, flags: modifiers) else { return nil }
        return Shortcut(keyCode: result.code, modifiers: UInt64(result.flags.rawValue), keyName: character)
    }
}
