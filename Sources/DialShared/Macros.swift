import Foundation

struct MacroStep: Codable, Equatable {
    static let delayRange = 0...60_000
    static let repetitionRange = 1...100

    var action: DialAction = .none
    var delayMilliseconds = 0
    var repeatCount = 1
    var repeatIntervalMilliseconds = 0

    static func accepts(_ kind: ActionKind) -> Bool {
        switch kind {
        case .macro, .smoothScroll: false
        default: true
        }
    }

    var isSupported: Bool {
        guard Self.accepts(action.kind) else { return false }
        if case .mouse(let click, _) = action { return !click.isLock }
        return true
    }

    var repetitions: Int {
        guard action.supportsInterval else { return 1 }
        return min(max(repeatCount, Self.repetitionRange.lowerBound), Self.repetitionRange.upperBound)
    }

    var delay: Int {
        min(max(delayMilliseconds, Self.delayRange.lowerBound), Self.delayRange.upperBound)
    }

    var repeatInterval: Int {
        min(max(repeatIntervalMilliseconds, Self.delayRange.lowerBound), Self.delayRange.upperBound)
    }
}

struct DialMacro: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var groups: [[MacroStep]] = [[]]
}
