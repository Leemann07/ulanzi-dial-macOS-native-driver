import Foundation

enum AppShortcutGuideOrigins {
    private static let helpKeys = ["HPDBookRemoteURL", "HelpURL", "CFBundleHelpURL", "DocumentationURL",
                                   "SupportURL", "AppSupportURL", "HPDBookKBURL"]
    private static let websiteKeys = ["AppURL", "WebsiteURL", "HomepageURL", "CFBundleGetInfoString"]
    private static let linkDetector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func urls(for app: Bundle, helpRoot: URL?) -> [URL] {
        let help = helpRoot.flatMap(Bundle.init(url:))
        var candidates = helpKeys.flatMap { urls(in: help?.object(forInfoDictionaryKey: $0)) }
        candidates += helpKeys.flatMap { urls(in: app.object(forInfoDictionaryKey: $0)) }
        candidates += websiteKeys.flatMap { urls(in: app.object(forInfoDictionaryKey: $0)) }
        if let help { candidates += titlePageLinks(in: help) }

        var seen: Set<URL> = []
        return Array(candidates.filter { seen.insert($0).inserted }.prefix(10))
    }

    private static func urls(in value: Any?) -> [URL] {
        guard let string = value as? String, !string.isEmpty, string.utf8.count <= 4_096 else { return [] }
        return linkDetector.matches(in: string, range: NSRange(string.startIndex..., in: string))
            .compactMap { match in
                guard let range = Range(match.range, in: string) else { return nil }
                return webURL(String(string[range]))
            }
    }

    private static func webURL(_ address: String) -> URL? {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host(), !host.isEmpty, url.user() == nil, url.password() == nil else { return nil }
        return url
    }

    private static func titlePageLinks(in help: Bundle) -> [URL] {
        let maxBytes = 128 * 1024
        guard let entry = help.object(forInfoDictionaryKey: "HPDBookAccessPath") as? String, !entry.isEmpty,
              ["html", "htm", "xhtml"].contains((entry as NSString).pathExtension.lowercased()),
              let resources = help.resourceURL?.resolvingSymlinksInPath() else { return [] }

        let localizations = Bundle.preferredLocalizations(from: help.localizations) + ["Base", "en", "en-US", "English"]
        let directories = localizations.map { resources.appendingPathComponent("\($0).lproj") } + [resources]
        for directory in directories.prefix(10) {
            let page = directory.appendingPathComponent(entry).resolvingSymlinksInPath()
            guard page.path.hasPrefix(resources.path + "/"),
                  let info = try? page.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true, let size = info.fileSize, (1...maxBytes).contains(size),
                  let contents = try? Data(contentsOf: page), contents.count <= maxBytes else { continue }
            return documentationLinks(in: contents)
        }
        return []
    }

    private static func documentationLinks(in data: Data) -> [URL] {
        guard let html = String(data: data, encoding: .utf8),
              let doc = try? XMLDocument(xmlString: html, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
              let anchors = try? doc.nodes(forXPath: "//a[@href]") else { return [] }

        return Array(anchors.prefix(200).lazy.compactMap { node -> URL? in
            guard let link = node as? XMLElement, let href = link.attribute(forName: "href")?.stringValue,
                  let url = webURL(href), let host = url.host()?.lowercased() else { return nil }
            let label = (link.stringValue ?? "").lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let relation = link.attribute(forName: "rel")?.stringValue?.lowercased().split(whereSeparator: \.isWhitespace)
            let labels = ["documentation", "user manual", "keyboard shortcuts", "help center", "user guide", "technical support"]
            let isHomepage = (url.path.isEmpty || url.path == "/") && (label == host || "www." + label == host)
            guard relation?.contains("help") == true || labels.contains(where: label.contains)
                    || ["help", "support", "website"].contains(label) || isHomepage else { return nil }
            return url
        }.prefix(4))
    }
}
