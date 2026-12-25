import Foundation

/// How a server talks. It is not a company: most of them speak `chat`.
public enum VetoWire: String, Codable, Sendable, CaseIterable {
    /// The Veto on the Mac, which has readers of its own.
    case mac
    /// POST /chat/completions
    case chat
    /// POST /messages
    case messages
}

/// Known addresses, so a pasted key is enough. No one of them is preferred, and any other address works too.
public struct VetoPreset: Identifiable, Hashable, Sendable {
    public var name: String
    public var base: String
    public var wire: VetoWire = .chat
    /// How its keys begin. Empty when they have no mark.
    public var prefix = ""
    public var id: String { base }

    public static let all: [VetoPreset] = [
        .init(name: "Anthropic", base: "https://api.anthropic.com/v1", wire: .messages, prefix: "sk-ant-"),
        .init(name: "Cerebras", base: "https://api.cerebras.ai/v1", prefix: "csk-"),
        .init(name: "DeepSeek", base: "https://api.deepseek.com/v1"),
        .init(name: "Google Gemini", base: "https://generativelanguage.googleapis.com/v1beta/openai", prefix: "AIza"),
        .init(name: "Groq", base: "https://api.groq.com/openai/v1", prefix: "gsk_"),
        .init(name: "Mistral", base: "https://api.mistral.ai/v1"),
        .init(name: "OpenAI", base: "https://api.openai.com/v1", prefix: "sk-proj-"),
        .init(name: "OpenRouter", base: "https://openrouter.ai/api/v1", prefix: "sk-or-"),
        .init(name: "Together", base: "https://api.together.xyz/v1", prefix: "tgp_"),
        .init(name: "xAI", base: "https://api.x.ai/v1", prefix: "xai-")
    ]

    /// Nil when the key has no mark: then the person says whose it is.
    public static func of(key: String) -> VetoPreset? {
        all.first { !$0.prefix.isEmpty && key.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix($0.prefix) }
    }
}

/// One way to read: a model of the Mac, or a model of a server with its own key.
public struct VetoConnection: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var wire: VetoWire
    public var base: String
    public var model: String
    /// The key is kept apart, under this name. Models of one server share it. Nil when none is needed.
    public var keyName: String?

    public init(id: String = UUID().uuidString, name: String, wire: VetoWire, base: String, model: String, keyName: String? = nil) {
        self.id = id; self.name = name; self.wire = wire; self.model = model; self.keyName = keyName
        self.base = base.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: ["/"])
    }
}

/// Which reader answers. The person fills three places, and any reader fits in any of them.
public struct VetoChoices: Codable, Equatable, Sendable {
    public var connections: [VetoConnection] = []
    public var usual: String?
    /// The button on the card. With none, the card has no such button.
    public var strong: String?
    /// When the first one does not answer.
    public var spare: String?

    public init(connections: [VetoConnection] = [], usual: String? = nil, strong: String? = nil, spare: String? = nil) {
        self.connections = connections; self.usual = usual; self.strong = strong; self.spare = spare
    }

    public func connection(_ id: String?) -> VetoConnection? { id.flatMap { id in connections.first { $0.id == id } } }

    /// Who is asked, in order. Nobody is asked twice.
    public func order(strong wantsStrong: Bool = false) -> [VetoConnection] {
        var seen = Set<String>()
        return [wantsStrong ? strong : nil, usual, spare].compactMap(connection).filter { seen.insert($0.id).inserted }
    }

    /// A new reader takes the empty place where it is needed, so one pasted key already works.
    public mutating func add(_ new: VetoConnection) {
        connections.removeAll { $0.id == new.id }
        connections.append(new)
        if usual == nil { usual = new.id } else if spare == nil, new.wire != .mac, connection(usual)?.wire == .mac { spare = new.id }
    }

    public mutating func remove(_ id: String) {
        connections.removeAll { $0.id == id }
        if usual == id { usual = spare ?? connections.first?.id }
        if strong == id { strong = nil }
        if spare == id || spare == usual { spare = nil }
    }
}
