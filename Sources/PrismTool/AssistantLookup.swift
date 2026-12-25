import Foundation
import MiniBoxCore

/// A private routing pass sees only the person's words, never the contents of a source.
struct AssistantLookup: Sendable {
    static let local: Set<String> = ["Radar", "Reuniões", "Agentes", "Contas IA", "Conversas"]
    var names: Set<String>

    /// The name of a source for the person. The one in `local` is also what the model answers and the key of the source.
    static func shown(_ name: String) -> String {
        switch name {
        case "Reuniões": L("Reuniões")
        case "Agentes": L("Agentes")
        case "Contas IA": L("Contas IA")
        case "Conversas": L("Conversas")
        default: name
        }
    }

    var failed = false

    static func decide(_ question: String, previous: String?, profile: MiniBoxAIProfile) async -> Self {
        if AssistantMemory.requested(in: question) != nil { return Self(names: []) }
        let today = Date().formatted(.dateTime.weekday(.wide).day().month().year().locale(Locale(identifier: "pt_BR")))
        let system = """
        Escolha as fontes necessárias para responder à última pergunta. Hoje é \(today). Só JSON:
        {"fontes":["Reuniões"]}
        Fontes disponíveis: Reuniões (transcrições), Radar (avisos e pedidos), Agentes (sessões de IA),
        Conversas (histórico do Veto), Contas IA (uso de modelos).
        Cruze fontes relevantes sem exigir nomes de aplicativos. Prioridades ou pendências gerais: Radar e Agentes.
        O que está rodando: Agentes. O que alguém pediu: Reuniões. Para papo, memória pessoal ou conhecimento geral
        use fontes vazias.
        Respeite restrições explícitas. Só use a pergunta anterior em continuações.
        """
        let input = "Anterior: \(previous?.prefix(400) ?? "")\nÚltima: \(question.prefix(1500))"
        let result = try? await MiniBoxAIRunner.shared.complete(profile: profile, systemPrompt: system,
            userPrompt: input, temperature: 0, disableThinking: true, allowFallback: false, allowCloudFallback: false)
        return parse(result?.text ?? "")
    }

    static func parse(_ response: String) -> Self {
        struct Choice: Decodable { let fontes: [String] }
        guard let start = response.firstIndex(of: "{"), let end = response.lastIndex(of: "}"), start < end,
              let choice = try? JSONDecoder().decode(Choice.self, from: Data(response[start...end].utf8)) else {
            return Self(names: local, failed: true)
        }
        let names = Set(choice.fontes.compactMap { name in
            local.first { MiniBoxKnowledgeSearch.fold($0) == MiniBoxKnowledgeSearch.fold(name) }
        })
        return Self(names: names, failed: !choice.fontes.isEmpty && names.isEmpty)
    }

    struct Reading: Equatable, Sendable {
        var name: String
        var items: [MiniBoxKnowledgeItem]
        var warning: String? = nil
        var scope: String? = nil
        var summary: String {
            [warning ?? "\(items.count) resultados", scope].compactMap { $0 }.joined(separator: " · ")
        }
    }

    @MainActor func knowledge(_ base: MiniBoxKnowledge, readings: [Reading]) -> MiniBoxKnowledge {
        let scoped = MiniBoxKnowledge()
        if !names.isDisjoint(with: Self.local) { base.prepare() }
        for var source in base.sources where names.contains(source.name) {
            source.prepare = {}
            scoped.register(source)
        }
        for reading in readings {
            scoped.register(.init(id: reading.name, name: reading.name, now: {
                var lines = [MiniBoxKnowledgeLine(reading.summary + ". Abaixo, apenas uma amostra.")]
                for item in reading.items.prefix(readings.count > 3 ? 3 : 8) {
                    let date = AssistantSources.when(item.date)
                    lines.append(.init("\(date) · \(item.title.prefix(100)) · \(item.text.prefix(200))", itemID: item.itemID))
                }
                return lines
            }, items: { reading.items }))
        }
        return scoped
    }
}
