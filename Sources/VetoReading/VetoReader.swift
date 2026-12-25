import Foundation
import Vision
import os

/// What is sent to be read.
public struct VetoInput: Codable, Equatable, Sendable {
    public var jpeg: Data?
    public var text: String
    public var link: String?
    /// Which reader of the Mac. Nil is the one that lives there.
    public var reader: String?
    /// What the person wants to know about it. Nil is the usual summary.
    public var ask: String?
    public init(jpeg: Data? = nil, text: String = "", link: String? = nil, reader: String? = nil, ask: String? = nil) {
        self.jpeg = jpeg; self.text = text; self.link = link; self.reader = reader; self.ask = ask
    }
}

/// One line of what the Mac answers.
public struct VetoNews: Codable, Equatable, Sendable {
    public var essence: VetoEssence?
    /// "Página inteira" or "Tela".
    public var source: String?
    public var reader: String?
    public var problem: String?
    public init(essence: VetoEssence? = nil, source: String? = nil, reader: String? = nil, problem: String? = nil) {
        self.essence = essence; self.source = source; self.reader = reader; self.problem = problem
    }
}

/// Where the thing is after it was sent to the Mac.
public enum VetoOnMac: Sendable {
    case open
    /// Somebody is in a call there, and the display may be shared: it waits in the history.
    case kept
    case away
}

/// A reader that the Mac offers.
public struct VetoMacReader: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var group: String
    public init(id: String, name: String, group: String) { self.id = id; self.name = name; self.group = group }
}

public enum VetoReaderError: Error, Equatable, Sendable {
    case away, key, model, limit, empty, refused(Int), said(String)

    public var words: String {
        switch self {
        case .away: "Não respondeu. Veja a internet ou a Tailscale."
        case .key: "A chave não foi aceita."
        case .model: "Este modelo não existe mais nessa empresa."
        case .limit: "O limite ou o saldo dessa chave acabou."
        case .empty: "Respondeu sem nenhum ponto."
        case .refused(let code): "O servidor recusou o pedido (\(code))."
        case .said(let words): words
        }
    }

    static func of(status: Int) -> VetoReaderError? {
        switch status {
        case 200..<300: nil
        case 401, 403: .key
        case 404: .model
        case 402, 429: .limit
        default: .refused(status)
        }
    }
}

/// Asks one connection. It knows two ways to talk and no company.
public struct VetoReader: Sendable {
    public var connection: VetoConnection
    public var key: String
    public var session: URLSession

    public init(_ connection: VetoConnection, key: String = "", session: URLSession = .shared) { self.connection = connection; self.key = key; self.session = session }

    private func request(_ path: String, seconds: TimeInterval) throws -> URLRequest {
        guard let url = URL(string: connection.base + path) else { throw VetoReaderError.away }
        var request = URLRequest(url: url, timeoutInterval: seconds)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        switch connection.wire {
        case .mac: break
        case .chat: if !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        case .messages:
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        return request
    }

    /// True when the Mac is there. A server on the internet is asked directly.
    public func answers(within seconds: TimeInterval) async -> Bool {
        guard connection.wire == .mac, let request = try? request("/v1/ready", seconds: seconds) else { return connection.wire != .mac }
        return ((try? await session.data(for: request))?.1 as? HTTPURLResponse)?.statusCode == 200
    }

    /// Puts it on the screen of the Mac.
    public func open(_ input: VetoInput) async -> VetoOnMac {
        guard connection.wire == .mac, var request = try? request("/v1/open", seconds: 12) else { return .away }
        request.httpMethod = "POST"
        request.httpBody = try? JSONEncoder().encode(input)
        switch ((try? await session.data(for: request))?.1 as? HTTPURLResponse)?.statusCode {
        case 200: return .open
        case 202: return .kept
        default: return .away
        }
    }

    public func macReaders() async throws -> [VetoMacReader] {
        try JSONDecoder().decode([VetoMacReader].self, from: try await get("/v1/readers"))
    }

    /// The models that this key can use, as the server names them.
    public func models() async throws -> [String] {
        struct List: Decodable { struct Item: Decodable { var id: String }; var data: [Item] }
        let data = try await get(connection.wire == .messages ? "/models?limit=100" : "/models")
        // Some servers send the list with no box around it.
        let items = try (try? JSONDecoder().decode(List.self, from: data).data) ?? JSONDecoder().decode([List.Item].self, from: data)
        let other = /embed|whisper|tts|audio|image|moderation|realtime|transcribe|dall|sora|veo|imagen|rerank|guard|speech/.ignoresCase()
        return items.map { $0.id.replacingOccurrences(of: "models/", with: "") }.filter { !$0.contains(other) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func get(_ path: String) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: try request(path, seconds: 12))
            if let error = VetoReaderError.of(status: (response as? HTTPURLResponse)?.statusCode ?? 0) { throw error }
            return data
        } catch is URLError { throw VetoReaderError.away }
    }

