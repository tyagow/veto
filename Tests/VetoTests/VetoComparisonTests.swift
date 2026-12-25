import SwiftUI
import AppKit
import Testing
@testable import MiniBoxPresentation
@testable import MiniBoxCore

@MainActor
struct VetoComparisonTests {
    static let deck = PresentationDeck(essence: "Renove o e-mail agora e deixe a loja para março.", themes: [
        .init(id: 1, title: "Trocar um sistema por vez", line: "São três travas diferentes: preço, acesso e erro técnico.", nature: .decisao, conditions: ["2–3 h", "R$ 0 extra"],
              items: [.init(label: "E-mail e agenda da equipe", sentence: "O teste termina na sexta.", line: 1),
                      .init(label: "Loja virtual", sentence: "Falta a liberação do banco.", line: 2),
                      .init(label: "Relatório do estoque", sentence: "O arquivo sai com o formato antigo.", line: 3)],
              rows: [.init(label: "Use por enquanto", values: ["Versão 5", "Versão 5", "Versão 6 pela linha de comando"]),
                     .init(label: "O que libera", values: ["Fazer o teste com 10 pessoas", "Obter o acesso do banco e validar o pagamento", "Corrigir o arquivo"]),
                     .init(label: "Risco de trocar já", values: ["Texto pior e excesso de cautela", "Bloqueio ou troca silenciosa de fornecedor", "Erro 400 e respostas cortadas"])],
              why: "Trocar tudo de uma vez para a loja por até 2 dias.", action: "Comece pelo teste do e-mail.", lines: [1, 2, 3]),
        .init(id: 2, title: "Usar o caminhão próprio", line: "É o mais barato, mas leva 3 dias a mais.", nature: .comparacao, conditions: ["5 dias"],
              items: [.init(label: "Caminhão próprio", note: "Mais barato", line: 4), .init(label: "Transportadora", line: 5)],
              rows: [.init(label: "Custo", values: ["R$ 1.200", "R$ 1.850"]), .init(label: "Prazo", values: ["5 dias", "2 dias"])], lines: [4, 5]),
        .init(id: 3, title: "Cinco lojas lado a lado", nature: .comparacao,
              items: ["Centro", "Norte", "Sul", "Leste", "Oeste"].map { .init(label: $0, line: 6) },
              rows: [.init(label: "Vendas", values: ["310", "190", "120", "75", "60"]), .init(label: "Situação", values: ["Cresce", "Estável", "Em queda desde junho", "Estável", "Fecha em março"])], lines: [6]),
        .init(id: 4, title: "Como a entrega atrasou", line: "Um atraso puxou o outro.", nature: .causa,
              items: [.init(label: "Pedido entrou tarde", value: "14h", line: 1), .init(label: "Conferência parou", value: "16h", line: 2, fromPrevious: "Sem a nota"), .init(label: "Caminhão saiu vazio", value: "18h", line: 3)],
              why: "O cliente recebeu dois dias depois.", lines: [1]),
        .init(id: 5, title: "Ideias para melhorar", nature: .conceito,
              items: [.init(label: "Avisar o cliente cedo", value: "1 mensagem", line: 1), .init(label: "Conferir na véspera", line: 2), .init(label: "Ter um caminhão de reserva", value: "R$ 900 por mês", line: 3)], lines: [1]),
        .init(id: 6, title: "Entregas por região", nature: .numeros,
              items: zip(["Sul", "Leste", "Norte"], ["310", "190", "120"]).map { .init(label: $0, value: $1, line: 6) }, lines: [6]),
    ])

