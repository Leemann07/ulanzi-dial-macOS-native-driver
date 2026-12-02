import AppKit
import Carbon.HIToolbox
import Foundation

private struct ComparisonSuite: Decodable {
    let version: Int
    let scenarios: [ComparisonScenario]
}

struct ComparisonScenario: Decodable {
    let id: String
    let category: String
    let language: String
    let initialBindings: [String: String]
    let initialNotes: [String: String]?
    let allApplications: Bool?
    let appLinked: Bool?
    let macApp: ComparisonMacApp?
    let turns: [ComparisonTurn]
}

struct ComparisonMacApp: Decodable, Sendable {
    enum Target: String, Decodable, Sendable {
        case existing, newBlank, newInherited, all, manual, unscoped

        var createsProfile: Bool { self == .newBlank || self == .newInherited }
    }

    struct Binding: Decodable, Sendable {
        let action: String?
        let note: String?
        let repeatMilliseconds: Int?
    }

    let app: String
    let appName: String
    let bundleID: String?
    let profileName: String
    let target: Target
    let initial: [String: Binding]
    let pending: [String: Binding]
    let previousReply: String?
    let records: [ComparisonShortcut]
    let priorChoices: [ComparisonShortcut]
    let appRunning: Bool
}

struct ComparisonCreatedProfile: Codable, Equatable {
    let name: String
    let bundleID: String?
}

struct ComparisonTurn: Decodable {
    let prompt: [String: String]
    let focus: String?
    let expect: ComparisonExpectation
}

struct ComparisonExpectation: Codable {
    let kind: String
    let eligible: Bool?
    let changed: [String: String]?
    let notes: [String: String]?
    let replyContainsAny: [String]?
    let clarificationReason: String?
    let clarificationReasons: [String]?
    let shortcuts: [ComparisonShortcut]?
    let unorderedShortcuts: Bool?
    let createdProfile: ComparisonCreatedProfile?
    let maximumModelCalls: Int?
    let maximumLookupCalls: Int?

    func failures(in reply: ComparisonReply) -> [ComparisonIssue] {
        var issues: [ComparisonIssue] = []
        if kind != reply.kind { issues.append(.wrongOutcome) }
        if reply.changes != (changed ?? [:]) { issues.append(.incorrectBindings) }
        if reply.notes != (notes ?? [:]) { issues.append(.incorrectNotes) }
        let expectedShortcuts = shortcuts ?? []
        let correctShortcuts = if unorderedShortcuts == true {
            Dictionary(grouping: expectedShortcuts, by: { $0 }).mapValues(\.count)
                == Dictionary(grouping: reply.shortcuts, by: { $0 }).mapValues(\.count)
        } else {
            reply.shortcuts == expectedShortcuts
        }
        if !correctShortcuts { issues.append(.incorrectShortcutChoices) }
        if reply.createdProfile != createdProfile { issues.append(.incorrectProfile) }
        let modelLimit = maximumModelCalls ?? (eligible == nil ? 1 : 5)
        if let calls = reply.modelCalls, calls > modelLimit { issues.append(.modelCallBudgetExceeded) }
        if let maximumLookupCalls, reply.lookupCalls.map({ $0 <= maximumLookupCalls }) != true {
            issues.append(.unexpectedLookup)
        }

        if kind == "reply", reply.kind == "reply" {
            let text = reply.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if text.isEmpty && reply.shortcuts.isEmpty {
                issues.append(.emptyReply)
            } else if let actualReason = reply.clarificationReason, let reasons = clarificationReasons {
                if !reasons.contains(actualReason) { issues.append(.incorrectClarification) }
            } else if let actualReason = reply.clarificationReason, let clarificationReason {
                if actualReason != clarificationReason { issues.append(.incorrectClarification) }
            } else if let cues = replyContainsAny, !cues.contains(where: text.localizedStandardContains) {
                issues.append(.incorrectClarification)
            } else if (clarificationReasons != nil || clarificationReason != nil) && replyContainsAny == nil {
                issues.append(.incorrectClarification)
            }
        }
        return issues
    }
}

enum ComparisonIssue: String, Codable {
    case wrongOutcome, incorrectBindings, incorrectNotes, incorrectShortcutChoices, incorrectProfile
    case modelCallBudgetExceeded, unexpectedLookup, emptyReply, incorrectClarification
}

struct ComparisonShortcut: Codable, Hashable, Sendable {
    let command: String
    let keys: String
    let menuPath: [String]?
    let source: String
    let sourceTitle: String
    let url: String?
}

struct ComparisonLookup: Codable, Equatable, Sendable {
    let source: String
    let bundleID: String
    let query: String?
    let matches: Int
    var error: String? = nil
}

struct ComparisonStage: Codable, Equatable, Sendable {
    let stage: String
    let outcome: String
    let references: [String]
}