    public func read(_ input: VetoInput, onNews: @Sendable (VetoNews) async -> Void) async throws -> VetoEssence {
        do {
            if connection.wire == .mac { return try await readOnMac(input, onNews: onNews) }
            var input = input, source = "Tela"
            if input.text.isEmpty, let link = input.link.flatMap(URL.init(string:)), let page = await VetoPage.read(link) { input.text = page; source = "Página inteira" }
            // The whole page says more than the picture of its top, and is read sooner.
            if !input.text.isEmpty { input.jpeg = nil }
            await onNews(VetoNews(source: source, reader: connection.name))
            do { return try await ask(input, onNews: onNews) } catch VetoReaderError.refused(let code) where input.jpeg != nil && code != 500 {
                // A model with no eyes still reads the words.
                input.text = await VetoWords.inside(input.jpeg ?? Data()); input.jpeg = nil
                guard !input.text.isEmpty else { throw VetoReaderError.refused(code) }
                return try await ask(input, onNews: onNews)
            }
        } catch let error as URLError { throw error.code == .cancelled ? CancellationError() : VetoReaderError.away }
    }

    private func readOnMac(_ input: VetoInput, onNews: @Sendable (VetoNews) async -> Void) async throws -> VetoEssence {
        var input = input
        input.reader = connection.model.isEmpty ? nil : connection.model
        var request = try request("/v1/read", seconds: 90)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(input)
        let (bytes, response) = try await session.bytes(for: request)
        if (response as? HTTPURLResponse)?.statusCode != 200 { throw VetoReaderError.away }
        var last: VetoEssence?
        for try await line in bytes.lines {
            guard let news = try? JSONDecoder().decode(VetoNews.self, from: Data(line.utf8)) else { continue }
            if let problem = news.problem { throw VetoReaderError.said(problem) }
            if let essence = news.essence { last = essence }
            await onNews(news)
        }
        guard let last, !last.points.isEmpty else { throw VetoReaderError.empty }
        return last
    }

    /// How little each server lets its models think first. Asked one time, then remembered.
    private static let efforts = ["none", "low", nil]
    private static let known = OSAllocatedUnfairLock(initialState: [String: Int]())

    private func ask(_ input: VetoInput, onNews: @Sendable (VetoNews) async -> Void) async throws -> VetoEssence {
        let place = connection.base + "|" + connection.model
        var index = connection.wire == .messages ? Self.efforts.count - 1 : Self.known.withLock { $0[place] } ?? 0
        while true {
            do {
                let essence = try await ask(input, effort: Self.efforts[index], onNews: onNews), good = index
                Self.known.withLock { $0[place] = good }
                return essence
            } catch VetoReaderError.refused(let code) where (code == 400 || code == 422) && index < Self.efforts.count - 1 { index += 1 }
        }
    }

