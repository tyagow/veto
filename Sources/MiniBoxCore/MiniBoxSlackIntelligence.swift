import CryptoKit
import Foundation

public enum MiniBoxSlackThreadCategory: String, CaseIterable, Codable, Sendable {
    case decision
    case metrics
    case incident
    case actionForYou
    case alignment
    case social

    public var labelPTBR: String {
        switch self {
        case .decision: L("Decisão")
        case .metrics: L("Métricas")
        case .incident: L("Incidente")
        case .actionForYou: L("Pedido pra você")
        case .alignment: L("Alinhamento")
        case .social: "FYI"
        }
    }

    public var symbolName: String {
        switch self {
        case .decision: "scale.3d"
        case .metrics: "chart.line.uptrend.xyaxis"
        case .incident: "exclamationmark.triangle.fill"
        case .actionForYou: "person.crop.circle.badge.exclamationmark"
        case .alignment: "bubble.left.and.bubble.right"
        case .social: "sparkles"
        }
    }
}

public enum MiniBoxSlackDynamicActionKind: String, Codable, Sendable {
    case ask
    case replyDraft
    case createTask
}

public struct MiniBoxSlackDynamicAction: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let title: String
    public let prompt: String
    public let kind: MiniBoxSlackDynamicActionKind
    public let needsImages: Bool
    public let symbolName: String

    public init(
        id: String,
        title: String,
        prompt: String,
        kind: MiniBoxSlackDynamicActionKind,
        needsImages: Bool = false,
        symbolName: String
    ) {
        self.id = id
        self.title = title
        self.prompt = prompt
        self.kind = kind
        self.needsImages = needsImages
        self.symbolName = symbolName
    }
}

public struct MiniBoxSlackThreadInsight: Equatable, Codable, Sendable {
    public let category: MiniBoxSlackThreadCategory
    public let headline: String
    public let imageSuggestion: String?
    public let sourceLanguage: String
    public let actions: [MiniBoxSlackDynamicAction]

    public init(
        category: MiniBoxSlackThreadCategory,
        headline: String,
        imageSuggestion: String? = nil,
        sourceLanguage: String = "en",
        actions: [MiniBoxSlackDynamicAction]
    ) {
        self.category = category
        self.headline = headline
        self.imageSuggestion = imageSuggestion
        self.sourceLanguage = sourceLanguage
        self.actions = actions
    }
}

