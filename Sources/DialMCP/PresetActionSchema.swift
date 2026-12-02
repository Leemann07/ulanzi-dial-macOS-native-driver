import Foundation

enum PresetActionSchema {
    static func actions() throws -> [String: Any] {
        let descriptions: [(DialAction, String, [String]?)] = [
            (.none, "No value required. Explicit none masks an inherited assignment.", nil),
            (.shortcut(.defaultShortcut), "A macOS shortcut such as Command+Shift+Z, or a sourced matchedShortcut.", nil),
            (.scroll(.up, lines: 3), "Direction and line count, such as up:3.", ScrollDirection.allCases.map(\.rawValue)),
            (.smoothScroll(.down, pixels: 48), "Direction and pixel distance, such as down:48.", ScrollDirection.allCases.map(\.rawValue)),
            (.mouse(.left), "Mouse click identifier.", MouseClick.allCases.map(\.rawValue)),
            (.media(.playPause), "Media or volume identifier.", MediaKey.allCases.map(\.rawValue)),
            (.system(.missionControl), "System command identifier.", SystemCommand.allCases.map(\.rawValue)),
            (.modifierHold(.command), "Modifier names joined by +, such as Command+Shift.", nil),
            (.text("Review complete"), "Literal text to type.", nil),
            (.openApp(nil), "An installed application's macOS bundle ID.", nil),
            (.openWebsite("https://example.com"), "An HTTPS or HTTP URL.", nil),
            (.switchProfile(.nextForApp), "A saved profile ID, automatic, next, previous, nextForApp, or previousForApp.", nil),
            (.macro("my-macro"), "A saved macro ID.", nil),
        ]
        return try Dictionary(uniqueKeysWithValues: descriptions.map { action, value, allowed in
            var row: [String: Any] = [
                "title": action.kind.title,
                "edit_value": value,
                "backup_example": try PresetFileSchema.json(action),
            ]
            if let allowed { row["allowed_values"] = allowed }
            if action.kind == .openApp {
                row["backup_example"] = ["openApp": ["_0": [
                    "id": "com.example.editor", "name": "Example Editor", "path": "/Applications/Example Editor.app",
                ]]]
            }
            return (action.kind.rawValue, row)
        })
    }
}
