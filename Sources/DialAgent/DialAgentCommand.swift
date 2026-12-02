import AppKit
import Foundation

actor DialAgentConnection {
    private var launch: Task<Void, Error>?

    func send(_ request: PresetEditRequest) async throws -> PresetEditResponse {
        do {
            return try await PresetEditClient.send(request)
        } catch PresetEditConnectionError.unavailable {
            switch request {
            case .prepare, .apply, .plan:
                try Task.checkCancellation()
            case .poll, .cancel, .discard:
                throw PresetEditConnectionError.unavailable
            }
        }

        if launch == nil {
            launch = Task { try await Self.openDialOSS() }
        }
        guard let launch else { throw PresetEditConnectionError.unavailable }
        do {
            try await launch.value
        } catch {
            self.launch = nil
            throw error
        }
        self.launch = nil

        // Retry only when no app accepted the connection. A request already sent
        // to the app may have committed even if its response could not be read.
        for _ in 0..<40 {
            try Task.checkCancellation()
            do {
                return try await PresetEditClient.send(request)
            } catch PresetEditConnectionError.unavailable {
                try await Task.sleep(for: .milliseconds(150))
            }
        }
        throw DialAgentError.appUnavailable
    }

    @MainActor
    private static func openDialOSS() async throws {
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let bundleURL = executable.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let workspace = NSWorkspace.shared
        let appURL: URL
        if bundleURL.pathExtension == "app", Bundle(url: bundleURL)?.bundleIdentifier == SharedDriverSettings.appIdentifier {
            appURL = bundleURL
        } else if let installed = workspace.urlForApplication(withBundleIdentifier: SharedDriverSettings.appIdentifier) {
            appURL = installed
        } else {
            throw DialAgentError.appUnavailable
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.arguments = ["--show-settings"]
        _ = try await workspace.openApplication(at: appURL, configuration: configuration)
    }
}

enum DialAgentError: LocalizedError {
    case appUnavailable
    case invalidResponse
    case editFailed(String)
    case usage

    var errorDescription: String? {
        switch self {
        case .appUnavailable:
            String(localized: "Open an up-to-date copy of Dial OSS and try again.")
        case .invalidResponse:
            String(localized: "Dial OSS returned an unexpected response.")
        case .editFailed(let message): message
        case .usage:
            "Usage: dial-oss-agent acp | prepare <proposal-file|-> | apply <review-id> | discard <review-id>"
        }
    }
}

extension PresetEditResponse {
    func checked() throws -> Self {
        if let error { throw DialAgentError.editFailed(error) }
        return self
    }
}

enum DialAgentCommand {
    static func run(_ arguments: [String]) async throws {
        let connection = DialAgentConnection()
        switch arguments.first {
        case "acp" where arguments.count == 1:
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
            let agent = DialACPServer(version: version) { try await connection.send($0) }
            await agent.run()
        case "prepare" where arguments.count == 2:
            let data = try arguments[1] == "-" ? FileHandle.standardInput.readToEnd() ?? Data()
                : Data(contentsOf: URL(fileURLWithPath: arguments[1]), options: .mappedIfSafe)
            let proposal = try JSONDecoder().decode(PresetEditProposal.self, from: data)
            guard let review = try await connection.send(.prepare(proposal)).checked().review else {
                throw DialAgentError.invalidResponse
            }
            try printJSON(review)
        case "apply", "discard":
            guard arguments.count == 2, let id = UUID(uuidString: arguments[1]) else { throw DialAgentError.usage }
            if arguments[0] == "discard" {
                _ = try await connection.send(.discard(id)).checked()
            } else {
                guard let receipt = try await connection.send(.apply(id)).checked().receipt else {
                    throw DialAgentError.invalidResponse
                }
                try printJSON(receipt)
            }
        case "--help", "-h":
            print(DialAgentError.usage.localizedDescription)
        default:
            throw DialAgentError.usage
        }
    }

    private static func printJSON(_ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }
}
