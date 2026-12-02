import Foundation

struct ComparisonShortcutFixture: Sendable {
    static let editorName = "Preview Editor"

    let bundleID: String?
    let priorChoices: [AppShortcutMatch]
    private let menuMatches: [AppShortcutMatch]
    private let helpMatches: [AppShortcutMatch]
    private let appRunning: Bool

    init(_ scenario: ComparisonScenario, shortcut: (String) throws -> Shortcut) throws {
        guard let app = scenario.macApp else {
            try self.init(linked: scenario.appLinked == true, shortcut: shortcut)
            return
        }
        try self.init(app: app, shortcut: shortcut)
    }

    private init(app: ComparisonMacApp, shortcut: (String) throws -> Shortcut) throws {
        bundleID = app.bundleID
        appRunning = app.appRunning
        func makeMatch(_ record: ComparisonShortcut) throws -> AppShortcutMatch {
            guard let kind = AppShortcutSource.Kind(rawValue: record.source) else {
                throw ComparisonInputError(message: "Unknown source for fixture shortcut \(record.command)")
            }
            return AppShortcutMatch(command: record.command, menuPath: record.menuPath, shortcut: try shortcut(record.keys),
                                    source: .init(kind: kind, title: record.sourceTitle, url: record.url.flatMap(URL.init(string:))))
        }
        let matches = try app.records.map(makeMatch)
        menuMatches = matches.filter { $0.source.kind == .liveMenu }
        helpMatches = matches.filter { $0.source.kind == .bundledHelp }
        priorChoices = try app.priorChoices.map(makeMatch)
    }

    init(linked: Bool, shortcut: (String) throws -> Shortcut) throws {
        priorChoices = []
        appRunning = true
        guard linked else {
            bundleID = nil
            menuMatches = []
            helpMatches = []
            return
        }
        bundleID = "org.example.PreviewEditor"
        let menuSource = AppShortcutSource(kind: .liveMenu, title: Self.editorName, url: nil)
        menuMatches = [
            AppShortcutMatch(command: "Ripple Delete", menuPath: ["Clip"],
                             shortcut: try shortcut("Command+X"), source: menuSource),
            AppShortcutMatch(command: "Trim Clip", menuPath: ["Clip"],
                             shortcut: try shortcut("Command+T"), source: menuSource),
            AppShortcutMatch(command: "Trim Clip", menuPath: ["Edit"],
                             shortcut: try shortcut("Shift+T"), source: menuSource),
        ]
        helpMatches = [AppShortcutMatch(command: "Reveal Frame", menuPath: ["Timeline"],
                                        shortcut: try shortcut("F8"),
                                        source: AppShortcutSource(kind: .bundledHelp, title: "Preview Editor Help",
                                                                  url: URL(string: "https://example.invalid/editor#reveal-frame")))]
    }

    func tracedMenu(bundleID: String) -> (DriverResponse, ComparisonLookup) {
        let response: DriverResponse
        if bundleID != self.bundleID {
            response = DriverResponse(appMenuShortcuts: [])
        } else if appRunning {
            response = DriverResponse(appMenuShortcuts: menuMatches)
        } else {
            response = DriverResponse(error: "The application is not running.")
        }
        return (response, ComparisonLookup(source: "menu", bundleID: bundleID, query: nil,
                                           matches: response.appMenuShortcuts?.count ?? 0, error: response.error))
    }

    func tracedCatalog(bundleID: String) -> ([AppShortcutMatch], ComparisonLookup) {
        let matches = catalog(bundleID: bundleID)
        return (matches, ComparisonLookup(source: "catalog", bundleID: bundleID, query: nil, matches: matches.count))
    }

    func tracedDocumentation(bundleID: String, query: String) -> ([AppShortcutMatch], ComparisonLookup) {
        let matches = AppShortcutLookup.rankedMatches(catalog(bundleID: bundleID), query: query)
        return (matches, ComparisonLookup(source: "documentation", bundleID: bundleID, query: query, matches: matches.count))
    }

    private func catalog(bundleID: String) -> [AppShortcutMatch] {
        bundleID == self.bundleID ? helpMatches : []
    }
}

extension ComparisonShortcut {
    init(_ match: AppShortcutMatch) {
        self.init(command: match.command,
                  keys: ComparisonKeys.format(keyCode: match.shortcut.keyCode, modifiers: match.shortcut.modifiers),
                  menuPath: match.menuPath, source: match.source.kind.rawValue, sourceTitle: match.source.title,
                  url: match.source.url?.absoluteString)
    }
}
