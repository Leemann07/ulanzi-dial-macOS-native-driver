import Foundation

/// Sources and call counts for the archived assistant. A benchmark turn never reads live app data.
enum LegacyComparisonHooks {
    @TaskLocal static var sources: AppleIntelligenceDraftModel.ShortcutSources?
    @TaskLocal static var trace: (@Sendable (AppleIntelligenceDraftModel.Trace) -> Void)?

    static func recordModelCall() {
        trace?(.modelCall)
    }

    static func projectedTargetName(_ name: String) -> String {
        guard ProcessInfo.processInfo.environment["DIAL_OSS_COMPARISON_PROJECT_DIAL"] == "1" else { return name }
        return name + "\nDial control aliases: Top Left = Button 2, Top Middle = Button 3, Top Right = Button 4, clockwise turn = jog-right, counterclockwise turn = jog-left."
    }

    static func menu(_ bundleID: String) async -> DriverResponse {
        await sources?.menu(bundleID) ?? DriverResponse()
    }

    static func catalog(bundleID: String) async -> [AppShortcutMatch] {
        await sources?.catalog(bundleID) ?? []
    }

    static func documentedShortcuts(bundleID: String, query: String) async -> [AppShortcutMatch] {
        await sources?.documentation(bundleID, query) ?? []
    }

    static func discover(bundleID: String, terms: [String]) async -> AppShortcutSearchResult {
        await AppShortcutLookup.discover(bundleID: bundleID, terms: terms, live: menu, documentation: catalog)
    }
}

extension AppleIntelligenceDraftModel {
    struct ShortcutSources: Sendable {
        let menu: @Sendable (String) async -> DriverResponse
        let catalog: @Sendable (String) async -> [AppShortcutMatch]
        let documentation: @Sendable (String, String) async -> [AppShortcutMatch]
    }

    enum Route: String, Sendable { case draft, lookup, reply }
    enum ClarificationReason: String, Sendable { case missingProfile }
    enum Trace: Sendable {
        case modelCall
        case route(Route)
        case clarification(ClarificationReason)
    }
}

extension AppleIntelligenceDraftPlan {
    var hasChanges: Bool { !edits.isEmpty }
}