    private func ask(_ input: VetoInput, effort: String?, onNews: @Sendable (VetoNews) async -> Void) async throws -> VetoEssence {
        var request = try request(connection.wire == .messages ? "/messages" : "/chat/completions", seconds: 60)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: Self.body(input, model: connection.model, wire: connection.wire, effort: effort))
        let (bytes, response) = try await session.bytes(for: request)
        if let error = VetoReaderError.of(status: (response as? HTTPURLResponse)?.statusCode ?? 0) { throw error }
        var raw = "", last: VetoEssence?
        for try await line in bytes.lines {
            guard line.hasPrefix("data:"), let piece = Self.words(in: line.dropFirst(5)) else { continue }
            raw += piece
            // Only a closed value can add something.
            guard piece.contains(where: { "}],".contains($0) }), let essence = VetoEssence.parse(raw)?.grounded(in: input.text), essence != last else { continue }
            last = essence
            await onNews(VetoNews(essence: essence))
        }
        guard let essence = VetoEssence.parse(raw)?.grounded(in: input.text) ?? last, !essence.points.isEmpty else { throw VetoReaderError.empty }
        return essence
    }

    /// Only what every server takes: a temperature or a limit is an error in some of them.
    static func body(_ input: VetoInput, model: String, wire: VetoWire, effort: String? = nil) -> [String: Any] {
        let text = VetoPrompt.user(text: input.text, link: input.link, hasImage: input.jpeg != nil, ask: input.ask)
        var content: [[String: Any]] = [["type": "text", "text": text]]
        if let jpeg = input.jpeg?.base64EncodedString() {
            content.insert(wire == .messages ? ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg]]
                           : ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + jpeg]], at: 0)
        }
        // A model with no eyes refuses the list, even with text alone.
        let user: [String: Any] = ["role": "user", "content": input.jpeg == nil ? text as Any : content]
        if wire == .messages { return ["model": model, "stream": true, "max_tokens": 8_000, "system": VetoPrompt.system, "messages": [user]] }
        var body: [String: Any] = ["model": model, "stream": true, "messages": [["role": "system", "content": VetoPrompt.system], user]]
        body["reasoning_effort"] = effort
        return body
    }

    static func words(in event: Substring) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(event.utf8)) as? [String: Any] else { return nil }
        if let choice = (object["choices"] as? [[String: Any]])?.first { return (choice["delta"] as? [String: Any])?["content"] as? String }
        return (object["delta"] as? [String: Any])?["text"] as? String
    }
}

/// The words in a picture, read on the device that has it.
public enum VetoWords {
    /// Not a thread of Swift: Vision holds the one that asks, and needs a free one to end.
    private static let queue = DispatchQueue(label: "com.tiago.apresentacao.words", qos: .userInitiated)

    public static func inside(_ picture: Data) async -> String {
        await withCheckedContinuation { done in queue.async { done.resume(returning: read(picture)) } }
    }

    private static func read(_ picture: Data) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["pt-BR", "en-US", "es-ES"]
        try? VNImageRequestHandler(data: picture).perform([request])
        return text((request.results ?? []).compactMap { line in line.topCandidates(1).first.map { ($0.string, line.boundingBox) } })
    }

    /// In a conversation the side says who wrote. Lines that begin past the middle third are the ones of the reader.
    static func text(_ lines: [(String, CGRect)]) -> String {
        // The clock and the battery are not part of the text.
        let body = lines.filter { $0.1.midY < 0.955 }
        let right = body.map { $0.1.minX > 0.22 && $0.1.maxX > 0.8 }, left = body.map { $0.1.minX < 0.15 && $0.1.maxX < 0.85 }
        let isTalk = right.count { $0 } >= 2 && left.count { $0 } >= 2 && right.count { $0 } + left.count { $0 } > body.count / 2
        return body.indices.map { isTalk && right[$0] ? "[eu] " + body[$0].0 : body[$0].0 }.joined(separator: "\n")
    }
}