struct ComparisonReply: Codable, Equatable {
    var kind: String
    var changes: [String: String] = [:]
    var notes: [String: String] = [:]
    var text: String? = nil
    var shortcuts: [ComparisonShortcut] = []
    var createdProfile: ComparisonCreatedProfile? = nil
    var route: String? = nil
    var clarificationReason: String? = nil
    var modelCalls: Int? = nil
    var lookupCalls: Int? = nil
    var lookupTrace: [ComparisonLookup]? = nil
    var stages: [ComparisonStage]? = nil
    var unsafeEffects: [String]? = nil
}

struct ComparisonInputError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum ComparisonKeys {
    private static let keyCodes = [
        "A": kVK_ANSI_A, "B": kVK_ANSI_B, "C": kVK_ANSI_C, "D": kVK_ANSI_D, "E": kVK_ANSI_E,
        "F": kVK_ANSI_F, "G": kVK_ANSI_G, "H": kVK_ANSI_H, "I": kVK_ANSI_I, "J": kVK_ANSI_J,
        "K": kVK_ANSI_K, "L": kVK_ANSI_L, "M": kVK_ANSI_M, "N": kVK_ANSI_N, "O": kVK_ANSI_O,
        "P": kVK_ANSI_P, "Q": kVK_ANSI_Q, "R": kVK_ANSI_R, "S": kVK_ANSI_S, "T": kVK_ANSI_T,
        "U": kVK_ANSI_U, "V": kVK_ANSI_V, "W": kVK_ANSI_W, "X": kVK_ANSI_X, "Y": kVK_ANSI_Y,
        "Z": kVK_ANSI_Z, "Space": kVK_Space, "Return": kVK_Return, "Tab": kVK_Tab, "Escape": kVK_Escape,
        "Left": kVK_LeftArrow, "Right": kVK_RightArrow, "Up": kVK_UpArrow, "Down": kVK_DownArrow,
        "Home": kVK_Home, "End": kVK_End, "PageUp": kVK_PageUp, "PageDown": kVK_PageDown,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket, "=": kVK_ANSI_Equal, "-": kVK_ANSI_Minus,
        "F1": kVK_F1, "F2": kVK_F2, "F3": kVK_F3, "F4": kVK_F4, "F5": kVK_F5, "F6": kVK_F6,
        "F7": kVK_F7, "F8": kVK_F8, "F9": kVK_F9, "F10": kVK_F10, "F11": kVK_F11, "F12": kVK_F12,
    ].mapValues { UInt16($0) }
    private static let keyNames = Dictionary(uniqueKeysWithValues: keyCodes.map { ($0.value, $0.key) })
    private static let modifierNames: [(String, NSEvent.ModifierFlags)] = [
        ("Control", .control), ("Option", .option), ("Shift", .shift), ("Command", .command),
    ]

    static func parse(_ shortcut: String) throws -> (keyCode: UInt16, modifiers: UInt64) {
        var parts = shortcut.components(separatedBy: "+")
        guard let name = parts.popLast(), let keyCode = keyCodes[name] else {
            throw ComparisonInputError(message: "Unknown fixture shortcut \(shortcut)")
        }
        var modifiers: NSEvent.ModifierFlags = []
        for part in parts {
            guard let flag = modifierNames.first(where: { $0.0 == part })?.1 else {
                throw ComparisonInputError(message: "Unknown fixture modifier \(part)")
            }
            modifiers.insert(flag)
        }
        return (keyCode, UInt64(modifiers.rawValue))
    }

    static func format(keyCode: UInt16, modifiers: UInt64) -> String {
        let flags = NSEvent.ModifierFlags(rawValue: UInt(modifiers))
        let names = modifierNames.compactMap { flags.contains($0.1) ? $0.0 : nil }
        return (names + [keyNames[keyCode] ?? "KeyCode(\(keyCode))"]).joined(separator: "+")
    }
}

@MainActor
enum ComparisonRunner {
    typealias Step = @MainActor (ComparisonTurn) async throws -> ComparisonReply
    typealias Prepare = @MainActor (ComparisonScenario) throws -> Step

    private struct Record: Encodable {
        let scenario: String
        let app: String?
        let surface: String
        let category: String
        let language: String
        let repetition: Int
        let turn: Int
        let firstTurnInProcess: Bool?
        let prompt: String
        let expected: ComparisonExpectation
        let reply: ComparisonReply
        let elapsedMilliseconds: Int64
        let issues: [ComparisonIssue]
    }

    private struct Invocation: Encodable {
        let processID: Int32
        let firstRepetition: Int
        let repetitions: Int
        let orderInRepetition: Int?
    }

    private struct Report: Encodable {
        let assistant: String
        let strategy: String?
        let system: String
        let locale: String
        let keyboardInputSourceID: String?
        let invocation: Invocation
        let records: [Record]
    }

