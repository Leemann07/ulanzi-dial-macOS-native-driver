import CoreFoundation
import Foundation

actor DialACPServer {
    typealias Send = @Sendable (PresetEditRequest) async throws -> PresetEditResponse

    private enum RequestID: Equatable {
        case string(String)
        case integer(Int64)

        init?(_ value: Any?) {
            if let text = value as? String {
                self = .string(text)
            } else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      let integer = Int64(number.stringValue) {
                self = .integer(integer)
            } else {
                return nil
            }
        }

        var json: Any {
            switch self {
            case .string(let text): text
            case .integer(let number): number
            }
        }
    }

    private struct Turn {
        let requestID: RequestID
        let task: Task<Void, Never>
        var progress: [String] = []
        var permissionID: String?
        var review: PresetEditReview?
        var applying = false
        var cancelled = false
    }

    private enum Permission {
        case allowed, denied, cancelled
    }

    private let version: String
    private let send: Send
    private var initialized = false
    private var closed = false
    private var sessions: [UUID: [PresetEditMessage]] = [:]
    private var turns: [UUID: Turn] = [:]
    private var permissions: [String: CheckedContinuation<Permission, Never>] = [:]

    init(version: String, send: @escaping Send) {
        self.version = version
        self.send = send
    }

    func run() async {
        let input = AsyncStream<String> { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                while let line = readLine() { continuation.yield(line) }
                continuation.finish()
            }
        }
        for await line in input {
            receive(line)
            if closed { break }
        }
        closed = true
        let pending = turns
        for sessionID in pending.keys { cancel(sessionID) }
        for turn in pending.values { await turn.task.value }
    }

    private func receive(_ line: String) {
        let decoded: Any
        do {
            decoded = try JSONSerialization.jsonObject(with: Data(line.utf8), options: .fragmentsAllowed)
        } catch {
            return replyError(nil, code: -32700, message: "Parse error")
        }
        guard let object = decoded as? [String: Any], object["jsonrpc"] as? String == "2.0" else {
            return replyError(nil, code: -32600, message: "Invalid request")
        }
        let id = RequestID(object["id"])
        guard object["id"] == nil || id != nil else {
            return replyError(nil, code: -32600, message: "Invalid request ID")
        }
        guard let method = object["method"] as? String else {
            if object["method"] == nil, let id,
               (object["result"] != nil) != (object["error"] != nil) {
                receivePermission(id, result: object["result"] as? [String: Any])
                return
            }
            return replyError(id, code: -32600, message: "Invalid request")
        }
        guard let params = object["params"] as? [String: Any] ?? (object["params"] == nil ? [:] : nil) else {
            if let id { replyError(id, code: -32602, message: "Expected named parameters") }
            return
        }
        guard let id else {
            switch method {
            case "session/cancel":
                if let sessionID = sessionID(in: params) { cancel(sessionID) }
            case "$/cancel_request":
                if let request = RequestID(params["requestId"]),
                   let sessionID = turns.first(where: { $0.value.requestID == request })?.key {
                    cancel(sessionID)
                }
            default: break
            }
            return
        }

        switch method {
        case "initialize":
            guard !initialized, case .integer = RequestID(params["protocolVersion"]) else {
                return replyError(id, code: -32602, message: "Expected protocolVersion on the first initialize request")
            }
            initialized = true
            reply(id, result: [
                "protocolVersion": 1,
                "agentCapabilities": [String: Any](),
                "authMethods": [Any](),
                "agentInfo": ["name": "dial-oss", "title": "Dial OSS", "version": version],
            ])
        case "session/new":
            guard initialized else { return replyError(id, code: -32600, message: "Initialize ACP first") }
            guard let path = params["cwd"] as? String, path.hasPrefix("/"),
                  params["mcpServers"] == nil || params["mcpServers"] is [[String: Any]] else {
                return replyError(id, code: -32602, message: "Expected an absolute working directory and MCP server list")
            }
            // This agent uses the installed app's preset and shortcut services.
            // A workspace's MCP server configuration is never executed here.
            let sessionID = UUID()
            sessions[sessionID] = []
            reply(id, result: ["sessionId": sessionID.uuidString])
        case "session/prompt":
            beginTurn(id, params: params)
        default:
            replyError(id, code: -32601, message: "Method not found")
        }
    }

    private func beginTurn(_ id: RequestID, params: [String: Any]) {
        guard let sessionID = sessionID(in: params), var history = sessions[sessionID] else {
            return replyError(id, code: -32602, message: "Unknown session")
        }
        guard turns[sessionID] == nil, !turns.values.contains(where: { $0.requestID == id }) else {
            return replyError(id, code: -32600, message: "A prompt is already running in this session")
        }
        guard let parts = params["prompt"] as? [[String: Any]], let prompt = Self.prompt(from: parts) else {
            return replyError(id, code: -32602, message: "Expected a non-empty prompt with text or resource links")
        }
        history.append(.init(role: .user, text: prompt))
        sessions[sessionID] = history
        let task = Task { await runTurn(sessionID, messages: history) }
        turns[sessionID] = Turn(requestID: id, task: task)
    }

    private static func prompt(from parts: [[String: Any]]) -> String? {
        let contents = parts.compactMap { part -> String? in
            switch part["type"] as? String {
            case "text":
                return part["text"] as? String
            case "resource_link":
                guard let name = part["name"] as? String, let uri = part["uri"] as? String else { return nil }
                // A resource link is context for the planner, not an instruction
                // to open or fetch arbitrary files or URLs.
                return "Reference: \(String(reflecting: name)) (\(String(reflecting: uri)))"
            default: return nil
            }
        }
        guard contents.count == parts.count else { return nil }
        let prompt = contents.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return prompt.isEmpty ? nil : prompt
    }

    private func runTurn(_ sessionID: UUID, messages: [PresetEditMessage]) async {
        let result: TurnResult
        do {
            result = try await executeTurn(sessionID, messages: messages)
        } catch is CancellationError {
            turns[sessionID]?.cancelled = true
            result = TurnResult(message: nil)
        } catch {
            if let review = turns[sessionID]?.review { toolStatus(.failed, review: review, sessionID: sessionID) }
            result = TurnResult(message: error.localizedDescription)
        }
        guard let turn = turns[sessionID] else { return }
        if let review = turn.review, !result.applied {
            // Cancellation also cancels the turn task. Release the app's draft
            // from a fresh task that can finish the cleanup request.
            let send = self.send
            _ = await Task.detached { try? await send(.discard(review.id)) }.value
        }
        // A settled turn no longer needs its planner state in the app. Keep the
        // session busy until this cleanup finishes so it cannot cancel a retry.
        let send = self.send
        _ = await Task.detached { try? await send(.cancel(sessionID: sessionID)) }.value
        if let answer = result.message, result.applied || turns[sessionID]?.cancelled == false {
            text(answer, sessionID: sessionID)
            sessions[sessionID]?.append(.init(role: .assistant, text: answer, shortcuts: result.shortcuts))
        }
        let cancelled = turns.removeValue(forKey: sessionID)?.cancelled ?? false
        reply(turn.requestID, result: ["stopReason": cancelled ? "cancelled" : "end_turn"])
    }

    private struct TurnResult {
        let message: String?
        var shortcuts: [AppShortcutMatch]?
        var applied = false
    }

    private func executeTurn(_ sessionID: UUID, messages: [PresetEditMessage]) async throws -> TurnResult {
        for attempt in 0...1 {
            try Task.checkCancellation()
            let result = try await plan(sessionID, messages: messages)
            guard let review = result.review else {
                try Task.checkCancellation()
                guard let message = result.message else { throw DialAgentError.invalidResponse }
                finishProgress(sessionID)
                return TurnResult(message: message, shortcuts: result.shortcuts)
            }
            turns[sessionID]?.review = review
            try Task.checkCancellation()
            let permission = await requestApproval(for: review, sessionID: sessionID)
            try Task.checkCancellation()
            switch permission {
            case .denied:
                toolStatus(.failed, review: review, sessionID: sessionID)
                return TurnResult(message: String(localized: "The preset edit was declined."))
            case .cancelled:
                throw CancellationError()
            case .allowed:
                break
            }

            turns[sessionID]?.applying = true
            showProgress(String(localized: "Applying preset changes"), sessionID: sessionID)
            toolStatus(.inProgress, review: review, sessionID: sessionID)
            let applied = try await send(.apply(review.id))
            turns[sessionID]?.applying = false
            if applied.stale && attempt == 0 {
                toolStatus(.failed, review: review, sessionID: sessionID)
                _ = try? await send(.discard(review.id))
                turns[sessionID]?.review = nil
                guard turns[sessionID]?.cancelled == false else { throw CancellationError() }
                text(String(localized: "The affected mappings changed. I’ll regenerate the review for a new approval."), sessionID: sessionID)
                turns[sessionID]?.progress = []
                continue
            }
            guard let receipt = try applied.checked().receipt else { throw DialAgentError.invalidResponse }
            toolStatus(.completed, review: review, sessionID: sessionID)
            finishProgress(sessionID)
            let summary = receipt.changedRows == 1
                ? String(localized: "Applied one preset change. Use Edit → Undo in Dial OSS to revert it.")
                : String(localized: "Applied \(receipt.changedRows) changes in one transaction. Use Edit → Undo in Dial OSS to revert it.")
            let message = receipt.driverRefreshPending
                ? summary + "\n" + String(localized: "The saved mappings will reach the driver when it reconnects.")
                : summary
            return TurnResult(message: message, applied: true)
        }
        throw DialAgentError.invalidResponse
    }

    private func plan(_ sessionID: UUID, messages: [PresetEditMessage]) async throws -> PresetEditResponse {
        showProgress(String(localized: "Reading saved presets"), sessionID: sessionID)
        var progress = try await send(.plan(sessionID: sessionID, messages: messages)).checked()
        while true {
            if let stage = progress.stage {
                let title = switch stage {
                case .readingPresets: String(localized: "Reading saved presets")
                case .lookingUpShortcuts: String(localized: "Looking up application shortcuts")
                case .planning: String(localized: "Planning preset changes")
                case .reviewing: String(localized: "Reviewing preset changes")
                }
                showProgress(title, sessionID: sessionID)
            }
            if progress.finished { return progress }
            try await Task.sleep(for: .milliseconds(250))
            progress = try await send(.poll(sessionID: sessionID)).checked()
        }
    }

    private func cancel(_ sessionID: UUID) {
        guard let turn = turns[sessionID] else { return }
        turns[sessionID]?.cancelled = true
        if !turn.applying { turn.task.cancel() }
        if let permissionID = turn.permissionID {
            permissions.removeValue(forKey: permissionID)?.resume(returning: .cancelled)
        }
    }

    private func requestApproval(for review: PresetEditReview, sessionID: UUID) async -> Permission {
        showProgress(String(localized: "Waiting for approval"), sessionID: sessionID)
        let tool: [String: Any] = [
            "toolCallId": review.id.uuidString,
            "title": review.rows.count == 1 ? String(localized: "Apply one preset change")
                : String(localized: "Apply \(review.rows.count) preset changes"),
            "kind": "edit",
            "status": "pending",
            "content": [["type": "content", "content": ["type": "text", "text": Self.format(review)]]],
        ]
        update(sessionID, tool.merging(["sessionUpdate": "tool_call"]) { old, _ in old })
        let permissionID = "dial-permission-\(UUID().uuidString)"
        turns[sessionID]?.permissionID = permissionID
        return await withCheckedContinuation { continuation in
            guard !Task.isCancelled, !closed else { return continuation.resume(returning: .cancelled) }
            permissions[permissionID] = continuation
            write([
                "jsonrpc": "2.0", "id": permissionID, "method": "session/request_permission",
                "params": [
                    "sessionId": sessionID.uuidString, "toolCall": tool,
                    "options": [
                        ["optionId": "apply-once", "name": String(localized: "Apply once"), "kind": "allow_once"],
                        ["optionId": "reject", "name": String(localized: "Reject"), "kind": "reject_once"],
                    ],
                ],
            ])
            if closed { permissions.removeValue(forKey: permissionID)?.resume(returning: .cancelled) }
        }
    }

    private func receivePermission(_ id: RequestID, result: [String: Any]?) {
        guard case .string(let permissionID) = id,
              let continuation = permissions.removeValue(forKey: permissionID) else { return }
        let outcome = result?["outcome"] as? [String: Any]
        switch outcome?["outcome"] as? String {
        case "cancelled": continuation.resume(returning: .cancelled)
        case "selected" where outcome?["optionId"] as? String == "apply-once":
            continuation.resume(returning: .allowed)
        default: continuation.resume(returning: .denied)
        }
    }

    private static func format(_ review: PresetEditReview) -> String {
        let text = review.rows.map { row in
            let heading = [row.profileName, row.model.map { _ in "Ulanzi D100H" }, row.title].compactMap { $0 }
                .map { $0.replacingOccurrences(of: "\n", with: "\\n") }
                .joined(separator: " · ")
            let values = "\(String(reflecting: row.before)) → \(String(reflecting: row.after))"
            let source = row.shortcutSource.map { "\n\(String(localized: "Shortcut source")): \($0.source.title)" } ?? ""
            return "\(heading)\n\(values)\(source)"
        }.joined(separator: "\n\n")
        // Render user-supplied names and values verbatim in clients that treat
        // text content as Markdown.
        return text.components(separatedBy: "\n").map { "    " + $0 }.joined(separator: "\n")
    }

    private enum ToolStatus: String {
        case inProgress = "in_progress"
        case completed, failed
    }

    private func toolStatus(_ status: ToolStatus, review: PresetEditReview, sessionID: UUID) {
        update(sessionID, [
            "sessionUpdate": "tool_call_update", "toolCallId": review.id.uuidString, "status": status.rawValue,
        ])
    }

    private func showProgress(_ title: String, sessionID: UUID) {
        guard var progress = turns[sessionID]?.progress, progress.last != title else { return }
        progress.append(title)
        turns[sessionID]?.progress = progress
        sendProgress(progress, finished: false, sessionID: sessionID)
    }

    private func finishProgress(_ sessionID: UUID) {
        if let progress = turns[sessionID]?.progress {
            sendProgress(progress, finished: true, sessionID: sessionID)
        }
    }

    private func sendProgress(_ progress: [String], finished: Bool, sessionID: UUID) {
        let entries = progress.enumerated().map { index, title in
            ["content": title, "priority": "high", "status": finished || index < progress.count - 1 ? "completed" : "in_progress"]
        }
        update(sessionID, ["sessionUpdate": "plan", "entries": entries])
    }

    private func text(_ message: String, sessionID: UUID) {
        update(sessionID, ["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": message]])
    }

    private func sessionID(in params: [String: Any]) -> UUID? {
        (params["sessionId"] as? String).flatMap(UUID.init(uuidString:))
    }

    private func update(_ sessionID: UUID, _ data: [String: Any]) {
        write(["jsonrpc": "2.0", "method": "session/update", "params": ["sessionId": sessionID.uuidString, "update": data]])
    }

    private func reply(_ id: RequestID, result: [String: Any]) {
        write(["jsonrpc": "2.0", "id": id.json, "result": result])
    }

    private func replyError(_ id: RequestID?, code: Int, message: String) {
        write(["jsonrpc": "2.0", "id": id?.json ?? NSNull(), "error": ["code": code, "message": message]])
    }

    private func write(_ object: [String: Any]) {
        guard !closed else { return }
        do {
            var data = try JSONSerialization.data(withJSONObject: object)
            data.append(0x0A)
            try FileHandle.standardOutput.write(contentsOf: data)
        } catch {
            closed = true
            for sessionID in Array(turns.keys) { cancel(sessionID) }
        }
    }
}
