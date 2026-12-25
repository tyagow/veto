import Foundation

/// Metadata & handler for a tool exposed through the Unified MiniBox MCP Hub (`127.0.0.1:4789/mcp`).
/// Pure `MiniBoxCore` contract (Rule R02) so any mini-app can expose MCP tools to external AI agents
/// (Claude Code, Codex, Antigravity, Cursor, OpenClaw, etc.) with zero cross-module imports.
public struct MiniBoxMCPTool: Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let ownerAppID: String
    public let description: String
    /// Raw JSON string describing the tool's JSON Schema `inputSchema` object (Sendable & thread-safe).
    public let inputSchemaJSON: String
    /// Async handler receiving JSON-encoded arguments string and returning `(textResult, isError)`.
    public let handler: @MainActor @Sendable (String) async -> (text: String, isError: Bool)

    public init(
        name: String,
        ownerAppID: String,
        description: String,
        inputSchemaJSON: String,
        handler: @escaping @MainActor @Sendable (String) async -> (text: String, isError: Bool)
    ) {
        self.name = name
        self.ownerAppID = ownerAppID
        self.description = description
        self.inputSchemaJSON = inputSchemaJSON
        self.handler = handler
    }

    public func parsedInputSchema() -> [String: Any] {
        guard let data = inputSchemaJSON.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ["type": "object", "properties": [String: Any]()]
        }
        return obj
    }
}

/// Decoupled registry where every MiniBox mini-app registers its MCP tools at startup.
/// Served automatically by the Unified MiniBox MCP Hub (`127.0.0.1:4789/mcp`).
@MainActor
public final class MiniBoxMCPRegistry {
    public static let shared = MiniBoxMCPRegistry()
    public nonisolated static let portKey = "minibox.ticker.mcpPort"
    public nonisolated static let defaultPort = 4789

    public nonisolated static func port(in defaults: UserDefaults) -> Int {
        let value = defaults.integer(forKey: portKey)
        return (1024...65535).contains(value) ? value : defaultPort
    }

    public private(set) var tools: [MiniBoxMCPTool] = []

    private init() {}

    public func register(_ tool: MiniBoxMCPTool) {
        if let idx = tools.firstIndex(where: { $0.name == tool.name }) {
            tools[idx] = tool
        } else {
            tools.append(tool)
        }
    }

    public func unregister(name: String) {
        tools.removeAll(where: { $0.name == name })
    }

    public func tool(named name: String) -> MiniBoxMCPTool? {
        tools.first(where: { $0.name == name })
    }

    /// Invokes a registered cross-app MCP tool with a dictionary of arguments.
    public func invoke(
        name: String,
        arguments: [String: Any]
    ) async -> (text: String, isError: Bool)? {
        guard let tool = tool(named: name) else { return nil }
        let jsonStr: String
        if let data = try? JSONSerialization.data(withJSONObject: arguments),
           let s = String(data: data, encoding: .utf8) {
            jsonStr = s
        } else {
            jsonStr = "{}"
        }
        return await tool.handler(jsonStr)
    }

    /// Helper for parsing a JSON arguments string inside a `MiniBoxMCPTool` handler.
    public static func decodeArguments(_ jsonString: String) -> [String: Any] {
        guard let data = jsonString.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return dict
    }
}
