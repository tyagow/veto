import Foundation

/// A paid service that hears and speaks at the same time. It is only the mouth and the ears: what to answer is decided by
/// the app, so the service asks and the app gives the answer.
public enum MiniBoxLiveService: String, CaseIterable, Identifiable, Sendable {
    case bossa, tempo, gemini

    public var id: String { rawValue }
    public var provider: MiniBoxAIKeyProvider { self == .gemini ? .gemini : .openAI }
    public var company: String { self == .gemini ? "Google" : "OpenAI" }
    public var model: String { self == .gemini ? "gemini-live-1" : "gpt-live-1.2" }
    /// Dollars for a minute that is open, and for a minute in which it speaks. Official prices of 2026-12-19.
    public var price: (open: Double, speaking: Double) { self == .gemini ? (0.005, 0.018) : (0.05, 0) }
    /// The sound it wants to hear. Both answer with 24 kHz.
    public var rate: Double { self == .gemini ? 16_000 : 24_000 }
    public static let answerRate = 24_000.0

    /// Asks the company for the page of the model: it says whether the key works and costs nothing. Nil when all is right.
    public func check(key: String, ask: @Sendable (URLRequest) async throws -> Int = { try await Self.status($0) }) async -> MiniBoxLiveTalk.Problem? {
        var request = URLRequest(url: URL(string: (self == .gemini ? "https://generativelanguage.googleapis.com/v1beta/models/" : "https://api.openai.com/v1/models/") + model)!, timeoutInterval: 15)
        if self == .gemini { request.setValue(key, forHTTPHeaderField: "x-goog-api-key") } else { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        do {
            let status = try await ask(request)
            // Google answers 400 to a key that does not exist.
            return status == 200 ? nil : .from(MiniBoxLiveBreak(status: self == .gemini && status == 400 ? 401 : status), self)
        } catch { return .noAnswer(self) }
    }

    public static func status(_ request: URLRequest) async throws -> Int {
        (try await URLSession(configuration: .ephemeral).data(for: request).1 as? HTTPURLResponse)?.statusCode ?? 0
    }
}

/// What the service said, the same for all of them.
public enum MiniBoxLiveEvent: Equatable, Sendable {
    case ready
    case sound(Data)
    /// A piece of what the person said, and of what the service said.
    case heard(String), said(String)
    /// It wants an answer from the app. The text is what it understood, when it says it.
    case asks(id: String, text: String)
    /// The person spoke over it and the question is not valid any more.
    case withdrawn([String])
    case interrupted, turnEnded
    case used(seconds: Double)
    case refused(code: String, message: String)
    case closed(reason: String)
}

/// The messages of one service. Pure: no socket, no sound.
public struct MiniBoxLiveDialect: Sendable {
    public let service: MiniBoxLiveService
    static let tool = "pedir_ao_estudio"

    public init(_ service: MiniBoxLiveService) { self.service = service }
    private var isGemini: Bool { service == .gemini }

