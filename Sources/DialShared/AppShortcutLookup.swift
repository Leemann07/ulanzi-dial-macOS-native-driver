import Foundation

enum AppShortcutLookup {
    static func isValidBundleID(_ value: String) -> Bool {
        let identifiers = value.split(separator: ".", omittingEmptySubsequences: false)
        return value.utf8.count <= 255 && identifiers.count > 1 && identifiers.allSatisfy { identifier in
            !identifier.isEmpty && identifier.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
            }
        }
    }

    static func isValidQuery(_ value: String) -> Bool {
        value.utf8.count <= 200 && !words(in: value).isEmpty &&
            value.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }

    static func lookUp(bundleID: String, query: String) async -> AppShortcutLookupResult {
        await lookUp(bundleID: bundleID, query: query, live: menuShortcuts, documentation: AppShortcutDocumentation.lookUp)
    }

    static func lookUp(bundleID: String, queries: [String]) async -> AppShortcutLookupResult {
        await lookUp(bundleID: bundleID, queries: queries, live: menuShortcuts, documentation: AppShortcutDocumentation.lookUp)
    }

    static func discover(bundleID: String, terms: [String]) async -> AppShortcutSearchResult {
        await discover(bundleID: bundleID, terms: terms, live: menuShortcuts, documentation: AppShortcutDocumentation.catalog)
    }

    static func discover(
        bundleID: String, terms: [String],
        live: (String) async -> DriverResponse,
        documentation: (String) async -> [AppShortcutMatch]
    ) async -> AppShortcutSearchResult {
        let terms = Array(terms.prefix(8)).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter(isValidQuery)
        guard isValidBundleID(bundleID), !Task.isCancelled else {
            return .init(bundleID: bundleID, terms: terms, matches: [], liveMenuStatus: nil)
        }
        let response = await live(bundleID)
        let menu = (response.appMenuShortcuts ?? []).filter(isDiscoverable)
        var candidates = menu
        let menuSuggestions = suggestions(from: menu, terms: terms)
        let words = Set(terms.flatMap(Self.words(in:)).map(singularForm))
        let related = menuSuggestions.filter { match in
            let command = Self.words(in: match.command) + (match.menuPath ?? []).flatMap(Self.words(in:))
            return !words.isDisjoint(with: command.map(singularForm))
        }
        // Consult bundled Help once when the live menu lacks useful coverage for the request.
        if !Task.isCancelled, menuSuggestions.isEmpty || (!terms.isEmpty && related.count < 6) {
            let liveNames = Set(menuSuggestions.map { Self.words(in: $0.command) })
            let documented = await documentation(bundleID)
            candidates.append(contentsOf: documented.filter { isDiscoverable($0) && !liveNames.contains(Self.words(in: $0.command)) })
        }
        var matches: [AppShortcutMatch] = []
        for candidate in suggestions(from: candidates, terms: terms).prefix(16) where !Task.isCancelled {
            let alternatives = rankedMatches(candidates, query: candidate.command, useLegacyAliases: false)
            for match in alternatives.prefix(3) where !matches.contains(match) {
                matches.append(match)
                if matches.count == 24 { break }
            }
            if matches.count == 24 { break }
        }
        return .init(bundleID: bundleID, terms: terms, matches: matches, liveMenuStatus: response.error)
    }

    static func lookUp(
        bundleID: String, query: String,
        live: (String) async -> DriverResponse,
        documentation: (String, String) async -> [AppShortcutMatch]
    ) async -> AppShortcutLookupResult {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let queryWords = legacyWords(in: query).filter { !["a", "an", "the"].contains($0) }
        let describesXMLFormatting = queryWords == ["format", "xml"] || queryWords == ["format", "xml", "document"]
        let command = bundleID.caseInsensitiveCompare("au.com.moso.Xmplify") == .orderedSame && describesXMLFormatting
            ? "Format Document" : query
        return await lookUp(bundleID: bundleID, queries: [command], reportedQuery: query, useLegacyAliases: true,
                            live: live, documentation: documentation)
    }

    static func lookUp(
        bundleID: String, queries: [String],
        live: (String) async -> DriverResponse,
        documentation: (String, String) async -> [AppShortcutMatch]
    ) async -> AppShortcutLookupResult {
        let first = queries.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return await lookUp(bundleID: bundleID, queries: queries, reportedQuery: first, useLegacyAliases: false,
                            live: live, documentation: documentation)
    }

    private static func lookUp(
        bundleID: String, queries: [String], reportedQuery: String, useLegacyAliases: Bool,
        live: (String) async -> DriverResponse,
        documentation: (String, String) async -> [AppShortcutMatch]
    ) async -> AppShortcutLookupResult {
        var seen: Set<[String]> = []
        let commands = queries.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { command in
            isValidQuery(command) && seen.insert(words(in: command)).inserted
        }
        guard isValidBundleID(bundleID), !commands.isEmpty else {
            return .init(bundleID: bundleID, query: reportedQuery, matches: [], liveMenuStatus: nil)
        }
        let response = await live(bundleID)
        let menu = response.appMenuShortcuts ?? []
        var matches = commands.lazy.map { rankedMatches(menu, query: $0, useLegacyAliases: useLegacyAliases) }
            .first { !$0.isEmpty } ?? []
        if matches.isEmpty {
            for command in commands where !Task.isCancelled {
                matches = await documentation(bundleID, command)
                if !matches.isEmpty { break }
            }
        }
        var unique: [AppShortcutMatch] = []
        for match in matches where !unique.contains(match) {
            unique.append(match)
            if unique.count == 12 { break }
        }
        return .init(bundleID: bundleID, query: reportedQuery, matches: unique, liveMenuStatus: response.error)
    }

    static func menuShortcuts(_ bundleID: String) async -> DriverResponse {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let response: DriverResponse
                do {
                    response = try DriverIPCClient().send(.appMenuShortcuts(bundleID: bundleID))
                } catch {
                    response = DriverResponse(error: error.localizedDescription)
                }
                continuation.resume(returning: response)
            }
        }
    }

    static func rankedMatches(_ shortcuts: [AppShortcutMatch], query: String, useLegacyAliases: Bool = true) -> [AppShortcutMatch] {
        let tokenize = useLegacyAliases ? legacyWords(in:) : words(in:)
        let tokens = tokenize(query)
        let queryWords = useLegacyAliases && tokens.starts(with: ["go", "to"]) ? Array(tokens.dropFirst(2)) : tokens
        guard !queryWords.isEmpty else { return [] }
        let requested = Set(queryWords)
        let candidates = shortcuts.compactMap { match -> (AppShortcutMatch, Int)? in
            if isUnavailablePlaceholder(match) { return nil }
            let title = tokenize(match.command)
            let path = (match.menuPath ?? []).flatMap(tokenize)
            if !path.isEmpty && (queryWords == path + title || queryWords == title + path) { return (match, 3) }
            if queryWords == title { return (match, 2) }
            if requested.isSubset(of: Set(title)) { return (match, 1) }
            if !requested.isDisjoint(with: title) && requested.isSubset(of: Set(path + title)) { return (match, 1) }
            guard useLegacyAliases else { return nil }
            let titleForms = Set(title.map(singularForm))
            let queryForms = Set(queryWords.map(singularForm))
            if queryForms.isSubset(of: titleForms) { return (match, 0) }
            return nil
        }
        guard let best = candidates.map(\.1).max() else { return [] }
        return candidates.filter { $0.1 == best }.map(\.0)
    }

    static func suggestions(from shortcuts: [AppShortcutMatch], terms: [String]) -> [AppShortcutMatch] {
        let wordsInRequest = terms.flatMap(words(in:))
        let relatedWords = wordsInRequest.flatMap { word in
            word.split { !$0.isASCII }.map(String.init)
        }
        let requested = Set((wordsInRequest + relatedWords).map(singularForm))
        let sorted = shortcuts.enumerated().compactMap { index, match -> (Int, Int, AppShortcutMatch)? in
            guard isDiscoverable(match) else { return nil }
            let path = match.menuPath ?? []
            let title = words(in: match.command)
            let commandTerms = Set(title.map(singularForm))
            let menuTerms = Set(path.flatMap(words(in:)).map(singularForm))
            let score = 5 * requested.intersection(commandTerms).count + requested.intersection(menuTerms).count
            return (index, score, match)
        }.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
        var commands: Set<String> = []
        let unique: [AppShortcutMatch] = sorted.compactMap { _, _, match in
            commands.insert(words(in: match.command).joined(separator: " ")).inserted ? match : nil
        }
        var families: Set<String> = []
        var preferred: [AppShortcutMatch] = []
        var related: [AppShortcutMatch] = []
        for match in unique {
            let family = words(in: match.command).prefix(2).joined(separator: " ")
            if families.insert(family).inserted { preferred.append(match) } else { related.append(match) }
        }
        return preferred + related
    }

    private static func isDiscoverable(_ match: AppShortcutMatch) -> Bool {
        let path = match.menuPath ?? []
        guard let firstWord = words(in: match.command).first, !isUnavailablePlaceholder(match),
              path.first != match.source.title, path.first != "Apple",
              !["quit", "hide", "about", "minimize"].contains(firstWord) else { return false }
        return !([match.command] + path).contains(where: { $0.contains("/") || $0.contains("\\") })
    }

    private static func isUnavailablePlaceholder(_ match: AppShortcutMatch) -> Bool {
        let title = match.command.lowercased().replacingOccurrences(of: "’", with: "'")
        if title.hasPrefix("document doesn't specify ") { return true }
        guard match.isEnabled == false else { return false }
        return title.contains("doesn't ") || title.contains("isn't ") || title.hasPrefix("no ")
    }

    static func words(in text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func legacyWords(in text: String) -> [String] {
        words(in: text).map { $0 == "reformat" ? "format" : $0 }
    }

    private static func singularForm(_ word: String) -> String {
        guard word.count >= 4, word.hasSuffix("s"), !word.hasSuffix("ss"), word.utf8.allSatisfy({ (97...122).contains($0) })
        else { return word }
        return String(word.dropLast())
    }
}
