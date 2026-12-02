import Foundation

struct PresetEditProposal: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version: Int = Self.currentVersion
    var operations: [PresetEditOperation]
}

struct PresetEditOperation: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case renameProfile, duplicateProfile, createProfile, binding
    }

    var kind: Kind
    var profileID: String?
    var name: String?
    var model: String?
    var trigger: String?
    var action: String?
    var value: String?
    var repeats: Bool?
    var note: String?
    var matchedShortcut: AppShortcutMatch?
    var newProfileID: UUID?
}

struct PresetEditReview: Codable, Equatable, Identifiable, Sendable {
    struct Row: Codable, Equatable, Sendable {
        var profileID: String?
        var profileName: String
        var model: String?
        var title: String
        var before: String
        var after: String
        var shortcutSource: AppShortcutMatch?
    }

    let id: UUID
    let rows: [Row]
}

struct PresetEditReceipt: Codable, Equatable, Sendable {
    let id: UUID
    let changedRows: Int
    let driverRefreshPending: Bool
}

struct PresetEditMessage: Codable, Sendable {
    enum Role: String, Codable, Sendable {
        case user, assistant
    }

    let role: Role
    let text: String
    var shortcuts: [AppShortcutMatch]?
}

enum PresetEditStage: String, Codable, Sendable {
    case readingPresets, lookingUpShortcuts, planning, reviewing
}

enum PresetEditRequest: Codable, Sendable {
    case prepare(PresetEditProposal)
    case apply(UUID)
    case discard(UUID)
    case plan(sessionID: UUID, messages: [PresetEditMessage])
    case poll(sessionID: UUID)
    case cancel(sessionID: UUID)
}

struct PresetEditResponse: Codable, Sendable {
    var review: PresetEditReview?
    var receipt: PresetEditReceipt?
    var message: String?
    var shortcuts: [AppShortcutMatch]?
    var stage: PresetEditStage?
    var error: String?
    var finished = true
    var stale = false
}