    @Test(arguments: [(CGFloat(1), true), (1, false), (1.44, true)])
    func pages(scale: CGFloat, dark: Bool) throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = PresentationPreferences(defaults: defaults)
        preferences.form = .folha
        preferences.motion = .still
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in "" }, preferences: preferences)
        let source = PresentationSource(kind: .window, name: "Plano", text: (1...6).map { "Linha \($0) do plano." }.joined(separator: "\n"))
        model.present(source, saved: .init(source: source, deck: Self.deck, answer: .init()))
        model.changeDepth(.standard)
        for page in 0...Self.deck.themes.count {
            model.readSelection = page == 0 ? nil : page - 1
            let sheet = VetoTestWindow(VetoReadSheet(model: model), screen: CGSize(width: 1512, height: 900), form: .cheia, scale: scale, dark: dark, singleColumn: true)
            try sheet.photo("comparar-\(page)")
            if page == 1 {
                // Every value of an option starts at the same edge, and every value of a criterion on the same line.
                sheet.host.layoutSubtreeIfNeeded()
                func frame(_ id: String) throws -> CGRect { try #require(sheet.log.samples.first { $0.key.contains(id + ".") }?.value.frame, "\(id)") }
                for option in 0..<3 {
                    let left = try frame("cell.0.\(option)").minX
                    for row in 1..<3 { #expect(abs(try frame("cell.\(row).\(option)").minX - left) < 1) }
                }
                for row in 0..<3 {
                    let top = try frame("cell.\(row).0").minY
                    for option in 1..<3 { #expect(abs(try frame("cell.\(row).\(option)").minY - top) < 1) }
                }
            }
        }
        let narrow = VetoTestWindow(VetoReadingMap(deck: PresentationDeck(essence: Self.deck.essence, themes: [Self.deck.themes[0]])).padding(28).background(VetoTrace.palette(dark ? .dark : .light).background.color),
                                    screen: CGSize(width: 1512, height: 900), form: .pequena, scale: scale, dark: dark, size: CGSize(width: 600 * scale, height: 800))
        try narrow.photo("comparar-resumo")
    }

    /// The list says what to do before the points of the subject arrive, and only with facts of the source.
    @Test func actionFirst() throws {
        let raw = #"{"essencia":"Use o plano B.","temas":[{"titulo":"Usar o plano B","frase":"O A falha no login.","condicoes":["2–3 h","$0 extra","99 dias"],"natureza":"decisao","itens":[{"rotulo":"Pla"#
        let source = PresentationSource(kind: .clipboard, name: "x", text: "Usar o plano B.\nO A falha no login.\nLeva 2–3 h e $0 extra.")
        let theme = try #require(PresentationDeck.parse(raw).grounded(in: source).themes.first)
        #expect(theme.title == "Usar o plano B" && theme.line == "O A falha no login." && theme.isBrief)
        #expect(theme.conditions == ["2–3 h", "$0 extra"])
        let whole = PresentationDeck.parse(raw + #"no B"}],"linhas":[1]}]}"#).themes
        #expect(whole.count == 1 && whole.first?.isBrief == false && whole.first?.items.count == 1)
    }

    @Test func shortOpening() {
        let long = "Use o Opus 5.6 agora e deixe o resto para depois. Os outros caminhos custam mais e pedem uma aprovação que ainda não chegou."
        #expect(PresentationDeck.opening(long).lead == "Use o Opus 5.6 agora e deixe o resto para depois.")
        #expect(PresentationDeck.opening(long).rest.hasPrefix("Os outros"))
        #expect(PresentationDeck.opening("Aprove hoje. Falta pouco.").rest.isEmpty)
    }

    @Test func whatEachDrawingNeeds() {
        var theme = Self.deck.themes[1]
        theme.rows.insert(.init(label: "Opção", values: theme.items.map(\.label)), at: 0)
        #expect(theme.criteria(in: 0..<2).map(\.label) == ["Custo", "Prazo"])
        let shares: [Double] = [1, 190.0 / 310, 120.0 / 310]
        #expect(Self.deck.themes[5].shares(in: 0..<3) == shares)
        #expect(Self.deck.themes[4].shares(in: 0..<3) == nil)
    }
}
