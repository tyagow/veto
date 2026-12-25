import Foundation
import MiniBoxCore

/// Only the current HTTP turn carries this transcript. Keep results paired with their call IDs.
public struct PrismWebTools: Sendable {
    struct Call: Equatable, Sendable {
        var id = "", name = "", arguments = ""

        var request: PrismToolRequest? {
            guard let data = try? JSONDecoder().decode([String: String].self, from: Data(arguments.utf8)) else { return nil }
            switch name {
            case "web_search": return data["query"].map { .init(tool: .search, values: [$0]) }
            case "open_page": return data["url"].map { .init(tool: .open, values: [$0]) }
            default: return nil
            }
        }
    }

    var enabled: Bool
    var canConsultPi = false
    /// The parts of the app the private assistant may search. With this, no web tool is offered.
    var knowledge: [String] = []
    var rounds: [[(call: Call, output: String)]] = []

    static func supports(_ profile: PrismProfile) -> Bool {
        MiniBoxPrivateEndpoint.isPrivate(profile) && (profile.backend == .splashLocal ||
            (profile.backend == .openAICompatible && profile.model.localizedCaseInsensitiveContains("qwen")))
    }

    func apply(to payload: inout [String: Any], messages: [[String: Any]]) {
        func tool(_ name: String, _ key: String, _ description: String) -> [String: Any] {
            let parameters: [String: Any] = ["type": "object", "properties": [key: ["type": "string"]],
                                              "required": [key], "additionalProperties": false]
            return ["type": "function", "function": ["name": name, "description": description, "parameters": parameters]]
        }
        var tools: [[String: Any]] = []
        if !knowledge.isEmpty {
            func reader(_ name: String, _ description: String, _ properties: [String: Any], required: [String]) -> [String: Any] {
                ["type": "function", "function": ["name": name, "description": description, "parameters": [
                    "type": "object", "properties": properties, "required": required, "additionalProperties": false] as [String: Any]] as [String: Any]]
            }
            tools = [
                reader("buscar_no_veto", "Procura por palavras no que o app guardou. Sem texto, devolve o mais recente.", [
                    "texto": ["type": "string", "description": "2 a 5 palavras do assunto"],
                    "fonte": ["type": "string", "enum": knowledge, "description": "Só esta parte do app"],
                    "dias": ["type": "integer", "description": "Só os últimos dias. 1 é hoje"],
                ], required: ["texto"]),
                reader("abrir_no_veto", "Lê um item inteiro.", ["codigo": ["type": "string", "description": "O código do item, como F1"]], required: ["codigo"]),
                reader("propor_lembranca", "Sugere guardar um fato duradouro que a pessoa contou sobre si.",
                       ["fato": ["type": "string", "description": "Uma frase curta sobre a pessoa"]], required: ["fato"]),
            ]
        } else if enabled || !rounds.isEmpty {
            tools.append(tool("web_search", "query", "Search the web only for current facts."))
            tools.append(tool("open_page", "url", "Read a public page from the user or search results."))
        }
        if canConsultPi {
            tools.append(tool("consultar_pi", "pedido", """
                Consulta privada de leitura. Use para obter dados reais deste Mac, como espaço livre,
                pendências e respostas do Radar, conversas, capturas ou arquivos da pasta aberta.
                Não use para instruções gerais, exemplos, revisão de texto ou se o usuário dispensou a consulta.
                """))
        }
        payload["tools"] = tools
        if !enabled && !canConsultPi { payload["tool_choice"] = "none" }
        var transcript = messages
        for round in rounds {
            let calls = round.map { call, _ in
                ["id": call.id, "type": "function", "function": ["name": call.name, "arguments": call.arguments]] as [String: Any]
            }
            transcript.append(["role": "assistant", "content": "", "tool_calls": calls])
            for (call, output) in round {
                transcript.append(["role": "tool", "tool_call_id": call.id, "content": output])
            }
        }
        payload["messages"] = transcript
    }
}

/// A tool that the model asked for in its own text. Local servers return the request as plain text.
struct PrismToolRequest: Hashable, Sendable {
    enum Tool: Hashable, Sendable { case search, open, unknown(String) }
    let tool: Tool
    let values: [String]
}

enum PrismToolText {
    private static let markers = ["<tool_call>", "<function="]