public actor MiniBoxSlackIntelligenceCache {
    public static let shared = MiniBoxSlackIntelligenceCache()

    private var entries: [String: MiniBoxSlackThreadInsight] = [:]
    private var order: [String] = []
    private let maxEntries = 40

    public init() {}

    public static func cacheKey(threadText: String, imageCount: Int) -> String {
        let seed = "\(imageCount)::\(threadText)"
        let digest = SHA256.hash(data: Data(seed.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func insight(for key: String) -> MiniBoxSlackThreadInsight? {
        entries[key]
    }

    public func set(_ insight: MiniBoxSlackThreadInsight, for key: String) {
        if entries[key] == nil {
            order.append(key)
        }
        entries[key] = insight
        while order.count > maxEntries {
            let oldest = order.removeFirst()
            entries.removeValue(forKey: oldest)
        }
    }
}

/// Private local AI engine that turns any Slack thread into a sharp semantic takeaway
/// and bespoke 1-click actions (including optional chart/photo inspection, same-language Slack replies, and task extraction).
public enum MiniBoxSlackIntelligenceEngine {
    public typealias Completer = @Sendable (_ system: String, _ user: String) async throws -> String

    public static func resolvePlan(
        remoteCandidate: MiniBoxAIProfile? = MiniBoxPrivateEndpoint.preferredFlashProfile()
    ) -> (primary: MiniBoxAIProfile, fallback: MiniBoxAIProfile?) {
        let fastTier = MiniBoxSplashTier.fast
        let localProfile = MiniBoxAIProfile(
            backend: .splashLocal,
            model: fastTier.defaultModelID,
            effort: .off,
            endpointURL: fastTier.endpointURL,
            timeoutSeconds: 20
        )

        if var remote = remoteCandidate, MiniBoxPrivateEndpoint.isRemote(remote) {
            remote.effort = .off
            remote.timeoutSeconds = 20
            return (remote, localProfile)
        }
        return (localProfile, nil)
    }

    public static func buildPrompts(
        threadText: String,
        channelName: String,
        imageNames: [String]
    ) -> (system: String, user: String) {
        let system = """
        Você é o assistente de uma pessoa ocupada analisando uma conversa do Slack.
        Responda EXCLUSIVAMENTE com JSON válido (zero texto fora do JSON) seguindo este esquema:
        {
          "category": "decision | metrics | incident | actionForYou | alignment | social",
          "headline": "1 frase cirúrgica em PT-BR (máx 150 chars) com o fato principal, número, decisão ou pedido",
          "imageSuggestion": "Dica curta opcional se houver gráfico/foto anexa que vale inspecionar, ou null",
          "sourceLanguage": "pt | en",
          "actions": [
            {
              "title": "Rótulo curto em PT-BR (2 a 5 palavras)",
              "prompt": "Instrução completa e específica para a IA executar sobre ESTE thread",
              "kind": "ask | replyDraft | createTask",
              "needsImages": false
            }
          ]
        }

        Regras obrigatórias:
        - NUNCA comece `headline` com "Este thread fala sobre" ou "A conversa menciona". Vá direto ao ponto (ex.: "A loja nova abre na terça; falta só o aceite do contrato.").
        - Gere exatamente 3 ou 4 ações sob medida para ESTA conversa:
          1. Se houver imagens anexas (`imageNames`) e o texto citar gráfico, print, tabela ou foto, faça a 1ª ação analisar a imagem com `"needsImages": true` (ex.: `"Analisar gráfico com IA"` / `"Inspecionar print"`).
          2. Inclua pelo menos 1 ação analítica específica do contexto (`"kind": "ask"`, ex.: `"Questionar metodologia"`, `"Avaliar impacto técnico"`, `"Ver riscos ocultos"`).
          3. Inclua 1 ação `"kind": "replyDraft"` em PT-BR no título (ex.: `"Responder à pergunta"`), cujo `prompt` peça uma resposta curta, natural e direta de Slack no IDIOMA ORIGINAL do thread (`sourceLanguage`), sem clichês de IA.
          4. Inclua `"kind": "createTask"` (`title`: `"Virar tarefa"`) quando houver próximo passo, entrega, revisão ou cobrança — ou use a 4ª vaga para outro ângulo útil se for puramente social.
        """

        let cleanText = MiniBoxSlackClient.stripPrivateFileURLs(from: threadText)
        let clipped = cleanText.count > 6_000 ? String(cleanText.prefix(6_000)) + "\n..." : cleanText
        let imagesLine = imageNames.isEmpty ? "Nenhuma imagem anexa." : "Imagens anexas: \(imageNames.joined(separator: ", "))"
        let user = """
        Canal: \(channelName)
        \(imagesLine)

        Conversa:
        \(clipped)
        """
        return (system + InterfaceLanguage.current.answerRule, user)
    }

    public static func parseInsight(
        from rawResponse: String,
        hasImages: Bool,
        channelName: String
    ) -> MiniBoxSlackThreadInsight? {
        var jsonCandidate = rawResponse.trimmingCharacters(in: .whitespacesAndNewlines)
        if jsonCandidate.hasPrefix("```") {
            let lines = jsonCandidate.components(separatedBy: .newlines)
            if lines.count >= 2, lines.first?.hasPrefix("```") == true {
                var inner = Array(lines.dropFirst())
                if inner.last?.trimmingCharacters(in: .whitespaces) == "```" {
                    inner.removeLast()
                }
                jsonCandidate = inner.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        if let decoded = decodeInsight(from: jsonCandidate, hasImages: hasImages) {
            return decoded
        }

        if let start = jsonCandidate.firstIndex(of: "{"),
           let end = jsonCandidate.lastIndex(of: "}"),
           start <= end {
            let slice = String(jsonCandidate[start...end])
            if let decoded = decodeInsight(from: slice, hasImages: hasImages) {
                return decoded
            }
        }

        return nil
    }

    public static func fallbackInsight(hasImages: Bool, channelName: String) -> MiniBoxSlackThreadInsight {
        var actions: [MiniBoxSlackDynamicAction] = []
        if hasImages {
            actions.append(MiniBoxSlackDynamicAction(
                id: "fallback-analyze-image",
                title: L("Analisar foto/gráfico"),
                prompt: L("Analise a imagem anexa junto com o contexto da conversa no Slack (\(channelName)): explique os números ou detalhes visuais que não estão explícitos no texto e destaque o que merece atenção."),
                kind: .ask,
                needsImages: true,
                symbolName: "eye.fill"
            ))
        }
        actions.append(MiniBoxSlackDynamicAction(
            id: "fallback-summarize",
            title: L("Resumir"),
            prompt: L("Resuma este thread do Slack de forma direta em português: contexto, pontos principais e próximos passos."),
            kind: .ask,
            needsImages: hasImages,
            symbolName: "text.alignleft"
        ))
        if !hasImages {
            actions.append(MiniBoxSlackDynamicAction(
                id: "fallback-needs-me",
                title: L("O que precisa de mim?"),
                prompt: L("Analise este thread do Slack e diga objetivamente se há pedidos, decisões, menções ou próximos passos que dependem de mim."),
                kind: .ask,
                needsImages: false,
                symbolName: "person.crop.circle.badge.questionmark"
            ))
        }
        actions.append(MiniBoxSlackDynamicAction(
            id: "fallback-reply",
            title: L("Rascunhar resposta"),
            prompt: L("Sugira uma resposta curta, natural e direta para eu mandar neste thread do Slack, no mesmo idioma e tom da conversa, sem formalidades de IA."),
            kind: .replyDraft,
            needsImages: false,
            symbolName: "arrowshape.turn.up.left"
        ))
        actions.append(MiniBoxSlackDynamicAction(
            id: "fallback-task",
            title: L("Virar tarefa"),
            prompt: L("Extrair tarefa para o Radar."),
            kind: .createTask,
            needsImages: false,
            symbolName: "checklist"
        ))

        return MiniBoxSlackThreadInsight(
            category: .alignment,
            headline: hasImages
                ? L("Conversa em \(channelName) com imagem anexa pronta para leitura ou análise visual.")
                : L("Conversa em \(channelName) pronta para resumir, responder ou transformar em tarefa."),
            imageSuggestion: hasImages ? L("Inclua a foto para a IA ler números, tendências ou detalhes visuais.") : nil,
            sourceLanguage: "en",
            actions: Array(actions.prefix(4))
        )
    }

    public static func analyze(
        threadText: String,
        channelName: String,
        imageNames: [String],
        cache: MiniBoxSlackIntelligenceCache = .shared,
        completer: Completer? = nil
    ) async -> MiniBoxSlackThreadInsight {
        let cleaned = MiniBoxSlackClient.stripPrivateFileURLs(from: threadText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let hasImages = !imageNames.isEmpty
        guard !cleaned.isEmpty else {
            return fallbackInsight(hasImages: hasImages, channelName: channelName)
        }

        let key = MiniBoxSlackIntelligenceCache.cacheKey(threadText: cleaned, imageCount: imageNames.count)
        if let cached = await cache.insight(for: key) {
            return cached
        }

        let prompts = buildPrompts(threadText: cleaned, channelName: channelName, imageNames: imageNames)
        do {
            let rawText: String
            if let completer {
                rawText = try await completer(prompts.system, prompts.user)
            } else {
                let plan = resolvePlan()
                let result = try await MiniBoxAIRunner.shared.complete(
                    profile: plan.primary,
                    systemPrompt: prompts.system,
                    userPrompt: prompts.user,
                    temperature: 0.25,
                    disableThinking: true,
                    enableThinking: false,
                    allowFallback: plan.fallback != nil,
                    allowCloudFallback: false,
                    privateFallback: plan.fallback
                )
                rawText = result.text
            }

            if let parsed = parseInsight(from: rawText, hasImages: hasImages, channelName: channelName) {
                await cache.set(parsed, for: key)
                return parsed
            }
        } catch {
            // Fail gracefully with deterministic fallback so Slack UX is never blocked.
        }

        return fallbackInsight(hasImages: hasImages, channelName: channelName)
    }

    // MARK: - Decoding Helpers

    private struct RawInsightJSON: Decodable {
        let category: String?
        let headline: String?
        let imageSuggestion: String?
        let sourceLanguage: String?
        let actions: [RawActionJSON]?
    }

    private struct RawActionJSON: Decodable {
        let title: String?
        let prompt: String?
        let kind: String?
        let needsImages: Bool?
    }

    private static func decodeInsight(from jsonString: String, hasImages: Bool) -> MiniBoxSlackThreadInsight? {
        guard let data = jsonString.data(using: .utf8),
              let raw = try? JSONDecoder().decode(RawInsightJSON.self, from: data) else {
            return nil
        }

        let rawHeadline = (raw.headline ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawHeadline.isEmpty else { return nil }
        let clampedHeadline = rawHeadline.count > 170
            ? String(rawHeadline.prefix(167)).trimmingCharacters(in: .whitespaces) + "…"
            : rawHeadline

        let category = normalizeCategory(raw.category)
        let suggestion: String? = {
            guard hasImages,
                  let s = raw.imageSuggestion?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !s.isEmpty, s.lowercased() != "null" else {
                return nil
            }
            return s.count > 120 ? String(s.prefix(117)).trimmingCharacters(in: .whitespaces) + "…" : s
        }()

        let lang = (raw.sourceLanguage ?? "").lowercased().hasPrefix("pt") ? "pt" : "en"

        var builtActions: [MiniBoxSlackDynamicAction] = []
        for (idx, item) in (raw.actions ?? []).prefix(4).enumerated() {
            let title = (item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let prompt = (item.prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !prompt.isEmpty else { continue }
            let kind = MiniBoxSlackDynamicActionKind(rawValue: (item.kind ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? .ask
            let needsImages = hasImages && (item.needsImages == true)
            let symbol = symbolForAction(kind: kind, needsImages: needsImages, category: category)
            builtActions.append(MiniBoxSlackDynamicAction(
                id: "ai-\(idx)-\(kind.rawValue)",
                title: title,
                prompt: prompt,
                kind: kind,
                needsImages: needsImages,
                symbolName: symbol
            ))
        }

        guard !builtActions.isEmpty else { return nil }

        return MiniBoxSlackThreadInsight(
            category: category,
            headline: clampedHeadline,
            imageSuggestion: suggestion,
            sourceLanguage: lang,
            actions: builtActions
        )
    }

    private static func normalizeCategory(_ raw: String?) -> MiniBoxSlackThreadCategory {
        guard let raw else { return .alignment }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch clean {
        case "decision": return .decision
        case "metrics", "metric": return .metrics
        case "incident", "alert": return .incident
        case "actionforyou", "action_for_you", "action", "request": return .actionForYou
        case "social", "fyi": return .social
        default: return .alignment
        }
    }

    private static func symbolForAction(
        kind: MiniBoxSlackDynamicActionKind,
        needsImages: Bool,
        category: MiniBoxSlackThreadCategory
    ) -> String {
        switch kind {
        case .replyDraft: return "arrowshape.turn.up.left"
        case .createTask: return "checklist"
        case .ask:
            if needsImages { return "eye.fill" }
            return category == .metrics ? "chart.bar.xaxis" : "sparkles"
        }
    }
}
