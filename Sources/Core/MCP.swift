import Foundation

// The Model Context Protocol server that Claude Code talks to. It speaks
// newline-delimited JSON-RPC 2.0 and offers tools only.

struct MCPTool: Equatable {
    let name: String
    let description: String
    let inputSchema: JSONValue
    /// The longest text it may answer with, in characters, for one that can say a great deal. Without this, Claude Code puts
    /// an answer of more than 50,000 into a file, and gives Claude only the start of it: Claude can't open that file here, and
    /// what was read would stay on the disk.
    var longestAnswer: Int?

    var json: JSONValue {
        var members: [String: JSONValue] = ["name": .string(name), "description": .string(description), "inputSchema": inputSchema]
        if let longestAnswer { members["_meta"] = ["anthropic/maxResultSizeChars": .int(longestAnswer)] }
        return .object(members)
    }
}

enum MCPContent: Equatable {
    case text(String)
    case image(base64: String, mimeType: String)

    var json: JSONValue {
        switch self {
        case .text(let text):
            return ["type": "text", "text": .string(text)]
        case .image(let base64, let mimeType):
            return ["type": "image", "data": .string(base64), "mimeType": .string(mimeType)]
        }
    }
}

struct MCPToolResult: Equatable {
    var content: [MCPContent]
    var isError: Bool

    static func text(_ text: String) -> MCPToolResult {
        MCPToolResult(content: [.text(text)], isError: false)
    }

    static func failure(_ text: String) -> MCPToolResult {
        MCPToolResult(content: [.text(text)], isError: true)
    }

    var json: JSONValue {
        ["content": .array(content.map(\.json)), "isError": .bool(isError)]
    }
}

/// One decoded message from the client.
enum MCPInbound: Equatable {
    case request(id: JSONValue, method: String, params: JSONValue)
    case notification(method: String)
    /// A reply to something the server sent. This server sends no requests, so it is ignored.
    case response
    /// Not valid JSON-RPC. `reply` is the error to send back.
    case malformed(reply: JSONValue)

    var isToolCall: Bool {
        if case .request(_, let method, _) = self { return method == "tools/call" }
        return false
    }
}

final class MCPServerCore {
    /// `useID` is Claude Code's own name for the call, the same as in its event stream.
    typealias ToolHandler = (_ name: String, _ arguments: JSONValue, _ useID: String?) async -> MCPToolResult

    /// Versions this server implements. A client asking for one of these gets it back.
    static let supportedProtocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    /// Offered when the client asks for a version this server does not know.
    static let fallbackProtocolVersion = "2025-06-18"

    let name: String
    let version: String
    private let handler: ToolHandler
    private let lock = NSLock()
    private var offered: [MCPTool]

    /// The tools on offer. They can change while a client is connected, which then has to be told
    /// (`toolsChangedNotification`). Read and set from any thread.
    var tools: [MCPTool] {
        get { lock.withLock { offered } }
        set { lock.withLock { offered = newValue } }
    }

    init(name: String, version: String, tools: [MCPTool], handler: @escaping ToolHandler) {
        self.name = name
        self.version = version
        offered = tools
        self.handler = handler
    }

    /// Tells a client that the tools are others now: it then asks for the list again.
    static let toolsChangedNotification: JSONValue = ["jsonrpc": "2.0", "method": "notifications/tools/list_changed"]

    // MARK: Decoding

    func decode(_ line: Data) -> MCPInbound {
        guard let message = try? JSONValue.parse(line) else {
            return .malformed(reply: Self.errorReply(id: .null, code: -32700, message: "Parse error"))
        }
        guard case .object(let members) = message else {
            return .malformed(reply: Self.errorReply(id: .null, code: -32600, message: "Invalid Request"))
        }

        let id = members["id"] ?? .null
        let hasValidID: Bool
        switch id {
        case .int, .string, .double: hasValidID = true
        default: hasValidID = false
        }

        guard let method = members["method"]?.stringValue else {
            if members["result"] != nil || members["error"] != nil { return .response }
            return .malformed(reply: Self.errorReply(id: hasValidID ? id : .null, code: -32600, message: "Invalid Request"))
        }

        if hasValidID {
            return .request(id: id, method: method, params: members["params"] ?? .object([:]))
        }
        return .notification(method: method)
    }

    // MARK: Responding

    /// The reply for a decoded message, or nil when none is owed.
    func respond(to inbound: MCPInbound) async -> JSONValue? {
        switch inbound {
        case .malformed(let reply):
            return reply
        case .notification, .response:
            return nil
        case .request(let id, let method, let params):
            return await respond(id: id, method: method, params: params)
        }
    }

    private func respond(id: JSONValue, method: String, params: JSONValue) async -> JSONValue {
        switch method {
        case "initialize":
            let requested = params["protocolVersion"]?.stringValue
            let agreed: String
            if let requested, Self.supportedProtocolVersions.contains(requested) {
                agreed = requested
            } else {
                agreed = Self.fallbackProtocolVersion
            }
            return Self.resultReply(id: id, result: [
                "protocolVersion": .string(agreed),
                "capabilities": ["tools": ["listChanged": true]],
                "serverInfo": ["name": .string(name), "version": .string(version)],
            ])

        case "ping":
            return Self.resultReply(id: id, result: [:])

        case "tools/list":
            return Self.resultReply(id: id, result: ["tools": .array(tools.map(\.json))])

        case "tools/call":
            guard let toolName = params["name"]?.stringValue else {
                return Self.errorReply(id: id, code: -32602, message: "Missing tool name")
            }
            guard tools.contains(where: { $0.name == toolName }) else {
                return Self.errorReply(id: id, code: -32602, message: "Unknown tool: \(toolName)")
            }
            var arguments = params["arguments"] ?? .object([:])
            if arguments.objectValue == nil { arguments = .object([:]) }
            let result = await handler(toolName, arguments, params["_meta"]?["claudecode/toolUseId"]?.stringValue)
            return Self.resultReply(id: id, result: result.json)

        // Harmless empty answers, in case a client asks without checking capabilities.
        case "resources/list":
            return Self.resultReply(id: id, result: ["resources": []])
        case "resources/templates/list":
            return Self.resultReply(id: id, result: ["resourceTemplates": []])
        case "prompts/list":
            return Self.resultReply(id: id, result: ["prompts": []])

        default:
            return Self.errorReply(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    /// Decodes and answers one line. Returns the reply line (without a newline), or nil.
    func handle(line: Data) async -> Data? {
        await respond(to: decode(line))?.serialized()
    }

    // MARK: Envelopes

    static func resultReply(id: JSONValue, result: JSONValue) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    static func errorReply(id: JSONValue, code: Int, message: String) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "error": ["code": .int(code), "message": .string(message)]]
    }
}
