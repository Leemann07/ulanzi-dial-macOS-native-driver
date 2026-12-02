import CoreFoundation
import Foundation

struct MCPTool {
    let name: String
    let description: String
    let inputSchema: [String: Any]
    var openWorld = false
    let call: ([String: Any]) async throws -> [String: Any]

    var metadata: [String: Any] {
        [
            "name": name,
            "description": description,
            "inputSchema": inputSchema,
            "annotations": ["readOnlyHint": true, "openWorldHint": openWorld],
        ]
    }
}

struct MCPServer {
    private static let modernVersion = "2026-07-28"
    private static let legacyVersions = ["2025-11-25", "2025-06-18", "2025-03-26"]
    private static let supportedVersions = [modernVersion] + legacyVersions
    private static let namespace = "io.modelcontextprotocol/"
    private static let capabilities: [String: Any] = ["tools": [String: Any]()]

    let tools: [MCPTool]
    private let serverInfo: [String: String]
    private var legacyVersion: String?

    init(tools: [MCPTool], serverVersion: String = "1.0.0") {
        self.tools = tools
        serverInfo = ["name": "dial-oss-mcp", "version": serverVersion]
    }

    mutating func run() async {
        let output = FileHandle.standardOutput
        while let line = readLine() {
            guard let reply = await response(to: line) else { continue }
            do {
                var data = try JSONSerialization.data(withJSONObject: reply, options: .sortedKeys)
                data.append(0x0A)
                try output.write(contentsOf: data)
            } catch {
                // A closed stdout is the end of the harness connection.
                return
            }
        }
    }

    mutating func response(to line: String) async -> Any? {
        let message: Any
        do {
            message = try JSONSerialization.jsonObject(with: Data(line.utf8), options: .fragmentsAllowed)
        } catch {
            return RPCError(code: -32700, message: "Parse error").reply(id: NSNull())
        }

        // Batch reception is required by the March 2025 revision only.
        if legacyVersion == "2025-03-26", let batch = message as? [Any], !batch.isEmpty {
            var replies: [[String: Any]] = []
            for entry in batch {
                if let response = await reply(to: entry) { replies.append(response) }
            }
            return replies.isEmpty ? nil : replies
        }
        return await reply(to: message)
    }

    private mutating func reply(to message: Any) async -> [String: Any]? {
        let object = message as? [String: Any]
        let id = object?["id"].flatMap(Self.requestID)
        guard let object, object["jsonrpc"] as? String == "2.0",
              let method = object["method"] as? String, object["id"] == nil || id != nil else {
            return RPCError(code: -32600, message: "Invalid request").reply(id: id ?? NSNull())
        }
        guard let id else { return nil }

        do {
            let params = try Self.parameters(object["params"])
            let result = try await handle(method, params: params)
            guard JSONSerialization.isValidJSONObject(result) else {
                throw RPCError(code: -32603, message: "Invalid server result")
            }
            return ["jsonrpc": "2.0", "id": id, "result": result]
        } catch let error as RPCError {
            return error.reply(id: id)
        } catch {
            return RPCError(code: -32603, message: "Internal error").reply(id: id)
        }
    }

    private mutating func handle(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        let meta = try Self.parameters(params["_meta"])
        let version = meta[Self.namespace + "protocolVersion"]
        let clientCapabilities = meta[Self.namespace + "clientCapabilities"]
        if method == "server/discover" || version != nil || clientCapabilities != nil {
            guard let version = version as? String else {
                throw RPCError.invalidParams("Missing MCP protocol version in _meta")
            }
            guard version == Self.modernVersion else {
                throw RPCError(code: -32022, message: "Unsupported protocol version", data: [
                    "supported": Self.supportedVersions, "requested": version,
                ])
            }
            guard clientCapabilities is [String: Any] else {
                throw RPCError.invalidParams("Missing MCP client capabilities in _meta")
            }
            let result = method == "server/discover" ?
                ["supportedVersions": Self.supportedVersions, "capabilities": Self.capabilities] :
                try await operation(method, params: params, structuredContent: true)
            return result.merging([
                "resultType": "complete",
                "_meta": [Self.namespace + "serverInfo": serverInfo],
            ]) { _, metadata in metadata }
        }

        if method == "initialize" {
            guard legacyVersion == nil else { throw RPCError.invalidParams("MCP is already initialized") }
            guard let requested = params["protocolVersion"] as? String,
                  params["capabilities"] is [String: Any],
                  let clientInfo = params["clientInfo"] as? [String: Any],
                  clientInfo["name"] is String, clientInfo["version"] is String else {
                throw RPCError.invalidParams("Expected protocolVersion, capabilities, and clientInfo")
            }
            let version = Self.legacyVersions.contains(requested) ? requested : Self.legacyVersions[0]
            legacyVersion = version
            return ["protocolVersion": version, "capabilities": Self.capabilities, "serverInfo": serverInfo]
        }
        guard method == "ping" || legacyVersion != nil else {
            throw RPCError.invalidParams("Initialize MCP or provide per-request MCP metadata")
        }
        return try await operation(method, params: params, structuredContent: legacyVersion != "2025-03-26")
    }

    private func operation(
        _ method: String, params: [String: Any], structuredContent: Bool
    ) async throws -> [String: Any] {
        switch method {
        case "ping":
            return [:]
        case "tools/list":
            guard params["cursor"] == nil else { throw RPCError.invalidParams("Invalid tool list cursor") }
            return ["tools": tools.map(\.metadata)]
        case "tools/call":
            guard let name = params["name"] as? String else {
                throw RPCError.invalidParams("Expected a tool name")
            }
            guard let tool = tools.first(where: { $0.name == name }) else {
                throw RPCError.invalidParams("Unknown tool: \(name)")
            }
            let arguments = try Self.parameters(params["arguments"])
            let value: [String: Any]
            do {
                value = try await tool.call(arguments)
            } catch {
                return ["isError": true, "content": [["type": "text", "text": error.localizedDescription]]]
            }
            let encoded = try JSONSerialization.data(withJSONObject: value, options: .sortedKeys)
            var result: [String: Any] = ["content": [["type": "text", "text": String(decoding: encoded, as: UTF8.self)]]]
            if structuredContent { result["structuredContent"] = value }
            return result
        default:
            throw RPCError(code: -32601, message: "Method not found")
        }
    }

    private static func parameters(_ value: Any?) throws -> [String: Any] {
        guard let value else { return [:] }
        guard let object = value as? [String: Any] else {
            throw RPCError.invalidParams("Expected an object")
        }
        return object
    }

    private static func requestID(_ value: Any) -> Any? {
        if value is String { return value }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue.rounded(.towardZero) == number.doubleValue else { return nil }
        return number
    }
}

private struct RPCError: Error {
    let code: Int
    let message: String
    var data: [String: Any]?

    static func invalidParams(_ message: String) -> Self { Self(code: -32602, message: message) }

    func reply(id: Any) -> [String: Any] {
        var error: [String: Any] = ["code": code, "message": message]
        error["data"] = data
        return ["jsonrpc": "2.0", "id": id, "error": error]
    }
}