    /// Reads the Qwen form (`<function=web_search><parameter=queries>`) and the JSON form (`{"name":…,"arguments":…}`).
    static func requests(in text: String) -> [PrismToolRequest] {
        blocks(in: text).flatMap { range -> [PrismToolRequest] in
            let body = String(text[range])
            if let start = body.firstIndex(of: "{"), !body.contains("<function="), let end = body.lastIndex(of: "}"), start < end,
               let call = (try? JSONSerialization.jsonObject(with: Data(body[start...end].utf8))) as? [String: Any] {
                let raw = call["arguments"] ?? call["parameters"]
                let decoded = (raw as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
                return [request(call["name"] as? String ?? "", arguments: (decoded ?? raw) as? [String: Any] ?? [:])]
            }
            return body.components(separatedBy: "<function=").dropFirst().map { part in
                var arguments: [String: Any] = [:]
                for field in part.components(separatedBy: "<parameter=").dropFirst() {
                    guard let close = field.firstIndex(of: ">") else { continue }
                    let rest = field[field.index(after: close)...]
                    let value = rest.components(separatedBy: "</parameter>")[0].trimmingCharacters(in: .whitespacesAndNewlines)
                    arguments[String(field[..<close])] = (try? JSONSerialization.jsonObject(with: Data(value.utf8))) ?? value
                }
                return request(String(part.prefix { $0 != ">" && !$0.isNewline }), arguments: arguments)
            }
        }
    }

    /// The text without tool requests. It also holds back a request that is still arriving.
    static func visible(_ text: String) -> String {
        var result = text
        for range in blocks(in: text).reversed() { result.removeSubrange(range) }
        for marker in markers {
            for size in stride(from: marker.count - 1, to: 1, by: -1) where result.hasSuffix(marker.prefix(size)) {
                result.removeLast(size)
                break
            }
        }
        return result.count == text.count ? text : result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A request inside a code block is an example for the reader, not a request.
    private static func blocks(in text: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        var cursor = text.startIndex
        while let start = markers.compactMap({ text.range(of: $0, range: cursor..<text.endIndex) }).min(by: { $0.lowerBound < $1.lowerBound }) {
            let fences = text[..<start.lowerBound].components(separatedBy: "```").count - 1
            guard fences.isMultiple(of: 2) else { cursor = start.upperBound; continue }
            let closing = text[start] == "<tool_call>" ? "</tool_call>" : "</function>"
            let end = text.range(of: closing, range: start.upperBound..<text.endIndex)?.upperBound ?? text.endIndex
            found.append(start.lowerBound..<end)
            cursor = end
        }
        return found
    }

    private static func request(_ name: String, arguments: [String: Any]) -> PrismToolRequest {
        let key = name.lowercased()
        let tool: PrismToolRequest.Tool = key.contains("search") ? .search
            : ["open", "fetch", "read", "visit", "browse", "page"].contains(where: key.contains) ? .open : .unknown(name)
        let preferred = arguments.filter { ["query", "queries", "q", "url", "urls", "link"].contains($0.key.lowercased()) }
        let values = (preferred.isEmpty ? arguments : preferred).sorted { $0.key < $1.key }.flatMap { _, value -> [String] in
            (value as? [Any])?.compactMap { $0 as? String } ?? [value as? String].compactMap { $0 }
        }
        return .init(tool: tool, values: values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
    }
}

/// Runs the tools that the model asks for, gives the results back, and asks again until there is an answer.
@MainActor
struct PrismToolLoop {
    struct NoAnswer: LocalizedError {
        var errorDescription: String? { L("O modelo não concluiu a consulta. Tente de novo ou troque o modelo.") }
    }

    static let maxRounds = 3
    private static let maxPerRound = 3

    /// Off when the conversation holds private evidence, because a search sends words to the web.
    var isAllowed = true
    var consultPi: (@MainActor () async throws -> PrismExecutionResult)?
    /// Pages that the user or a search gave. The model cannot invent an address, so a page cannot pull data out.
    var knownPages: Set<String> = []
    var search: @MainActor (String) async -> PrismWebSearchBundle
    var open: @MainActor (String) async -> String?
    var onStep: @MainActor (String) -> Void = { _ in }
    var onSources: @MainActor ([PrismWebSource]) -> Void = { _ in }

    static func note(today: Date = Date()) -> String {
        """
        Today is \(today.formatted(.iso8601.year().month().day())). You have two tools. Use them ONLY when the answer strictly needs live web facts you do not already have. Do NOT call tools for analysis, writing, coding, or anything already present in the prompt.
        To use a tool, write only this and stop:
        <tool_call>
        {"name": "web_search", "arguments": {"queries": ["first search", "second search"]}}
        </tool_call>
        or
        <tool_call>
        {"name": "open_page", "arguments": {"url": "an address from the results or from the user"}}
        </tool_call>
        The results arrive in the next message. Once results are provided, answer the user directly in clean Markdown with links to the sources you used.
        """
    }

    static func noToolsNote() -> String {
        "Tools are OFF for this response. Answer the user directly in clean Markdown using everything you know and any search results already provided above. NEVER output <tool_call>, <function=...>, or any tool invocation."
    }

    func run(
        context: String?,
        ask: @MainActor (_ context: String?, _ web: PrismWebTools) async throws -> PrismExecutionResult
    ) async throws -> (result: PrismExecutionResult, text: String) {
        var parts = [context].compactMap { $0 }
        var pages = Set(knownPages.map(Self.key))
        var done = Set<String>()
        var web = PrismWebTools(enabled: isAllowed)
        var isForcedFinal = false

        for round in 0...Self.maxRounds {
            web.canConsultPi = consultPi != nil && round == 0 && context == nil
            let result = try await ask(parts.isEmpty ? nil : parts.joined(separator: "\n\n"), web)
            // Pi has already executed its tools. Never replay agent output as web requests.
            if result.profile.backend == .piCLI { return (result, result.cleanedMarkdown) }
            if !result.webCalls.isEmpty {
                guard PrismWebTools.supports(result.profile), round < Self.maxRounds else { throw NoAnswer() }
                if let call = result.webCalls.first(where: { $0.name == "consultar_pi" }) {
                    guard web.canConsultPi, result.webCalls.count == 1, let consultPi,
                          let args = try? JSONDecoder().decode([String: String].self, from: Data(call.arguments.utf8)),
                          args["pedido"]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { throw NoAnswer() }
                    try Task.checkCancellation()
                    // The model decides whether to consult. Only the original request goes to Pi.
                    let answer = try await consultPi()
                    return (answer, answer.cleanedMarkdown)
                }
                guard web.enabled else { throw NoAnswer() }
                var replies: [(PrismWebTools.Call, String)] = []
                var found = false
                for (index, call) in result.webCalls.enumerated() {
                    try Task.checkCancellation()
                    var output: [String] = []
                    if index < Self.maxPerRound, let request = call.request {
                        output = await perform([request], pages: &pages, done: &done)
                    }
                    found = found || !output.isEmpty
                    replies.append((call, output.isEmpty ? "No new result. Answer from available evidence." : output.joined(separator: "\n")))
                }
                web.rounds.append(replies)
                web.enabled = found && round < Self.maxRounds - 1
                continue
            }
            // On Splash, only the structured channel can authorize a search. Text may quote an example.
            if PrismWebTools.supports(result.profile) { return (result, result.cleanedMarkdown) }
            let requests = PrismToolText.requests(in: result.cleanedMarkdown)
            let text = PrismToolText.visible(result.cleanedMarkdown)
            if requests.isEmpty || isForcedFinal || round == Self.maxRounds {
                guard !text.isEmpty else { throw NoAnswer() }
                return (result, text)
            }
            try Task.checkCancellation()
            var nextFinal = round == Self.maxRounds - 1
            if isAllowed {
                let found = await perform(requests, pages: &pages, done: &done)
                try Task.checkCancellation()
                if found.isEmpty {
                    nextFinal = true
                    parts.append("Those tool calls were already executed or produced no new results.")
                } else {
                    parts += found
                }
            } else {
                nextFinal = true
                parts.append("The tools are off in this conversation because it has private content. Say what you could not check.")
            }
            if nextFinal {
                web.enabled = false
                isForcedFinal = true
                parts.append("No more tools are available. Answer the user now with what you have. Do not write a tool call.")
            }
        }
        throw NoAnswer()
    }

    private func perform(_ requests: [PrismToolRequest], pages: inout Set<String>, done: inout Set<String>) async -> [String] {
        var queries: [String] = [], addresses: [String] = [], output: [String] = []
        for request in requests {
            switch request.tool {
            case .search: queries += request.values
            case .open: addresses += request.values
            case .unknown(let name): output.append("The tool \(name) does not exist. Only web_search and open_page exist.")
            }
        }
        for query in queries.filter({ done.insert("search " + $0.lowercased()).inserted }).prefix(Self.maxPerRound) {
            onStep(L("Buscando “\(query)”"))
            let bundle = await search(query)
            guard !Task.isCancelled else { return output }
            onSources(bundle.sources)
            pages.formUnion(bundle.sources.map { Self.key($0.url) })
            output.append(bundle.sources.isEmpty ? "The search “\(query)” found nothing." : bundle.formattedPromptBlock(maxTotalCharacters: 6_000))
        }
        for address in addresses.filter({ done.insert("open " + Self.key($0)).inserted }).prefix(Self.maxPerRound) {
            guard pages.contains(Self.key(address)), Self.isPublic(address) else {
                output.append("The page \(address) was not opened. Only addresses from the user or from a search can be opened.")
                continue
            }
            onStep(L("Lendo \(PrismWebSource.extractDomain(from: address))"))
            let body = await open(address)
            guard !Task.isCancelled else { return output }
            output.append(body.map { "CONTENT OF \(address):\n\($0)" } ?? "The page \(address) could not be read.")
        }
        return output
    }

    static func addresses(in text: String) -> [String] {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let matches = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        return matches.compactMap { $0.url?.absoluteString }.filter { $0.hasPrefix("http") }
    }

    private static func key(_ address: String) -> String {
        let text = address.lowercased()
        return text.hasSuffix("/") ? String(text.dropLast()) : text
    }

    /// A web page must not send the app to a server inside the user's own network.
    nonisolated static func isPublic(_ address: String) -> Bool {
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              // "localhost." is "localhost", and a name that ends in a number is an address: "0x7f.1" is 127.0.0.1.
              let host = url.host?.lowercased().split(separator: ".").joined(separator: "."), host.contains("."), !host.contains(":") else { return false }
        let isNumeric = host.split(separator: ".").last?.first?.isNumber == true
        return !isNumeric && ![".local", ".internal", ".lan", ".home", ".ts.net", ".localhost"].contains(where: host.hasSuffix)
    }
}
