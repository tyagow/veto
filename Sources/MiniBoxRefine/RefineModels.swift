import Foundation
import MiniBoxCore

public enum RefineCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case communication
    case prompts
    case writing
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .communication: return L("Comunicação")
        case .prompts: return "Prompts"
        case .writing: return L("Escrita")
        case .custom: return L("Meus templates")
        }
    }

    public var symbolName: String {
        switch self {
        case .communication: return "bubble.left.and.text.bubble.right"
        case .prompts: return "sparkles"
        case .writing: return "pencil.and.outline"
        case .custom: return "star.fill"
        }
    }
}

public enum RefineEnginePreference: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto
    case fastLocal
    case deepM5

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: return L("Automático (a sua ordem)")
        case .fastLocal: return L("Só neste Mac")
        case .deepM5: return L("A primeira da sua ordem")
        }
    }

    public var shortLabel: String {
        switch self {
        case .auto: return L("Automático")
        case .fastLocal: return L("Neste Mac")
        case .deepM5: return L("Automático")
        }
    }
}

public enum RefineDeliveryAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case replaceOrCopy
    case copyOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .replaceOrCopy: return L("Substituir seleção (ou copiar)")
        case .copyOnly: return L("Só copiar pro clipboard")
        }
    }
}

public struct RefineTemplate: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var tagline: String
    public var symbolName: String
    public var category: RefineCategory
    public var systemPrompt: String
    public var enginePreference: RefineEnginePreference
    public var defaultDelivery: RefineDeliveryAction
    public var useShortThinking: Bool
    public var isBuiltIn: Bool
    /// Fixed muscle-memory slot (`1...6`) for built-in templates.
    public var hotkeySlot: Int?

    public init(
        id: String = "custom-\(UUID().uuidString.lowercased())",
        name: String,
        tagline: String,
        symbolName: String = "sparkles",
        category: RefineCategory = .custom,
        systemPrompt: String,
        enginePreference: RefineEnginePreference = .auto,
        defaultDelivery: RefineDeliveryAction = .replaceOrCopy,
        useShortThinking: Bool = false,
        isBuiltIn: Bool = false,
        hotkeySlot: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.symbolName = symbolName
        self.category = category
        self.systemPrompt = systemPrompt
        self.enginePreference = enginePreference
        self.defaultDelivery = defaultDelivery
        self.useShortThinking = useShortThinking
        self.isBuiltIn = isBuiltIn
        self.hotkeySlot = hotkeySlot
    }

    /// Fixed 6 built-in templates ordered for 1–6 muscle-memory shortcuts.
    public static let builtIns: [RefineTemplate] = [
        RefineTemplate(
            id: "builtin-clear-message",
            name: L("Mensagem clara"),
            tagline: L("Diretriz principal no topo, sem ruído e tom humano"),
            symbolName: "bubble.left.and.text.bubble.right",
            category: .communication,
            systemPrompt: """
            Reestruture o texto do usuário em uma mensagem clara, direta e natural para enviar a uma pessoa real (Slack, WhatsApp ou e-mail).
            Regras:
            - Coloque a diretriz, pedido ou decisão mais importante logo na primeira frase.
            - Elimine repetições, muletas de fala/ditado e rodeios.
            - Se houver múltiplos pontos ou ações, organize em bullets curtos e objetivos.
            - Mantenha a voz humana e direta do autor — NUNCA use clichês corporativos ou cara de IA ("Espero que esteja bem", "Segue abaixo", "Em suma", travessões em excesso).
            - Preserve 100% dos fatos, nomes, prazos e o idioma original do texto.
            """,
            enginePreference: .auto,
            defaultDelivery: .replaceOrCopy,
            useShortThinking: false,
            isBuiltIn: true,
            hotkeySlot: 1
        ),
        RefineTemplate(
            id: "builtin-game-design-prompt",
            name: "Prompt · Game Design",
            tagline: L("Core loop, game feel/juice, mecânicas, estados e HUD"),
            symbolName: "gamecontroller.fill",
            category: .prompts,
            systemPrompt: """
            Transforme a ideia bruta (ou ditado por voz) do usuário em um prompt de altíssimo nível para criação/desenvolvimento de jogo.
            Regras:
            - Traduza intenções informais para vocabulário técnico preciso de Game Design e Game Feel quando fizer sentido: core loop, controles e responsividade, game feel/juice (hitstop, screen shake, partículas, áudio reativo, easing), state machine, affordances visuais, HUD minimalista, win/fail states, curva de dificuldade e escopo jogável.
            - Organize o prompt em seções limpas e acionáveis (Visão & Fantasia do Jogador, Core Loop, Mecânicas & Controles, Game Feel / Juice, Direção Visual & HUD, Estados & Edge Cases, Critérios de Qualidade).
            - Remova hesitações de fala sem perder nenhuma ideia específica do usuário e sem inventar mecânicas que contradigam o pedido.
            - Preserve o idioma original do texto.
            """,
            enginePreference: .deepM5,
            defaultDelivery: .replaceOrCopy,
            useShortThinking: true,
            isBuiltIn: true,
            hotkeySlot: 2
        ),
        RefineTemplate(
            id: "builtin-software-architecture-prompt",
            name: "Prompt · Software",
            tagline: L("Spec técnica com contratos, fluxo, edge cases e aceite"),
            symbolName: "square.stack.3d.up.fill",
            category: .prompts,
            systemPrompt: """
            Transforme o pedido bruto do usuário em uma especificação / prompt de engenharia de software clara, rigorosa e pronta para um agente de código executar sem ambiguidade.
            Regras:
            - Estruture em seções objetivas: Objetivo, Arquitetura & Contratos (tipos/interfaces/fluxo de dados), Restrições & Invariantes, Edge Cases obrigatórios, Plano de Execução e Critérios de Aceite / Testes.
            - Converta descrições vagas em requisitos verificáveis sem inventar escopo fora do que o usuário pediu.
            - Destaque claramente o que NÃO deve ser quebrado ou alterado.
            - Preserve termos técnicos, nomes de arquivos/módulos e o idioma original.
            """,
            enginePreference: .deepM5,
            defaultDelivery: .replaceOrCopy,
            useShortThinking: true,
            isBuiltIn: true,
            hotkeySlot: 3
        ),
        RefineTemplate(
            id: "builtin-god-mode-prompt",
            name: "Prompt · God-Mode",
            tagline: L("Máxima ambição, anti-genérico, nível Staff/Principal"),
            symbolName: "flame.fill",
            category: .prompts,
            systemPrompt: """
            Reescreva o pedido do usuário no formato de um prompt de ambição extrema e execução nível world-class (Principal Engineer / Staff Product Designer).
            Regras:
            - Eleve a barra de exigência ao máximo: pense de primeiros princípios, rejeite soluções genéricas, protótipos preguiçosos, "cara de IA" ou boilerplate óbvio.
            - Estruture o prompt com: Missão & Barra de Excelência, Princípios Inegociáveis, Execução & Detalhes de Craft, Anti-Padrões Proibidos (o que é inaceitável entregar) e Verificação Implacável antes de finalizar.
            - Mantenha foco cirúrgico na ideia real do usuário (ambicioso e concreto, nunca enrolação vazia).
            - Preserve o idioma original.
            """,
            enginePreference: .deepM5,
            defaultDelivery: .replaceOrCopy,
            useShortThinking: true,
            isBuiltIn: true,
            hotkeySlot: 4
        ),
        RefineTemplate(
            id: "builtin-polish-sentence",
            name: L("Polir frase"),
            tagline: L("Mantém sua voz exata, só limpa, encurta e afia"),
            symbolName: "wand.and.stars",
            category: .writing,
            systemPrompt: """
            Melhore a clareza, fluidez e impacto do texto preservando 100% a voz, o tom e a intenção original do autor.
            Regras:
            - Corrija gramática, pontuação, repetições e quebras de ditado por voz.
            - Encurte onde houver excesso sem cortar significado.
            - NÃO mude o estilo pessoal do autor para linguagem robótica ou formal demais.
            - Mantenha o mesmo idioma e tamanho proporcional ao original.
            """,
            enginePreference: .auto,
            defaultDelivery: .replaceOrCopy,
            useShortThinking: false,
            isBuiltIn: true,
            hotkeySlot: 5
        ),
        RefineTemplate(
            id: "builtin-structured-prompt",
            name: L("Prompt · Geral Pro"),
            tagline: L("Papel, contexto, tarefa, restrições e formato de saída"),
            symbolName: "sparkles",
            category: .prompts,
            systemPrompt: """
            Reestruture o texto bruto do usuário em um prompt profissional, claro e bem delimitado para qualquer IA responder com precisão máxima.
            Regras:
            - Estruture com: Papel/Especialidade, Contexto essencial, Tarefa exata, Restrições & Regras, Formato de Saída esperado e Critério de Qualidade.
            - Elimine ambiguidades e ruído mantendo 100% da intenção do usuário.
            - Preserve o idioma original.
            """,
            enginePreference: .auto,
            defaultDelivery: .replaceOrCopy,
            useShortThinking: true,
            isBuiltIn: true,
            hotkeySlot: 6
        ),
    ]
}

public struct RefineHistoryItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let templateName: String
    public let templateSymbol: String
    public let sourceAppName: String
    public let originalText: String
    public let refinedText: String
    public let engineLabel: String
    public let elapsedMs: Int
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        templateName: String,
        templateSymbol: String,
        sourceAppName: String,
        originalText: String,
        refinedText: String,
        engineLabel: String,
        elapsedMs: Int,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.templateName = templateName
        self.templateSymbol = templateSymbol
        self.sourceAppName = sourceAppName
        self.originalText = originalText
        self.refinedText = refinedText
        self.engineLabel = engineLabel
        self.elapsedMs = elapsedMs
        self.createdAt = createdAt
    }
}