    /// The key goes in a header, never in the address, so it does not show up in a log.
    public func request(key: String) -> URLRequest {
        var request = URLRequest(url: URL(string: isGemini
            ? "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
            : "wss://api.openai.com/v1/live/sessions")!, timeoutInterval: 15)
        if isGemini { request.setValue(key, forHTTPHeaderField: "x-goog-api-key") } else { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        return request
    }

    public func hello(_ instructions: String) -> String {
        guard isGemini else {
            return Self.text(["type": "session.start", "event_id": "start", "session": [
                "model": service.model, "instructions": instructions, "store": false,
                // A person who thinks aloud makes long pauses.
                "speech_eagerness": "low", "delegation": ["type": "client"],
                "audio": ["format": ["type": "audio/pcm", "rate": Int(service.rate)], "output": ["voice": service.rawValue]],
            ] as [String: Any]])
        }
        return Self.text(["setup": [
            "model": "models/\(service.model)", "generationConfig": ["responseModalities": ["AUDIO"]],
            "systemInstruction": ["parts": [["text": instructions]]],
            "inputAudioTranscription": ["languageCodes": [InterfaceLanguage.current.speechCode]], "outputAudioTranscription": [String: Any](),
            "realtimeInputConfig": ["automaticActivityDetection": ["endOfSpeechSensitivity": "END_SENSITIVITY_LOW", "silenceDurationMs": 800]],
            "contextWindowCompression": ["slidingWindow": [String: Any]()],
            "tools": [["functionDeclarations": [[
                "name": Self.tool, "behavior": "NON_BLOCKING",
                "description": "Manda o que a pessoa disse para o Estúdio, que pensa, procura no Mac e mexe na tela. Devolve o que falar.",
                "parameters": ["type": "OBJECT", "properties": ["pedido": ["type": "STRING", "description": "O que a pessoa disse, com as palavras dela."]], "required": ["pedido"]],
            ] as [String: Any]]]],
        ] as [String: Any]])
    }

    /// Called many times in a second, so it is written by hand.
    public func sound(_ pcm: Data) -> String {
        let sound = pcm.base64EncodedString()
        return isGemini ? #"{"realtimeInput":{"audio":{"data":"\#(sound)","mimeType":"audio/pcm;rate=\#(Int(service.rate))"}}}"#
            : #"{"type":"session.input_audio.append","audio":"\#(sound)"}"#
    }

    /// To be said aloud. The first question gets the text; the older ones were replaced by it.
    public func answer(_ text: String, to ids: [String]) -> [String] {
        let text = String(text.prefix(1_200))
        guard isGemini else { return [append("commentary", text, ids.last)] }
        guard let last = ids.last else { return [Self.text(["realtimeInput": ["text": "[Estúdio] Diga em voz alta, com estas palavras: \(text)"]])] }
        return [respond(ids.dropLast().map { ($0, "O pedido seguinte substitui este.", "SILENT") } + [(last, "Diga em voz alta, com estas palavras: \(text)", "WHEN_IDLE")])]
    }

    /// It was done on the screen and there is nothing to say.
    public func settle(_ ids: [String]) -> [String] {
        let text = "Feito na tela. Não diga nada."
        if ids.isEmpty { return [] }
        return isGemini ? [respond(ids.map { ($0, text, "SILENT") })] : ids.map { append("thinking", text, $0) }
    }

    /// The person pressed stop while it was speaking.
    public var hush: String? { isGemini ? nil : append("instructions", "Pare de falar agora e espere a pessoa.", nil) }
    public var bye: String? { isGemini ? nil : Self.text(["type": "session.close"]) }

    private func append(_ kind: String, _ text: String, _ id: String?) -> String {
        Self.text(["type": "session.\(kind).append", "event_id": UUID().uuidString, "delegation_id": id ?? NSNull(), "content": text] as [String: Any])
    }

    private func respond(_ answers: [(id: String, text: String, when: String)]) -> String {
        Self.text(["toolResponse": ["functionResponses": answers.map { ["id": $0.id, "name": Self.tool, "response": ["result": $0.text], "scheduling": $0.when] as [String: Any] }]])
    }

    static func text(_ object: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    // MARK: What arrives

    public func read(_ data: Data) -> [MiniBoxLiveEvent] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return isGemini ? gemini(object) : openAI(object)
    }

    private func openAI(_ object: [String: Any]) -> [MiniBoxLiveEvent] {
        let delta = object["delta"] as? String ?? ""
        switch object["type"] as? String {
        case "session.started": return [.ready]
        case "session.output_audio.delta": return Data(base64Encoded: delta).map { [.sound($0)] } ?? []
        case "session.input_transcript.delta": return [.heard(delta)]
        case "session.output_transcript.delta": return [.said(delta)]
        case "session.delegation.created":
            return ((object["delegation"] as? [String: Any])?["id"] as? String).map { [.asks(id: $0, text: "")] } ?? []
        case "session.usage.updated": return Self.seconds(object).map { [.used(seconds: $0)] } ?? []
        case "session.closed": return (Self.seconds(object).map { [.used(seconds: $0)] } ?? []) + [.closed(reason: object["reason"] as? String ?? "")]
        case "error":
            let error = object["error"] as? [String: Any]
            return [.refused(code: error?["code"] as? String ?? error?["type"] as? String ?? "", message: error?["message"] as? String ?? "")]
        default: return []
        }
    }

    private static func seconds(_ object: [String: Any]) -> Double? { ((object["usage"] as? [String: Any])?["seconds"] as? NSNumber)?.doubleValue }

    /// One message can bring many things at once.
    private func gemini(_ object: [String: Any]) -> [MiniBoxLiveEvent] {
        var events: [MiniBoxLiveEvent] = object["setupComplete"] == nil ? [] : [.ready]
        if let content = object["serverContent"] as? [String: Any] {
            if content["interrupted"] as? Bool == true { events.append(.interrupted) }
            if let text = (content["inputTranscription"] as? [String: Any])?["text"] as? String { events.append(.heard(text)) }
            for part in (content["modelTurn"] as? [String: Any])?["parts"] as? [[String: Any]] ?? [] {
                if let sound = (part["inlineData"] as? [String: Any])?["data"] as? String, let data = Data(base64Encoded: sound) { events.append(.sound(data)) }
            }
            if let text = (content["outputTranscription"] as? [String: Any])?["text"] as? String { events.append(.said(text)) }
            if content["turnComplete"] as? Bool == true { events.append(.turnEnded) }
        }
        for call in (object["toolCall"] as? [String: Any])?["functionCalls"] as? [[String: Any]] ?? [] {
            if let id = call["id"] as? String { events.append(.asks(id: id, text: (call["args"] as? [String: Any])?["pedido"] as? String ?? "")) }
        }
        if let ids = (object["toolCallCancellation"] as? [String: Any])?["ids"] as? [String] { events.append(.withdrawn(ids)) }
        if object["goAway"] != nil { events.append(.closed(reason: "expired")) }
        return events
    }
}