    static func run(name: String, unavailableReason: String?, prepare: Prepare) async {
        do {
            let args = CommandLine.arguments
            guard args.count >= 3, let repeats = Int(args[2]), repeats > 0 else {
                throw ComparisonInputError(message: "Pass a scenario file, repetition count, and optional scenario IDs.")
            }
            let process = ProcessInfo.processInfo
            let environment = process.environment
            let strategy = environment["DIAL_OSS_COMPARISON_STRATEGY"]
            guard let firstRepetition = Int(environment["DIAL_OSS_COMPARISON_FIRST_REPETITION"] ?? "1"),
                  firstRepetition > 0, repeats - 1 <= Int.max - firstRepetition else {
                throw ComparisonInputError(message: "The comparison repetition range is invalid.")
            }
            let suite = try JSONDecoder().decode(ComparisonSuite.self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
            let ids = Set(args.dropFirst(3))
            let scenarios = suite.scenarios.filter { ids.isEmpty || ids.contains($0.id) }
            let scenarioIDs = Set(scenarios.map(\.id))
            guard suite.version == 1, !scenarios.isEmpty, scenarioIDs.count == scenarios.count,
                  ids.isSubset(of: scenarioIDs), scenarios.allSatisfy({ !$0.turns.isEmpty }) else {
                throw ComparisonInputError(message: "The suite version or scenario selection is invalid.")
            }

            let streaming = environment["DIAL_OSS_COMPARISON_STREAM"] == "1"
            for scenario in scenarios {
                do { _ = try prepare(scenario) } catch {
                    throw ComparisonInputError(message: "Could not prepare \(scenario.id): \(error.localizedDescription)")
                }
                guard scenario.turns.allSatisfy({ $0.prompt[name]?.isEmpty == false }) else {
                    throw ComparisonInputError(message: "Missing \(name) prompt in \(scenario.id)")
                }
            }
            if environment["DIAL_OSS_COMPARISON_VALIDATE_ONLY"] == "true" {
                writeProgress("\(name) prepared \(scenarios.count) scenarios (\(scenarios.reduce(0) { $0 + $1.turns.count }) turns).")
                return
            }
            if let unavailableReason { throw ComparisonInputError(message: unavailableReason) }
            let invocation = Invocation(processID: process.processIdentifier, firstRepetition: firstRepetition,
                                        repetitions: repeats,
                                        orderInRepetition: environment["DIAL_OSS_COMPARISON_ORDER_IN_REPETITION"].flatMap(Int.init))
            let system = process.operatingSystemVersionString
            let locale = Locale.current.identifier
            let inputSource = keyboardInputSourceID()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            if streaming {
                try writeJSONLine(Report(assistant: name, strategy: strategy, system: system, locale: locale,
                                         keyboardInputSourceID: inputSource, invocation: invocation, records: []), encoder: encoder)
            }

            var records: [Record] = []
            var firstTurnInProcess = true
            for offset in 0..<repeats {
                let repetition = firstRepetition + offset
                for scenario in scenarios {
                    let step = try prepare(scenario)
                    for (index, turn) in scenario.turns.enumerated() {
                        guard let prompt = turn.prompt[name], !prompt.isEmpty else {
                            throw ComparisonInputError(message: "Missing \(name) prompt in \(scenario.id)")
                        }
                        writeProgress("\(name) · \(scenario.id) · turn \(index + 1) · run \(repetition)")
                        let start = ContinuousClock.now
                        let reply: ComparisonReply
                        do {
                            reply = try await step(turn)
                        } catch {
                            reply = ComparisonReply(kind: "error", text: error.localizedDescription)
                        }
                        let elapsed = start.duration(to: ContinuousClock.now).components
                        let record = Record(scenario: scenario.id, app: scenario.macApp?.app,
                                            surface: scenario.macApp?.target == .unscoped ? "agent" : "sidebar",
                                            category: scenario.category, language: scenario.language,
                                            repetition: repetition, turn: index + 1,
                                            firstTurnInProcess: firstTurnInProcess ? true : nil,
                                            prompt: prompt, expected: turn.expect, reply: reply,
                                            elapsedMilliseconds: elapsed.seconds * 1_000 + elapsed.attoseconds / 1_000_000_000_000_000,
                                            issues: turn.expect.failures(in: reply))
                        if streaming {
                            try writeJSONLine(record, encoder: encoder)
                        } else {
                            records.append(record)
                        }
                        firstTurnInProcess = false
                    }
                }
            }
            if !streaming {
                let report = Report(assistant: name, strategy: strategy, system: system, locale: locale,
                                    keyboardInputSourceID: inputSource, invocation: invocation, records: records)
                encoder.outputFormatting.insert(.prettyPrinted)
                print(String(decoding: try encoder.encode(report), as: UTF8.self))
            }
        } catch {
            writeProgress("\(name): \(error.localizedDescription)")
            exit(EXIT_FAILURE)
        }
    }

    private static func keyboardInputSourceID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let identifier = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(identifier).takeUnretainedValue() as String
    }

    private static func writeJSONLine<T: Encodable>(_ value: T, encoder: JSONEncoder) throws {
        var line = try encoder.encode(value)
        line.append(0x0A)
        try FileHandle.standardOutput.write(contentsOf: line)
    }

    private static func writeProgress(_ text: String) {
        FileHandle.standardError.write(Data("\(text)\n".utf8))
    }
}
