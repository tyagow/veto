import AppKit
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import PrismTool
import SwiftUI
import Testing

@MainActor
@Suite("Full-screen presentation (⌥⇧P)")
struct PresentationStageTests {
    // Invented content only.
    nonisolated static let text = """
    Relatório da Oficina Aurora, novembro
    A migração do estoque para o sistema novo terminou no dia 14 de novembro, três dias depois do prazo, que era 11 de novembro.
    O atraso veio de 2.140 peças sem código de barras, que precisaram ser etiquetadas à mão.
    Por causa disso, a oficina Leste ficou dois dias sem receber pedidos.
    Entregas no mês: Norte 120, Sul 310, Leste 190, Oeste 75.
    O custo do frete subiu de R$ 18,40 para R$ 23,10 por entrega.
    Temos duas opções para dezembro.
    Opção A: manter a transportadora atual, sem multa, com frete de R$ 23,10.
    Opção B: trocar para a Rota Verde, frete de R$ 19,80, multa de R$ 4.500,00 e 12 dias de adaptação.
    Até o dia 22 de dezembro a Marina precisa responder à Rota Verde.
    Para fechar o mês: primeiro conferir o saldo da oficina Leste, depois emitir as notas pendentes, por fim enviar o resumo ao Caio.
    """

    nonisolated static let english = """
    The Lantern Library: how a small town kept its reading room open
    In 1998 the town of Harrow Creek had one library and a budget of $41,000 a year. The roof leaked, the heating failed every winter, and the council planned to close it. Residents found out from a short notice on the door, and forty of them came to the next meeting.
    The council agreed to wait. In March 2001 volunteers started opening the building two evenings a week with battery lanterns, which gave the place its name. By 2004 the evening sessions had more visitors than the daytime ones. In June 2009 a grant of $250,000 paid for a new roof, and in 2016 the library lent its one millionth item.
    The idea behind it is simple: a library is a room before it is a collection. People come because the room is warm, quiet and free, and then they borrow things. Every decision since 2001 has followed that order.
    Not everything worked. A café inside the building lost money for three years and closed in 2012. A mobile app was used by fewer than 200 people. The team now tests each idea for ninety days before spending on it.
    Today the library opens 62 hours a week, has 11 staff and 85 volunteers, and costs $318,000 a year. About 70% of that comes from the town, 20% from donations and 10% from renting the main hall.
    The building needs a decision before May. Engineers say the east wall is moving 2 millimetres a year. The council can repair the wall for $140,000 and keep the building as it is, rebuild the east wing for $1.2 million and add a children's room, or move to the empty school on Mill Road, which is free but 3 kilometres from the centre.
    Anyone who lives in the town can vote. Register at the front desk, read the one-page summary, then vote online or on paper before 30 April.
    """

    /// Shaped like the answers of a local model, mistakes included: it added "26%", which the text does not say.
    nonisolated static let answer = """
    {"essencia":"A migração atrasou três dias e agora é preciso escolher a transportadora até 22 de dezembro.",
    "imagem":{"tipo":"grafico","resumo":"Gráfico de barras com as entregas de cada oficina em novembro.","leituras":[{"rotulo":"Norte","valor":"120"},{"rotulo":"Sul","valor":"310"},{"rotulo":"Leste","valor":"190"},{"rotulo":"Oeste","valor":"75"}]},
    "temas":[
    {"titulo":"Escolher a transportadora","frase":"Duas opções para dezembro, com preços e prazos diferentes.","natureza":"decisao","itens":[{"rotulo":"Ficar com a atual","valor":"R$ 23,10","fala":"Ficar não tem multa nem adaptação.","linha":8},{"rotulo":"Trocar para a Rota Verde","valor":"R$ 19,80","fala":"Trocar tem multa de R$ 4.500,00.","linha":9}],"quadro":[{"rotulo":"Frete por entrega","valores":["R$ 23,10","R$ 19,80"]},{"rotulo":"Multa","valores":["Sem multa","R$ 4.500,00"]},{"rotulo":"Adaptação","valores":["Nenhuma","12 dias"]},{"rotulo":"Economia","valores":["Nenhuma","R$ 2.294"]}],"porque":"O frete pesa em toda entrega, então a escolha muda o custo do mês inteiro.","acao":"A Marina precisa responder à Rota Verde até 22 de dezembro.","linhas":[7,8,9,10]},
    {"titulo":"Atraso na migração","frase":"Peças sem código de barras atrasaram o sistema novo.","natureza":"causa","itens":[{"rotulo":"Peças sem código","valor":"2.140","fala":"Faltava código em 2.140 peças.","linha":3},{"rotulo":"Migração","valor":"3 dias","fala":"Isso atrasou a migração 3 dias.","linha":2},{"rotulo":"Oficina Leste","valor":"2 dias","fala":"E a oficina Leste parou 2 dias.","linha":4}],"quadro":[],"porque":"A falta de etiqueta parou uma oficina inteira.","acao":"","linhas":[2,3,4]},
    {"titulo":"Entregas por oficina","frase":"O Sul fez quase metade das entregas.","natureza":"comparacao","itens":[{"rotulo":"Sul","valor":"310","fala":"Foram 310 entregas só no Sul."},{"rotulo":"Leste","valor":"190","fala":""},{"rotulo":"Norte","valor":"120","fala":""},{"rotulo":"Oeste","valor":"75","fala":""}],"porque":"","acao":"","linhas":[5]},
    {"titulo":"Custo do frete","frase":"O frete por entrega aumentou quase 26% no mês.","natureza":"numeros","itens":[{"rotulo":"Frete anterior","valor":"R$ 18,40","fala":"Cada entrega custava R$ 18,40.","nota":""},{"rotulo":"Frete atual","valor":"R$ 23,10","fala":"Agora custa R$ 23,10.","nota":"Subiu R$ 4,70."}],"porque":"","acao":"","linhas":[6]},
    {"titulo":"Datas","frase":"","natureza":"tempo","itens":[{"rotulo":"Prazo da migração","valor":"11 de novembro","fala":"A migração devia acabar neste dia.","linha":2},{"rotulo":"Fim da migração","valor":"14 de novembro","fala":"Ela acabou aqui, três dias depois.","linha":2},{"rotulo":"Resposta","valor":"22 de dezembro","fala":"É o último dia para responder à Rota Verde.","linha":10}],"porque":"","acao":"","linhas":[2,10]},
    {"titulo":"Fechar o mês","frase":"Três tarefas, nesta ordem.","natureza":"passos","itens":[{"rotulo":"1. Saldo","valor":"","fala":"Confira o saldo da oficina Leste.","linha":11},{"rotulo":"2. Notas","valor":"","fala":"Emita as notas pendentes.","linha":11},{"rotulo":"3. Resumo","valor":"","fala":"Envie o resumo ao Caio.","linha":11}],"porque":"","acao":"","linhas":[11]}]}
    """

    static func source(image: Data? = nil) -> PresentationSource {
        PresentationSource(kind: image == nil ? .selection : .window, name: "Notas", text: text, image: image)
    }

    // MARK: Reading and checking

    @Test("A number the source does not state never reaches the screen")
    func grounding() throws {
        let deck = PresentationDeck.parse(Self.answer).grounded(in: Self.source())
        #expect(deck.themes.count == 6)
        #expect(deck.image == nil, "no picture was sent, so the model cannot describe one")
        let cost = deck.themes[3]
        #expect(cost.line.isEmpty, "26% was calculated by the model")
        #expect(cost.items[1].note.isEmpty, "R$ 4,70 was calculated by the model")
        #expect(cost.items.map(\.value) == ["R$ 18,40", "R$ 23,10"])
        #expect(deck.themes[0].rows.map(\.label) == ["Frete por entrega", "Multa", "Adaptação"], "R$ 2.294 was calculated by the model")
        #expect(deck.themes[1].items[1].value == "3 dias", "the text says três dias")
        #expect(deck.themes[5].items[0].label == "Saldo")
        let invented = PresentationDeck.parse(Self.answer.replacingOccurrences(of: "Faltava código em 2.140 peças.", with: "Faltava código em 9.999 peças."))
            .grounded(in: Self.source())
        #expect(invented.themes[1].items[0].sentence.isEmpty)
        #expect(invented.themes[1].beats(.sentence)[0].text == "Peças sem código: 2.140", "the same facts without the model's sentence")
    }

    @Test("Themes appear one by one while the answer arrives, and a cut answer keeps what is whole")
    func streaming() {
        var counts: [Int] = []
        for length in stride(from: 0, through: Self.answer.count, by: 40) {
            let count = PresentationDeck.parse(String(Self.answer.prefix(length))).themes.count
            if counts.last != count { counts.append(count) }
        }
        counts.append(PresentationDeck.parse(Self.answer).themes.count)
        #expect(Array(Set(counts)).sorted() == [0, 1, 2, 3, 4, 5, 6])
        #expect(counts == counts.sorted())
        #expect(PresentationDeck.parse("```json\n" + Self.answer + "\n```").themes.count == 6)
        #expect(PresentationDeck.parse("não sei").themes.isEmpty)
    }

    @Test("The template follows the kind of information, and needs the data it draws")
    func templates() async {
        let model = await Self.model()
        #expect(model.deck.themes.map { model.template(for: $0) } == [.worlds, .sentence, .sentence, .sentence, .wheel, .machine])
        var theme = model.deck.themes[0]
        #expect(theme.works(.worlds) && !theme.works(.wheel) && !theme.works(.machine) && theme.works(.sentence))
        theme.rows = [.init(label: "Multa", values: ["a", "b"])]
        #expect(!theme.works(.worlds), "one line is not a comparison")
        theme = model.deck.themes[0]
        theme.items.append(.init(label: "Terceira"))
        #expect(!theme.works(.worlds), "three options do not fit in two worlds")
        theme = model.deck.themes[4]
        theme.items = [.init(label: "a", value: "3 de maio"), .init(label: "b")]
        #expect(!theme.works(.wheel))
        theme = PresentationTheme(id: 9, title: "O que fazer", nature: .tarefa, items: [.init(label: "Nota", sentence: "Emita a nota.")])
        #expect(theme.works(.next) && !theme.works(.reason) && !theme.works(.page), "no reason to show, and one task is not a list")
        for nature in PresentationNature.allCases {
            #expect(PresentationTemplate.allCases.contains { $0.categories.contains(nature) }, "\(nature) has no template")
        }
    }

    @Test("The library: more than one template in a category, never none, and the choice is kept")
    func library() async throws {
        let defaults = UserDefaults(suiteName: "presentation-tests-\(UUID().uuidString)")!
        let preferences = PresentationPreferences(defaults: defaults)
        #expect(preferences.templates(for: .decisao) == [.worlds, .sentence], "the one made for it comes first")
        preferences.toggle(.worlds, in: .decisao)
        #expect(preferences.templates(for: .decisao) == [.sentence] && preferences.templates(for: .comparacao).contains(.worlds))
        #expect(!preferences.canRemove(.sentence, in: .decisao))
        preferences.toggle(.sentence, in: .decisao)
        #expect(preferences.templates(for: .decisao) == [.sentence], "the last one stays")
        preferences.toggle(.sentence, in: nil)
        #expect(preferences.templates(for: .passos) == [.machine, .next, .page] && preferences.templates(for: .tarefa) == [.reason, .next, .page] && preferences.templates(for: .lista) == [.sentence])
        let again = PresentationPreferences(defaults: defaults)
        #expect(again.library == preferences.library && again.templates(for: .decisao) == [.sentence])

        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in Self.answer }, preferences: again)
        model.present(Self.source())
        await model.work?.value
        #expect(model.template(for: model.deck.themes[0]) == .sentence)
        #expect(model.template(for: model.deck.themes[5]) == .machine)
        again.toggle(.sentence, in: .passos)
        model.open(model.deck.themes[5].id)
        #expect(model.options(for: model.deck.themes[5]) == [.machine, .next, .page, .sentence])
        model.another()
        #expect(model.template(for: model.deck.themes[5]) == .next && model.beat == 0)
    }

    @Test("Two subjects of one category take turns over the chosen templates")
    func turns() async {
        let steps = Self.answer.range(of: "{\"titulo\":\"Fechar")!.lowerBound
        let twice = Self.answer.dropLast(2) + ",\n" + Self.answer[steps...]
        let model = await Self.model(String(twice))
        #expect(model.deck.themes.suffix(2).map { model.template(for: $0) } == [.machine, .next])
    }

    @Test("A date is found as people write it, and dates without a year stay in order")
    func dates() {
        #expect(PresentationWheel.short(["fim de janeiro", "20 de janeiro"]) == ["fim de janeiro", "20 jan"])
        #expect(PresentationDate.parts("22 de dezembro") == .init(day: 22, month: 12, year: nil))
        #expect(PresentationDate.parts("March 2001") == .init(day: nil, month: 3, year: 2001))
        #expect(PresentationDate.parts("14/11/26") == .init(day: 14, month: 11, year: 2026))
        #expect(PresentationDate.parts("2026-02-03") == .init(day: 3, month: 2, year: 2026))
        #expect(PresentationDate.parts("1998") == .init(day: nil, month: nil, year: 1998))
        #expect(PresentationDate.parts("segunda de manhã") == nil && PresentationDate.parts("45/13") == nil && PresentationDate.parts("3 marcas") == nil)
        #expect(PresentationDate.days(["22 de dezembro", "3 de janeiro"]).map { $0[1] - $0[0] } == 12)
        #expect(PresentationDate.days(["2009", "2001"]) == nil)
        #expect(PresentationWheel.short(["22 de dezembro", "3 de janeiro"]) == ["22 dez", "3 jan"])
        #expect(PresentationWheel.short(["março de 2001", "2009", "logo depois"]) == ["mar 2001", "2009", "logo depois"])
        let days = PresentationWheel.plan(["11 de novembro", "14 de novembro", "22 de dezembro"])
        #expect(days.unit == .day && days.marks == [0, 3, 41] && days.names[20] == "dez")
        let bare = PresentationWheel.plan(["20 de janeiro", "fevereiro", "março"]), apart = PresentationWheel.plan(["20 de janeiro", "agosto"])
        #expect(bare.unit == .month && bare.names == [0: "jan"] && apart.names == [0: "jan", 7: "ago"], "a year that the text does not say is never shown")
        #expect(PresentationAnswer.parse("PARA: Marina (se for ela quem lê)\nFAZER: Decida.\n### Sim | já\nOi.", isComplete: true).to == "Marina")
        #expect(PresentationPlanner.system.contains("nunca quem deve fazer"))
        #expect(PresentationWheel.plan(["1998", "2001", "2016"]).marks == [0, 3, 18])
        #expect(PresentationWheel.plan(["antes", "depois"]).unit == .order)
        for texts in [["1500", "2026"], ["1 de janeiro de 2001", "3 de março de 2019"], ["hoje", "amanhã", "sexta"]] {
            let plan = PresentationWheel.plan(texts)
            #expect(plan.count <= 92 && plan.marks.allSatisfy { $0 < plan.count } && Set(plan.marks).count == texts.count)
        }
    }

    @Test("The machines follow the verbs, and only the last one sends the sheet away")
    func machines() {
        func work(_ text: String, _ isLast: Bool = false) -> PresentationMachine.Work { PresentationMachine.work(.init(label: "x", sentence: text), isLast: isLast) }
        #expect(work("Confira o saldo.") == .look && work("Emita as notas.") == .stamp && work("Corte a madeira.") == .make)
        #expect(work("Envie o resumo.", true) == .send && work("Envie o resumo.") == .make)
        #expect(PresentationDots.unit(for: [310, 190, 120, 75]) == 5)
        #expect(PresentationDots.unit(for: [3, 2]) == 1, "people are not cut in half")
        #expect(PresentationDots.unit(for: [0.4, 0.9]) < 0.02)
    }

    @Test("Things are dots, money is bars, and a comparison shows every value from its first sentence")
    func comparisonDrawings() {
        func theme(_ values: [String], line: String = "O Sul fez mais.") -> PresentationTheme {
            PresentationTheme(id: 0, title: "Custo do frete", line: line, nature: .comparacao,
                              items: values.enumerated().map { .init(label: "\($0.offset)", value: $0.element, sentence: "Agora é \($0.element).") })
        }
        #expect(theme(["310", "190"]).isCountable && theme(["12 dias", "3 dias"]).isCountable)
        #expect(!theme(["R$ 18,40", "R$ 23,10"]).isCountable && !theme(["R$ 18", "R$ 23"]).isCountable && !theme(["20%", "80%"]).isCountable)
        #expect(PresentationDrawing.make(theme(["R$ 18,40", "R$ 23,10"]), .sentence, picture: nil) is PresentationFigures)
        #expect(theme(["310", "190"]).beats(.sentence).count == 2)
        #expect(theme(["310", "190"], line: "custo do frete").beats(.sentence).map(\.text) == ["Agora é 310."], "a title is not a sentence")
    }

    nonisolated static let request = """
    Oi, tudo bem? Desculpa o texto longo, a semana foi corrida por aqui.
    O fornecedor da tinta avisou ontem que a fábrica para no dia 20 de janeiro, e só volta em março.
    Hoje temos tinta para 14 dias de produção. Sem um pedido novo, a linha azul para na primeira semana de fevereiro.
    Conversei com eles e conseguimos reservar 300 litros, mas a reserva só vale até sexta-feira.
    Você consegue aprovar a compra de R$ 12.600,00 até sexta? Sem a tua aprovação eles liberam a tinta para outro cliente.
    Também preciso que você confirme o endereço de entrega, porque o galpão antigo fecha no fim do mês.
    A Helena pediu a planilha de custos atualizada para a reunião de segunda-feira, ela quer comparar com o ano passado.
    O resto pode esperar: a pintura da fachada ficou para abril e o seguro já foi renovado.
    Obrigado, Davi
    """

    nonisolated static let tasks = """
    {"essencia":"Responda à Rota Verde até 22 de dezembro e feche o mês.","imagem":null,"temas":[
    {"titulo":"O que fazer","frase":"","natureza":"tarefa","itens":[
    {"rotulo":"Rota Verde","valor":"até o dia 22 de dezembro","fala":"Responda à Rota Verde.","contexto":"O frete subiu para R$ 23,10 por entrega. A Rota Verde cobra R$ 19,80.","quem":"a Marina","linha":10},
    {"rotulo":"Saldo","valor":"","fala":"Confira o saldo da oficina Leste.","contexto":"A oficina ficou dois dias sem receber pedidos.","quem":"","linha":11},
    {"rotulo":"Notas","valor":"","fala":"Emita as notas pendentes.","contexto":"Sem elas faltam 999 notas.","quem":"","linha":11},
    {"rotulo":"Resumo","valor":"","fala":"Envie o resumo ao Caio.","contexto":"É o último passo para fechar o mês.","quem":"o Caio","linha":11}],"quadro":[],"porque":"","acao":"","linhas":[10,11]}]}
    """

    @Test("A task comes with its reason and its deadline, and an invented number takes the reason away")
    func tasks() async throws {
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in Self.tasks }, preferences: Self.preferences())
        model.present(Self.source())
        await model.work?.value
        let theme = try #require(model.deck.themes.first)
        #expect(theme.nature == .tarefa && model.options(for: theme) == [.reason, .next, .page, .sentence] && model.template(for: theme) == .reason)
        #expect(theme.items[0].facts.map { "\($0.name) \($0.value)" } == ["Até 22 de dezembro", "Para a Marina"])
        #expect(theme.items[2].context.isEmpty && !theme.items[2].sentence.isEmpty)
        #expect(model.beats(of: theme).count == 4, "one press for each task")
        #expect(model.beats(of: theme)[0].text == "O frete subiu para R$ 23,10 por entrega. A Rota Verde cobra R$ 19,80. Responda à Rota Verde. Até 22 de dezembro. Para a Marina.")
    }

    nonisolated static let advice = """
    FAZER: Aprove a compra e confirme o endereço até sexta-feira.
    PORQUE: Sem a aprovação, a tinta vai para outro cliente e a linha azul para em fevereiro.
    PARA: o Davi
    ### Aprovar agora | se o valor cabe no mês
    Oi, Davi.
    Pode comprar, os R$ 12.600,00 estão aprovados.
    O endereço novo é [endereço do galpão].
    A planilha segue até segunda-feira, dia 27.
    ### Pedir mais prazo | se falta conferir o caixa
    Davi, preciso conferir o caixa antes. Você consegue segurar a reserva até segunda-feira?
    """

    static func answered(_ raw: String = advice, _ request: String = request) async -> PresentationStageModel {
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in Self.tasks },
                                           writer: PresentationWriter(complete: { _, _, _, _ in raw }, reader: "Ana"), preferences: preferences())
        model.present(PresentationSource(kind: .selection, name: "Mail", text: request + Self.source().lines.joined(separator: "\n")))
        await model.work?.value
        await model.writerWork?.value
        return model
    }

    @Test("The last slide: one click copies from anywhere, the gaps stay visible, and only the last slide writes")
    func lastSlide() async {
        let model = await Self.answered()
        var copied: [String] = [], written: [String] = []
        model.onCopy = { copied.append($0) }
        model.onWrite = { written.append($0) }
        #expect(model.writing == .ready && model.answer.replies.map(\.name) == ["Aprovar agora", "Pedir mais prazo"] && model.answer.to == "o Davi")
        #expect(model.copyText.contains("[endereço do galpão]") && model.copyText.contains("R$ 12.600,00"))
        #expect(model.copyText.contains("dia [conferir]") && !model.copyText.contains("27"), "a date the text does not state is a gap")
        model.open(0, beat: 1)
        model.target = "Mail"
        model.handle(.write)
        #expect(model.isAtEnd && written.isEmpty, "the words are seen before they are written")
        model.handle(.back)
        #expect(model.layer == .theme && model.beat == 1)
        model.handle(.copy)
        #expect(model.isAtEnd && copied == [model.copyText] && model.copyTitle == "Copiado")
        model.handle(.pick(2))
        #expect(model.chosen == 1 && model.copyTitle == "Copiar resposta" && model.copyText.hasPrefix("Davi, preciso"))
        model.handle(.write)
        #expect(written == [model.copyText] && copied.count == 1)
        model.target = nil
        model.handle(.write)
        #expect(written.count == 1, "no field, nothing is written")
    }

    @Test("A text nobody has to answer gives its tasks or its summary, also when the model fails")
    func withoutReply() async {
        let none = await Self.answered("FAZER: Guarde este texto.\nPORQUE: Ele não pede nada.\nPARA:\n")
        #expect(none.reply == nil && none.advice.action == "Guarde este texto." && none.copyTitle == "Copiar tarefas")
        #expect(none.copyText.hasPrefix("• Responda à Rota Verde (até 22 de dezembro, para a Marina)"))
        let article = PresentationAnswer.parse("PARA: ninguém\nFAZER: registre-se para votar\nPORQUE: o prazo é curto\n### reparar a parede | quando\nReparar custa menos.", isComplete: true)
        #expect(article.replies.isEmpty && article.to.isEmpty, "Nobody asked, so there is nothing to answer")
        #expect(article.action == "Registre-se para votar." && article.why == "O prazo é curto.")
        let dated = PresentationDeck.parse(Self.tasks.replacingOccurrences(of: "Responda à Rota Verde.", with: "Responda à Rota Verde até 22 de dezembro."))
        #expect(dated.tasks[0].copied.components(separatedBy: "22 de dezembro").count == 2, "\(dated.tasks[0].copied)")
        let plain = await Self.model()
        #expect(plain.copyTitle == "Copiar tarefas" && !plain.copyText.isEmpty)
        let failed = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in Self.tasks },
                                            writer: PresentationWriter(complete: { _, _, _, _ in throw MiniBoxAIRunnerError.serverUnreachable("x") }), preferences: Self.preferences())
        failed.present(Self.source())
        await failed.work?.value
        await failed.writerWork?.value
        failed.finish()
        #expect(failed.writing == .failed && failed.advice.action == "Responda à Rota Verde." && !failed.advice.why.isEmpty)
    }

    @Test("A copy asked before the words are ready happens once, when they are")
    func earlyCopy() async {
        let gate = AsyncStream<Void>.makeStream()
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in Self.tasks }, writer: PresentationWriter(complete: { _, _, _, partial in
            partial(String(Self.advice.prefix(210)))
            for await _ in gate.stream {}
            return Self.advice
        }, reader: ""), preferences: Self.preferences())
        var copied = 0
        model.onCopy = { _ in copied += 1 }
        model.present(Self.source())
        await model.work?.value
        model.copy()
        #expect(model.isAtEnd && copied == 0 && model.copyTitle == "Copio já")
        gate.continuation.finish()
        await model.writerWork?.value
        #expect(copied == 1 && model.copyTitle == "Copiado")
        model.clear()
        #expect(model.answer == PresentationAnswer() && model.copied == nil && !model.isAtEnd)
    }

    @Test("The words of an answer arrive whole: no half word, no half number")
    func partialAnswer() {
        for end in stride(from: 20, to: Self.advice.count, by: 7) {
            let partial = PresentationAnswer.parse(String(Self.advice.prefix(end)), isComplete: false)
            let shown = partial.replies.first?.text ?? "", whole = PresentationAnswer.parse(Self.advice, isComplete: true).replies[0].text
            #expect(whole.hasPrefix(shown) && (shown.isEmpty || shown == whole || " \n".contains(whole[whole.index(whole.startIndex, offsetBy: shown.count)])), "\(shown.suffix(20))")
            #expect(partial.action.isEmpty || partial.action.hasSuffix("sexta-feira."))
        }
    }

    @Test("The field for the answer is the message box, not the search, the address or the page")
    func replyField() {
        typealias Field = MiniBoxReplyField.Candidate
        let window = CGRect(x: 0, y: 0, width: 1400, height: 900)
        func name(_ fields: [Field], _ pointer: CGPoint? = nil) -> String? { MiniBoxReplyField.best(fields, window: window, near: pointer).map { fields[$0].name } }
        let search = Field(role: "AXTextField", name: "Search", frame: CGRect(x: 400, y: 10, width: 500, height: 30), isFocused: true)
        let channel = Field(role: "AXTextArea", name: "Message to geral", frame: CGRect(x: 250, y: 820, width: 600, height: 40))
        let thread = Field(role: "AXTextArea", name: "Reply…", frame: CGRect(x: 900, y: 700, width: 450, height: 40))
        #expect(name([search, channel]) == "Message to geral")
        #expect(name([search, channel, thread], CGPoint(x: 1000, y: 300)) == "Reply…" && name([thread, channel], CGPoint(x: 400, y: 300)) == "Message to geral")
        let page = Field(role: "AXTextArea", name: "", frame: CGRect(x: 0, y: 40, width: 1400, height: 860))
        #expect(name([page]) == nil, "a whole document is not an answer's field")
        var terminal = page
        terminal.isFocused = true
        #expect(name([terminal]) == "", "unless the cursor is in it, as in a terminal")
        #expect(name([search]) == nil)
        #expect(name([Field(role: "AXTextField", name: "Nome do cliente", frame: CGRect(x: 10, y: 500, width: 300, height: 30))]) == nil)
        #expect(name([Field(role: "AXTextField", subrole: "AXSecureTextField", name: "message", frame: CGRect(x: 10, y: 500, width: 300, height: 30), isFocused: true)]) == nil)
    }

    @Test("A passage far down the source is brought into view")
    func passage() async throws {
        func offset(_ line: Int) async throws -> CGFloat {
            let answer = """
            {"essencia":"A cidade decide sobre a biblioteca.","imagem":null,"temas":[{"titulo":"Votar","frase":"A cidade vota.","natureza":"conceito","itens":[],"quadro":[],"porque":"","acao":"","linhas":[\(line)]}]}
            """
            let model = await Self.model(answer, source: PresentationSource(kind: .selection, name: "Safari", text: Self.english + "\n" + Self.english))
            model.open(model.deck.themes[0].id); model.handle(.deeper)
            let size = Self.screens[0], bounds = NSRect(origin: .zero, size: size)
            let host = NSHostingView(rootView: PresentationStageView(model: model, engine: PresentationEngine()).frame(width: size.width, height: size.height))
            let window = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.contentView = host
            host.frame = bounds
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(400))
            host.layoutSubtreeIfNeeded()
            func scrolls(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
            return scrolls(host).map(\.contentView.bounds.minY).max() ?? -1
        }
        let first = try await offset(1), last = try await offset(16)
        #expect(first == 0 && last > 100, "\(first) \(last)")
    }

    @Test("A template newer than the saved choice starts in use, and a refused one stays out")
    func newTemplates() {
        let defaults = UserDefaults(suiteName: "presentation-tests-\(UUID().uuidString)")!
        defaults.set(["passos": ["sentence"]], forKey: "minibox.prism.presentation.library")
        let old = PresentationPreferences(defaults: defaults)
        #expect(old.templates(for: .passos) == [.next, .page, .sentence])
        old.toggle(.next, in: .passos)
        #expect(PresentationPreferences(defaults: defaults).templates(for: .passos) == [.page, .sentence])
    }

    @Test("Numbers are read the way Brazilians write them")
    func numbers() {
        #expect(PresentationNumber.measure("R$ 4.500,00")?.value == 4_500)
        #expect(PresentationNumber.measure("R$ 18,40")?.value == 18.4)
        #expect(PresentationNumber.measure("2.140 peças")?.value == 2_140)
        #expect(PresentationNumber.measure("-12%")?.value == -12)
        #expect(PresentationNumber.measure("de 3 a 5") == nil)
        #expect(PresentationNumber.value("5.3.1") == nil)
        #expect(PresentationNumber.keys(in: "2140") == PresentationNumber.keys(in: "2.140"))
    }

    @Test("A picture is read, gets its own theme, and its numbers say where they came from")
    func picture() throws {
        let image = try Self.chart()
        let mixed = PresentationDeck.parse(Self.answer).grounded(in: Self.source(image: image))
        let theme = try #require(mixed.themes.first)
        #expect(theme.nature == .imagem && theme.works(.sentence))
        #expect(theme.items.allSatisfy { !$0.fromImage }, "the text states the same numbers")
        let only = PresentationDeck.parse(Self.answer)
            .grounded(in: PresentationSource(kind: .clipboard, name: "imagem", text: "", image: image))
        #expect(only.themes.first?.items.allSatisfy(\.fromImage) == true)
        #expect(only.themes.first { $0.title == "Escolher a transportadora" }?.items.allSatisfy { $0.value.isEmpty } == true)
    }

    @Test("A chart, a table or a photo opens the presentation. A screen with words stays the last subject")
    func pictureFirst() throws {
        let image = try Self.chart()
        func deck(_ kind: String, _ own: Bool = false) -> PresentationDeck {
            let answer = own ? Self.answer.replacingOccurrences(of: "\"natureza\":\"numeros\"", with: "\"natureza\":\"imagem\"") : Self.answer
            var deck = PresentationDeck.parse(answer)
            deck.image?.kind = kind
            return deck.grounded(in: Self.source(image: image))
        }
        for kind in ["grafico", "Gráfico", "tabela", "foto", "diagrama"] { #expect(deck(kind).themes.first?.nature == .imagem, "\(kind)") }
        for kind in ["tela", "documento", ""] { #expect(deck(kind).themes.last?.id == PresentationDeck.pictureID, "\(kind)") }
        #expect(deck("grafico", true).themes.first?.nature == .imagem, "the model's own subject about the picture")
        #expect(deck("grafico", true).themes.filter { $0.nature == .imagem }.count == 1)
    }

    @Test("A photo of the display says which window is the subject, and an empty one says what to do")
    @MainActor
    func screenPhoto() {
        let source = PresentationSource(kind: .screen, name: "Notas", text: "# Notas\nReunião às 10h")
        #expect(PresentationPlanner.prompt(source, hasImage: true).contains("onde está o cursor"))
        #expect(!PresentationPlanner.prompt(Self.source(), hasImage: false).contains("cursor"))
        #expect(PresentationSource.missing(.screen, canSeeScreen: false).contains("Gravação de Tela"))
        #expect(!PresentationSource.missing(.screen, canSeeScreen: true).contains("Gravação"))
        let model = PresentationStageModel(preferences: Self.preferences())
        model.showEmpty(PresentationSource.missing(.clipboard))
        #expect(model.under.contains("⌥⇧C"))
    }

    @Test("Only the window under the pointer is read")
    func screenText() {
        typealias Window = MiniBoxTextBridge.ScreenWindow
        let left = Window(app: "Mail", frame: CGRect(x: 0, y: 0, width: 0.5, height: 0.95))
        let right = Window(app: "Notas", frame: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.95))
        func piece(_ text: String, _ x: CGFloat, _ y: CGFloat) -> MiniBoxTextBridge.ReadPiece { (CGRect(x: x, y: y, width: 0.1, height: 0.02), text) }
        let pieces = [piece("Assunto", 0.1, 0.8), piece("Compras", 0.6, 0.8), piece("Corpo", 0.1, 0.6), piece("Tinta", 0.6, 0.6), piece("R$ 80", 0.8, 0.6),
                      piece("Arquivo", 0.05, 0.97)]
        func read(_ windows: [Window], _ x: CGFloat) -> (text: String, app: String) {
            MiniBoxTextBridge.screenText(pieces, windows: windows, pointer: CGPoint(x: x, y: 0.5))
        }
        let notes = read([left, right], 0.7)
        #expect(notes.app == "Notas" && notes.text == "Compras\nTinta | R$ 80")
        #expect(read([left, right], 0.2) == ("Assunto\nCorpo", "Mail"))
        let front = Window(app: "Calculadora", frame: CGRect(x: 0, y: 0, width: 1, height: 0.95))
        #expect(read([front, left, right], 0.2).text == "Assunto | Compras\nCorpo | Tinta | R$ 80", "what is behind is not seen")
        #expect(read([], 0.2).text.contains("Arquivo"), "only a desktop: everything that was read")
    }

    @Test("The photo is cut at the window under the pointer")
    func subjectPhoto() throws {
        typealias Window = MiniBoxTextBridge.ScreenWindow
        let context = try #require(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); context.fill(CGRect(x: 200, y: 100, width: 200, height: 100))
        let image = try #require(context.makeImage())
        let windows = [Window(app: "Embaixo", frame: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)), Window(app: "Em cima", frame: CGRect(x: 0.5, y: 0.5, width: 0.7, height: 0.5))]
        func cut(_ windows: [Window], _ x: CGFloat, _ y: CGFloat) throws -> (Int, Int, NSColor) {
            let photo = MiniBoxTextBridge.subjectPhoto(image, windows: windows, pointer: CGPoint(x: x, y: y))
            return (photo.width, photo.height, try #require(NSBitmapImageRep(cgImage: photo).colorAt(x: photo.width / 2, y: photo.height / 2)))
        }
        let below = try cut(windows, 0.2, 0.2), above = try cut(windows, 0.8, 0.8)
        #expect(below.0 == 200 && below.1 == 100 && below.2.redComponent > 0.9 && below.2.blueComponent < 0.1)
        #expect(above.0 == 200 && above.1 == 100 && above.2.blueComponent > 0.9 && above.2.redComponent < 0.1, "a window that leaves the display is cut at its edge")
        #expect(try cut([], 0.2, 0.2).0 == 400, "only a desktop: the whole display")
    }

    @Test("The tabs of a browser in full screen are not the window: the page is")
    func tabsOfFullScreen() {
        typealias Window = MiniBoxTextBridge.ScreenWindow
        let tabs = Window(app: "Navegador", frame: CGRect(x: 0, y: 956.0 / 1080, width: 1, height: 124.0 / 1080))
        let page = Window(app: "Navegador", frame: CGRect(x: 0, y: 0, width: 1, height: 992.0 / 1080))
        let small = Window(app: "Navegador", frame: CGRect(x: 0.3, y: 0.4, width: 0.4, height: 0.2))
        let other = Window(app: "Player", frame: CGRect(x: 0, y: 0.9, width: 1, height: 0.1))
        #expect(MiniBoxTextBridge.withoutBars([tabs, page]) == [page])
        #expect(MiniBoxTextBridge.withoutBars([small, other, page]) == [small, other, page], "a small window, or another app, is still a window")
    }

    @Test("Two machines of the person read together, and neither thinks first")
    func readers() throws {
        let name = "apresentacao.tests." + UUID().uuidString, own = try #require(UserDefaults(suiteName: name))
        defer { own.removePersistentDomain(forName: name) }
        #expect(MiniBoxAIOrder.pair(in: own) == nil, "one machine alone")
        let remote = MiniBoxAIReader(name: "Escritório", profile: MiniBoxAIProfile(backend: .openAICompatible, model: "Qwen:Q8_0", effort: .xhigh, endpointURL: "http://192.168.0.10:8001/v1"))
        let cloud = MiniBoxAIReader(name: "Online", profile: MiniBoxAIProfile(backend: .openAICompatible, endpointURL: "https://exemplo.test/v1"))
        let here = MiniBoxAIReader(name: "Aqui", profile: MiniBoxAIProfile(backend: .splashLocal))
        MiniBoxAIOrder.save([remote, cloud, here], in: own)
        let pair = try #require(MiniBoxAIOrder.pair(in: own))
        #expect(pair.first.model == "Qwen:Q8_0" && pair.first.effort == .off && pair.second.backend == .splashLocal && pair.second.effort == .off)
        #expect(MiniBoxAIOrder.next(after: remote.profile, isPrivateOnly: true, in: own) == here && MiniBoxAIOrder.next(after: remote.profile, isPrivateOnly: false, in: own) == cloud)
        #expect(MiniBoxAIOrder.name(of: remote.profile, in: own) == "Escritório")
    }

    @Test("Without the model the text's own structure is shown")
    func local() {
        let deck = PresentationDeck.local(from: PresentationSource(kind: .selection, name: "x", text: """
        # Compras
        - Parafusos
        - Tinta azul
        # Medidas
        Altura: 12 cm
        Largura: 30 cm
        # Nota
        A entrega é na porta dos fundos.
        """))
        #expect(deck.themes.map(\.title) == ["Compras", "Medidas", "Nota"])
        #expect(deck.themes.map(\.nature) == [.lista, .comparacao, .conceito])
        #expect(deck.themes[0].beats(.sentence).map(\.text) == ["Compras", "Parafusos", "Tinta azul"])
        #expect(!PresentationDeck.local(from: Self.source()).themes.isEmpty)

        // A name on the first line is the title once, and what comes after it is what is read.
        let report = PresentationDeck.local(from: PresentationSource(kind: .selection, name: "x", text: """
        Relatório de novembro
        A migração atrasou três dias.
        A loja nova abriu no prazo.
        """))
        #expect(report.themes[0].title == "Relatório de novembro" && report.themes[0].line == "A migração atrasou três dias.")
    }

    @Test("Every part of a long copy reaches the reader and the last correction keeps its original line")
    func longText() async throws {
        let text = "Abertura aprovada.\n\n" + String(repeating: "Registro de rotina. ", count: 5_000)
            + "\n## Correção\nAbertura suspensa."
        let copy = PresentationSource(kind: .clipboard, name: "x", text: text)
        #expect(copy.originalText == text && !copy.wasTruncated)
        #expect(copy.lines.allSatisfy { $0.count <= 600 })
        let screen = PresentationSource(kind: .screen, name: "x", text: "Podemos abrir?")
        let source = await screen.includingClipboard(text) { _, _ in true }
        #expect(source.originalText.hasSuffix(text))
        let last = source.lines.count
        let parts = source.parts(Array(1...last))
        #expect(parts.count > 2 && parts.flatMap { $0 } == Array(1...last))
        let calls = Counter()
        let planner = PresentationPlanner { _, input, _, _ in
            if input.contains("MATERIAL (linhas numeradas)") {
                #expect(input.contains("1| Podemos abrir?") && input.contains("\(last)| Abertura suspensa."))
                return #"{"essencia":"Não abra.","temas":[{"titulo":"Correção","linhas":[\#(last)]}]}"#
            }
            await calls.add()
            let rows = input.split(separator: "\n").compactMap { Int($0.prefix(while: \.isNumber)) }
            let first = try #require(rows.first), last = try #require(rows.last)
            return #"{"pergunta":"Podemos abrir?","linhas":[\#(first),\#(last)]}"#
        }
        let deck = try await planner.plan(source) { _ in }
        #expect(await calls.count == parts.count)
        #expect(deck.themes.first?.lines == [last])
    }

    /// A reader that finds every line indispensable, which is what the private models do with dense text.
    private static func echo(_ calls: Counter) -> PresentationPlanner {
        PresentationPlanner { _, input, _, _ in
            if !input.contains("os detalhes de um tema só") { await calls.add() }
            let rows = input.split(separator: "\n").compactMap { row in row.contains("| ") ? Int(row.prefix(while: \.isNumber)) : nil }
            if input.contains("MATERIAL (linhas numeradas)") {
                return #"{"essencia":"Não abra.","temas":[{"titulo":"Correção","linhas":[\#(rows.last ?? 0)]}]}"#
            }
            return "{\"linhas\":\(rows)}"
        }
    }

    @Test("A screen with a dense copy of 36 thousand letters is read in one request, on ⌥⇧P")
    func denseCopy() async {
        let screen = PresentationSource(kind: .screen, name: "x", text: (1...39).map { "Linha \($0) da tela" }.joined(separator: "\n"))
        let copy = (1...226).map { "Item \($0): " + String(repeating: "fato \($0) ", count: 16) }.joined(separator: "\n")
        let source = await screen.includingClipboard(copy) { _, _ in true }
        #expect(source.clipboardStart == 40 && source.lines.reduce(0) { $0 + $1.count } > 30_000)
        let calls = Counter(), model = PresentationStageModel(planner: Self.echo(calls), preferences: Self.preferences())
        model.present(source)
        await model.work?.value
        #expect(model.status == .ready && model.readingError == nil && model.readingTitle == "Não abra.")
        #expect(await calls.count == 1)
    }

    @Test("A reader that keeps every line of a huge copy still gets its answer, after one pass")
    func readerKeepsEverything() async throws {
        let text = (1...3_000).map { "Item \($0): " + String(repeating: "fato \($0) ", count: 6) }.joined(separator: "\n")
        let source = PresentationSource(kind: .clipboard, name: "x", text: text)
        let calls = Counter(), parts = source.parts(Array(1...source.lines.count))
        #expect(source.needsParts && parts.count > 2)
        let deck = try await Self.echo(calls).plan(source) { _ in }
        #expect(await calls.count == parts.count + 1)
        #expect(deck.themes.first?.lines == [source.lines.count] && deck.evidenceLines?.count == source.lines.count)
    }

    @Test("Claude gets a text only when it was asked for, whole and without a secret")
    func online() async {
        let local = Counter(), remote = Counter()
        let model = PresentationStageModel(planner: Self.echo(local), online: { _ in
            var planner = Self.echo(remote)
            planner.isOnline = true
            return planner
        }, preferences: Self.preferences())
        let long = (1...3_000).map { "Item \($0): " + String(repeating: "fato \($0) ", count: 6) }.joined(separator: "\n")
        model.isOnline = true
        model.present(PresentationSource(kind: .screen, name: "x", text: long))
        await model.work?.value
        #expect(model.status == .ready && model.record?.online == true)
        #expect(await remote.count == 1)
        #expect(await local.count == 0)
        model.retry()
        await model.work?.value
        #expect(await remote.count == 2, "another try is with the same AI")

        model.present(PresentationSource(kind: .screen, name: "x", text: "password=abc12345xyz"))
        await model.work?.value
        #expect(model.readingError == PresentationOnline.secret)
        #expect(await remote.count == 2)

        model.clear()
        model.present(PresentationSource(kind: .screen, name: "x", text: "Uma linha.\nOutra linha."))
        await model.work?.value
        #expect(model.record?.online == nil)
        #expect(await remote.count == 2)
        #expect(await local.count == 1)
    }

    @Test("A failed part cannot turn a provisional reading into a completed history entry")
    func failedPart() async {
        let model = PresentationStageModel(planner: PresentationPlanner { _, input, _, _ in
            if input.contains("Parte 1 de") { return #"{"pergunta":"Podemos abrir?","linhas":[1]}"# }
            throw MiniBoxAIRunnerError.emptyResponse
        }, preferences: Self.preferences())
        let text = String(repeating: "Registro de rotina.\n", count: 2500) + "Aprovação retirada."
        model.present(PresentationSource(kind: .clipboard, name: "x", text: text))
        await model.work?.value
        #expect(model.readingError != nil && model.record?.deck == nil && model.readingTitle.isEmpty)
        #expect(model.readingText == text)
    }

    @Test("What the model says about a picture is checked too, and so are numbers in words")
    func claims() throws {
        let image = try Self.chart()
        let invented = Self.answer.replacingOccurrences(of: "Gráfico de barras com as entregas de cada oficina em novembro.",
                                                        with: "Gráfico com 999 entregas.")
        let deck = PresentationDeck.parse(invented).grounded(in: Self.source(image: image))
        #expect(deck.image != nil && deck.image?.summary == "")
        let words = PresentationDeck.parse(Self.answer.replacingOccurrences(of: "Três tarefas, nesta ordem.", with: "Oito tarefas, nesta ordem."))
            .grounded(in: Self.source())
        #expect(words.themes[5].line.isEmpty)
    }

    @Test("A copied picture is used, and text copied with a drawing of itself stays text")
    func clipboardPicture() async throws {
        let board = NSPasteboard(name: .init("presentation-tests-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let png = try Self.chart()
        func copy(_ text: String?) {
            board.clearContents()
            let item = NSPasteboardItem()
            item.setData(png, forType: .png)
            if let text { item.setString(text, forType: .string) }
            board.writeObjects([item])
        }
        copy(nil)
        #expect(await MiniBoxTextBridge.captureClipboardImage(pasteboard: board)?.imagePNGData != nil)
        copy("https://example.com/grafico.png")
        #expect(await MiniBoxTextBridge.captureClipboardImage(pasteboard: board) != nil)
        copy("Norte\t120\nSul\t310")
        #expect(await MiniBoxTextBridge.captureClipboardImage(pasteboard: board) == nil)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        try png.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        board.clearContents()
        board.writeObjects([file as NSURL])
        #expect(await MiniBoxTextBridge.captureClipboardImage(pasteboard: board)?.imagePixelSize != nil)
    }

    // MARK: Moving

    private static func model(_ answer: String = answer, source: PresentationSource? = nil) async -> PresentationStageModel {
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in answer }, preferences: preferences())
        model.present(source ?? Self.source())
        await model.work?.value
        return model
    }

    private static func preferences() -> PresentationPreferences {
        let made = PresentationPreferences(defaults: UserDefaults(suiteName: "presentation-tests-\(UUID().uuidString)")!)
        made.form = .windows
        return made
    }

    @Test("One key goes through everything, and back never loses the place")
    func layers() async {
        let model = await Self.model()
        var closed = false
        model.onClose = { closed = true }
        #expect(model.status == .ready && model.layer == .essence && model.selected == nil)
        model.handle(.next)
        #expect(model.layer == .windows)
        model.handle(.next)
        #expect(model.layer == .theme && model.theme?.title == "Escolher a transportadora" && model.beat == 0)
        var presses = 0
        while !model.isAtEnd, presses < 60 { model.handle(.next); presses += 1 }
        #expect(model.seen.count == 6 && model.layer == .essence && model.copyText.contains("22 de dezembro"))
        #expect(presses == model.deck.themes.map { model.beats(of: $0).count }.reduce(0, +))
        model.handle(.next)
        #expect(model.isAtEnd && !closed, "one press too many does not close the last slide")
        model.handle(.back)
        #expect(!model.isAtEnd && model.layer == .theme && model.seen.contains(model.selected ?? -1), "back gives the last sentence again")
        model.handle(.shallower); model.handle(.shallower)
        #expect(model.layer == .essence && model.essence == model.deck.essence)

        model.handle(.pick(2)); model.handle(.next)
        #expect(model.theme?.title == "Atraso na migração" && model.beat == 1)
        model.handle(.deeper)
        #expect(model.layer == .original)
        model.handle(.close)
        #expect(model.layer == .theme && model.beat == 1, "the original words give back the same sentence")
        model.handle(.back)
        #expect(model.beat == 0)
        model.handle(.next); model.handle(.shallower)
        #expect(model.layer == .windows && model.theme?.title == "Atraso na migração")
        model.handle(.close)
        #expect(model.layer == .essence && !closed)
        model.handle(.close)
        #expect(closed)
        model.handle(.pick(9))
        #expect(model.layer == .essence)
    }

    @Test("A panel closes before anything behind it does")
    func panels() async {
        let model = await Self.model()
        model.open(0)
        model.handle(.settings)
        #expect(model.panel == .reading)
        model.handle(.next)
        #expect(model.beat == 0, "the space bar does nothing behind a panel")
        model.handle(.close)
        #expect(model.panel == nil && model.layer == .theme)
    }

    @Test("When the model fails, the text is still presented with the reason")
    func failure() async {
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in throw MiniBoxAIRunnerError.serverUnreachable("x") },
                                           preferences: Self.preferences())
        model.present(Self.source())
        await model.work?.value
        #expect(model.status == .local("Nenhuma das suas IAs respondeu agora. Veja a ordem em Ajustes."))
        #expect(!model.deck.themes.isEmpty)
    }

    @Test("The same text opens again without asking the model")
    func reopening() async {
        let calls = Counter()
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in await calls.add(); return Self.answer },
                                           preferences: Self.preferences())
        model.present(Self.source())
        await model.work?.value
        model.beginCapture()
        model.present(Self.source())
        #expect(model.status == .ready && model.deck.themes.count == 6)
        model.retry()
        await model.work?.value
        #expect(await calls.count == 2, "only the first time and the explicit retry")
    }

    @Test("Closing forgets the text and the picture, and a picture is never kept for later")
    func forgetting() async throws {
        let calls = Counter()
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in await calls.add(); return Self.answer },
                                           preferences: Self.preferences())
        let source = Self.source(image: try Self.chart())
        for _ in 0..<2 {
            model.present(source)
            await model.work?.value
            #expect(model.picture != nil)
            model.clear()
            #expect(model.source == nil && model.picture == nil && model.deck.themes.isEmpty)
        }
        #expect(await calls.count == 2)
        model.present(source)
        model.showEmpty()
        #expect(model.status == .empty && model.source == nil)
    }

    @Test("A theme opened while the answer arrives stays open, or the reader returns to the first layer")
    func growingAnswer() async throws {
        let source = Self.source(image: try Self.chart())
        func opened(_ final: String) async -> PresentationStageModel {
            let gate = AsyncStream<Void>.makeStream()
            let early = String(Self.answer.prefix(upTo: Self.answer.range(of: "{\"titulo\":\"Atraso")!.lowerBound))
            let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, onPartial in
                onPartial(early)
                for await _ in gate.stream {}
                return final
            }, preferences: Self.preferences())
            model.present(source)
            while model.deck.themes.isEmpty { await Task.yield() }
            model.open(PresentationDeck.pictureID)
            #expect(model.theme?.nature == .imagem)
            gate.continuation.finish()
            await model.work?.value
            return model
        }
        let kept = await opened(Self.answer.replacingOccurrences(of: "\"natureza\":\"numeros\"", with: "\"natureza\":\"imagem\""))
        #expect(kept.layer == .theme && kept.theme?.title == "Custo do frete")
        let same = await opened(Self.answer)
        #expect(same.layer == .theme && same.selected == PresentationDeck.pictureID)
        let lost = await opened(Self.answer.replacingOccurrences(of: "\"imagem\":{\"tipo\"", with: "\"outra\":{\"tipo\""))
        #expect(lost.layer == .essence && lost.selected == nil)
    }

    private actor Counter { var count = 0; func add() { count += 1 } }

    @Test("The keyboard leaves other shortcuts alone")
    func keys() {
        #expect(PresentationStageModel.key(code: 53, characters: "\u{1b}", modifiers: []) == .close)
        #expect(PresentationStageModel.key(code: 125, characters: "", modifiers: [.function, .numericPad]) == .deeper)
        #expect(PresentationStageModel.key(code: 20, characters: "3", modifiers: []) == .pick(3))
        #expect(PresentationStageModel.key(code: 24, characters: "=", modifiers: .command) == .larger)
        #expect(PresentationStageModel.key(code: 8, characters: "c", modifiers: .command) == .copy)
        #expect(PresentationStageModel.key(code: 36, characters: "\r", modifiers: .command) == .write)
        #expect(PresentationStageModel.key(code: 9, characters: "v", modifiers: .command) == nil)
        #expect(PresentationStageModel.key(code: 48, characters: "\t", modifiers: []) == nil)
        #expect(PresentationStageModel.key(code: 49, characters: " ", modifiers: []) == .next)
        #expect(PresentationStageModel.key(code: 49, characters: " ", modifiers: [], usesFocus: true) == nil, "the button with the ring gets it")
        #expect(PresentationStageModel.key(code: 125, characters: "", modifiers: [], layer: .original) == .scroll(1, page: false))
        #expect(PresentationStageModel.key(code: 126, characters: "", modifiers: [], layer: .theme) == .shallower)
        #expect(PresentationStageModel.key(code: 123, characters: "", modifiers: []) == .back)
        #expect(PresentationStageModel.key(code: 121, characters: "", modifiers: []) == .scroll(1, page: true))
    }

    @Test("The stage answers its command keys before the app's menu does")
    func commandKeys() throws {
        let panel = PresentationPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        var taken: [PresentationStageModel.Key] = []
        panel.onKey = { taken.append($0) }
        func press(_ characters: String, _ code: UInt16) throws -> Bool {
            panel.performKeyEquivalent(with: try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
        }
        #expect(try press(",", 43), "the menu has ⌘, for the settings of the whole Veto")
        #expect(try press("=", 24))
        #expect(try !press("w", 13))
        #expect(taken == [.settings, .larger])
    }

    // MARK: Accessibility

    @Test("A word is never broken, and a text gets smaller letters instead of leaving its box")
    func wholeWords() {
        let letters = PresentationLetters()
        let narrow = letters.paragraph("Escolha de transportadora", size: 80, weight: .bold, box: CGSize(width: 300, height: 400))
        #expect(narrow.fits && narrow.size < 80 && narrow.width <= 300.5 && narrow.words.map(\.text) == ["Escolha", "de", "transportadora"])
        let marked = letters.paragraph("Depois, sobram R$ 9.261 em 6 meses.", mark: "R$ 9.261", size: 40, weight: .bold, box: CGSize(width: 2_000, height: 400))
        #expect(marked.marks.count == 1 && marked.words.contains { $0.text == "R$\u{00A0}9.261" }, "a value keeps its unit beside it")
        #expect(PresentationTheme.mark(in: "Responder até 22 de dezembro.", among: []) == "22 de dezembro")
        #expect(PresentationTheme.mark(in: "Nada aqui.", among: ["3 dias"]) == "")
    }

    @Test("Reading choices are kept, and stop at their limits")
    func preferencesPersist() {
        let defaults = UserDefaults(suiteName: "presentation-tests-\(UUID().uuidString)")!
        let first = PresentationPreferences(defaults: defaults)
        #expect(first.isDefault)
        for _ in 0..<30 { first.stepText(1) }
        first.spacing = .widest; first.face = .serif; first.colors = .calm; first.motion = .still; first.advances = true
        let second = PresentationPreferences(defaults: defaults)
        #expect(second.text == 2 && second.spacing == .widest && second.face == .serif && second.colors == .calm && second.motion == .still && second.advances)
        second.reset()
        #expect(PresentationPreferences(defaults: defaults).isDefault)
        #expect(second.style(global: 1.44).text == 1.44, "the size chosen for the whole Veto still counts")
    }

    @Test("Every ink keeps 4.5:1 in every color choice")
    func contrast() {
        for colors in PresentationPreferences.Colors.allCases {
            let palette = colors.palette
            func check(_ ink: MiniBoxTheme.SRGB, _ surface: MiniBoxTheme.SRGB, _ what: String) {
                #expect(Self.ratio(ink, surface) >= 4.5, "\(colors) \(what): \(ink.hex) on \(surface.hex) is \(Self.ratio(ink, surface))")
            }
            for surface in palette.windows + palette.worlds + [palette.cover, palette.desk, palette.wheel, palette.machine] {
                check(surface.ink, surface.fill, "ink"); check(surface.onLite, surface.lite, "on the light shape"); check(surface.onInk, surface.ink, "on an ink shape")
            }
            for (world, ground) in zip(palette.worlds, palette.grounds) { check(world.ink, ground, "ground") }
            check(palette.machine.ink, palette.floor, "floor")
            check(palette.now, palette.wheel.fill, "now")
            for surface in [palette.paper, palette.raised] { check(palette.paperInk, surface, "paper") }
        }
    }

    private static func ratio(_ a: MiniBoxTheme.SRGB, _ b: MiniBoxTheme.SRGB) -> Double {
        let pair = [a.relativeLuminance, b.relativeLuminance].sorted()
        return (pair[1] + 0.05) / (pair[0] + 0.05)
    }

    nonisolated static let screens = [CGSize(width: 1512, height: 982), CGSize(width: 2560, height: 1080), CGSize(width: 1080, height: 1920)]

    @Test("Nothing overlaps or leaves the display, at any size and spacing", arguments: screens)
    func layouts(_ screen: CGSize) async {
        let model = await Self.model()
        for text in stride(from: CGFloat(0.8), through: 2.6, by: 0.3) {
            for spacing in PresentationPreferences.Spacing.allCases {
                let style = PresentationStyle(text: text, spacing: spacing.factor), layout = PresentationLayout(size: screen, style: style)
                let what = "\(Int(screen.width)) × \(text) \(spacing)", display = CGRect(origin: .zero, size: screen)
                func apart(_ frames: [CGRect], _ name: String) {
                    for (index, frame) in frames.enumerated() {
                        #expect(display.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(what) \(name) leaves the display")
                        #expect(!frames.dropFirst(index + 1).contains { $0.insetBy(dx: 1, dy: 1).intersects(frame) }, "\(what) \(name) overlap")
                    }
                }
                for count in 1...7 {
                    let tiles = layout.tiles(count)
                    #expect(tiles.count == count)
                    apart(tiles + [layout.bar], "\(count) windows")
                    #expect(tiles.allSatisfy { $0.height >= 70 * layout.u && $0.width >= 180 * layout.u }, "\(what) \(count) windows")
                }
                for open in [false, true] {
                    if open { model.open(0) } else { model.handle(.shallower); model.handle(.shallower) }
                    let controls = PresentationStageView.controls(model, layout, style)
                    #expect(controls.buttons[.go] != nil && (controls.buttons[.source] != nil) == open, "\(what)")
                    apart([layout.close] + Array(controls.buttons.values) + controls.others, "controls")
                }
                for options in [0, 2, 3] {
                    for write in [nil, 260 * layout.u * layout.control] as [CGFloat?] {
                        let closing = layout.closing(options: options, copy: 200 * layout.u * layout.control, write: write)
                        apart([closing.words] + closing.options + [closing.sheet, layout.strip], "\(options) ways to answer")
                        apart([closing.text, closing.copy] + (closing.write.map { [$0] } ?? []), "the words and their buttons")
                        #expect(closing.words.height > 170 * layout.u && closing.text.height > 150 * layout.u, "\(what) \(options) words \(closing.words.height / layout.u) text \(closing.text.height / layout.u)")
                        #expect(([closing.text, closing.copy] + (closing.write.map { [$0] } ?? [])).allSatisfy { closing.sheet.contains($0) }, "\(what)")
                    }
                }
                for template in [PresentationTemplate.sentence, .machine] {
                    #expect(!layout.caption(template).insetBy(dx: 1, dy: 1).intersects(layout.close), "\(what) the sentence is under the close button")
                }
            }
        }
    }

    @Test("A sentence keeps its place and its size through a whole subject, forward and back", arguments: screens)
    func stillText(_ screen: CGSize) async {
        let model = await Self.model(), engine = PresentationEngine()
        for text in [1, 2] as [CGFloat] {
            let style = PresentationStyle(text: text)
            for theme in model.deck.themes where [.sentence, .machine].contains(model.template(for: theme)) {
                var places: Set<String> = []
                let count = model.beats(of: theme).count
                for beat in Array(0..<count) + (0..<count).reversed() {
                    model.open(theme.id, beat: beat)
                    let shown = model.screen(others: [])
                    for _ in 0..<20 {
                        engine.show(shown, style: style)
                        engine.step(1 / 60, size: screen)
                        Self.draw(engine, screen)
                        if let drawn = engine.drawnCaption { places.insert("\(drawn.at) \(drawn.size)") }
                    }
                }
                #expect(places.count == 1, "\(theme.title) moved: \(places)")
            }
        }
    }

    /// Runs the real drawing code without a window.
    static func draw(_ engine: PresentationEngine, _ size: CGSize) {
        let renderer = ImageRenderer(content: Canvas { context, _ in engine.draw(in: context) }.frame(width: size.width, height: size.height))
        renderer.scale = 0.1
        _ = renderer.cgImage
    }

    /// Invented text and an invented chart, through the real private model.
    @Test("The private model fills the stage", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PRESENTATION_LIVE"] != nil))
    func live() async throws {
        let chart = try Self.chart()
        for source in [Self.source(), Self.source(image: chart), PresentationSource(kind: .clipboard, name: "imagem", text: "", image: chart)] {
            let start = ContinuousClock.now, first = Counter()
            let deck = try await PresentationPlanner().plan(source) { partial in
                let elapsed = ContinuousClock.now - start
                Task { if !partial.themes.isEmpty, await first.count == 0 { await first.add(); print("LIVE first theme", elapsed) } }
            }
            print("LIVE done", ContinuousClock.now - start, deck.essence, "|", deck.image?.kind ?? "-", "|",
                  deck.themes.map { "\($0.title) [\($0.nature) \($0.items.count) itens, \($0.rows.count) linhas] \($0.lines) " + $0.beats($0.works(.worlds) ? .worlds : $0.works(.wheel) ? .wheel : .sentence).map(\.text).joined(separator: " / ") })
            #expect(!deck.themes.isEmpty && !deck.essence.isEmpty)
            if source.image != nil { #expect(deck.image != nil && deck.themes.contains { $0.nature == .imagem }) }
        }
    }

    @Test("A photo of a display: the window under the pointer is the subject", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PRESENTATION_LIVE"] != nil))
    func liveScreen() async throws {
        let chart = try #require(NSImage(data: try Self.chart()))
        let image = NSImage(size: NSSize(width: 2400, height: 1200), flipped: false) { rect in
            NSColor.darkGray.setFill(); rect.fill()
            NSColor.white.setFill(); NSRect(x: 40, y: 60, width: 1100, height: 1060).fill(); NSRect(x: 1180, y: 60, width: 1180, height: 1060).fill()
            chart.draw(in: NSRect(x: 1230, y: 200, width: 1080, height: 672))
            for (row, text) in ["Grupo do condomínio", "Marta: a reunião mudou para quinta, 19h", "Joel: o portão novo chega dia 14", "Marta: alguém leva o café?"].enumerated() {
                (text as NSString).draw(at: NSPoint(x: 90, y: 1000 - row * 90), withAttributes: [.font: NSFont.systemFont(ofSize: 34), .foregroundColor: NSColor.black])
            }
            ("Arquivo  Editar  Janela  Ajuda" as NSString).draw(at: NSPoint(x: 40, y: 1150), withAttributes: [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor.white])
            return true
        }
        let pixels = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        func window(_ app: String, _ x: CGFloat, _ width: CGFloat) -> MiniBoxTextBridge.ScreenWindow {
            .init(app: app, frame: CGRect(x: x / 2400, y: 0.05, width: width / 2400, height: 0.8834))
        }
        for x in [0.75, 0.2] {
            let windows = [window("Mensagens", 40, 1100), window("Planilha", 1180, 1180)], pointer = CGPoint(x: x, y: 0.5)
            let read = MiniBoxTextBridge.screenText(MiniBoxTextBridge.readPieces(in: pixels), windows: windows, pointer: pointer)
            let data = try #require(NSBitmapImageRep(cgImage: MiniBoxTextBridge.subjectPhoto(pixels, windows: windows, pointer: pointer)).representation(using: .png, properties: [:]))
            #expect(!read.text.contains("Arquivo") && read.app == (x > 0.5 ? "Planilha" : "Mensagens"))
            let source = PresentationSource(kind: .screen, name: read.app, text: read.text, image: data), start = ContinuousClock.now
            let deck = try await PresentationPlanner().plan(source) { _ in }
            print("LIVE screen", read.app, ContinuousClock.now - start, "|", deck.essence, "|", deck.image?.kind ?? "-", "|", deck.themes.map { "\($0.title) [\($0.nature)]" })
            #expect((deck.themes.first?.nature == .imagem) == (x > 0.5))
            let said = deck.essence + deck.themes.map { $0.title + $0.line }.joined()
            #expect(!said.localizedStandardContains(x > 0.5 ? "reunião" : "oficina"), "the other window is other work: \(said)")
        }
    }

    // MARK: Pictures for review

    static func chart() throws -> Data {
        let image = NSImage(size: NSSize(width: 900, height: 560), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            func draw(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat) {
                (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black])
            }
            draw("Entregas por oficina em novembro", 40, 500, 30)
            for (index, bar) in [("Norte", 120), ("Sul", 310), ("Leste", 190), ("Oeste", 75)].enumerated() {
                let x = CGFloat(80 + index * 200)
                NSColor.systemBlue.setFill()
                NSRect(x: x, y: 80, width: 120, height: CGFloat(bar.1) * 1.25).fill()
                draw(bar.0, x + 22, 36, 26)
                draw("\(bar.1)", x + 34, 88 + CGFloat(bar.1) * 1.25, 26)
            }
            return true
        }
        let tiff = try #require(image.tiffRepresentation), bitmap = try #require(NSBitmapImageRep(data: tiff))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    /// Lays out the real view offscreen. No window is ordered and no focus is taken.
    @Test("Renders the stage", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PRESENTATION_RENDERS"] != nil))
    func renders() async throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_PRESENTATION_RENDERS"]!)
        let only = ProcessInfo.processInfo.environment["MINIBOX_PRESENTATION_ONLY"]?.split(separator: ",").map(String.init)
        func shoot(_ name: String, _ model: PresentationStageModel, _ size: CGSize = Self.screens[0], seconds: Double = 4, from engine: PresentationEngine = PresentationEngine()) async throws {
            if let only, !only.contains(where: name.hasPrefix) { return }
            let style = model.preferences.style(global: 1), layout = PresentationLayout(size: size, style: style)
            for _ in 0..<Int(seconds * 60) {
                engine.show(model.screen(others: PresentationStageView.controls(model, layout, style).others), style: style)
                engine.step(1 / 60, size: size)
            }
            let host = NSHostingView(rootView: PresentationStageView(model: model, engine: engine).frame(width: size.width, height: size.height))
            host.sizingOptions = []
            let bounds = NSRect(origin: .zero, size: size)
            let window = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.contentView = host
            host.frame = bounds
            host.layoutSubtreeIfNeeded()
            // The page of the source scrolls to its passage in two steps.
            try await Task.sleep(for: .milliseconds(name.hasSuffix("-3") || name.hasSuffix("-4") ? 400 : 80))
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: bounds))
            host.cacheDisplay(in: bounds, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
        }
        let model = await Self.model(source: Self.source(image: try Self.chart()))
        func tour(_ name: String, _ model: PresentationStageModel, _ size: CGSize = Self.screens[0], every: Bool = true) async throws {
            model.handle(.shallower); model.handle(.shallower); model.handle(.shallower)
            try await shoot("\(name)-0", model, size)
            model.handle(.next)
            try await shoot("\(name)-1", model, size)
            for (index, theme) in model.deck.themes.enumerated() {
                for beat in model.beats(of: theme).indices where every || beat == model.beats(of: theme).count / 2 {
                    model.open(theme.id, beat: beat)
                    try await shoot("\(name)-2\(index + 1)\(beat)", model, size)
                }
            }
            model.open(model.deck.themes[1].id, beat: 1); model.handle(.deeper)
            try await shoot("\(name)-3", model, size)
            model.open(model.deck.themes[0].id, beat: 1); model.handle(.deeper)
            try await shoot("\(name)-4", model, size)
        }
        try await tour("a", model)
        try await tour("w", model, Self.screens[1], every: false)
        try await tour("t", model, Self.screens[2], every: false)
        for (name, change) in [
            ("grande", { model.preferences.text = 2 }), ("pequena", { model.preferences.text = 0.8; model.preferences.spacing = .widest; model.preferences.face = .serif }),
            ("contraste", { model.preferences.colors = .contrast; model.preferences.text = 1.4 }), ("escuras", { model.preferences.colors = .dark }), ("calmas", { model.preferences.colors = .calm; model.preferences.face = .rounded }),
        ] as [(String, () -> Void)] {
            model.preferences.reset()
            change()
            try await tour(name, model, every: false)
        }
        model.preferences.reset()
        let tasks = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in Self.tasks }, preferences: Self.preferences())
        tasks.present(Self.source())
        await tasks.work?.value
        try await shoot("j-0", tasks)
        tasks.handle(.next)
        try await shoot("j-1", tasks)
        for template in ["r", "n", "p"] {
            for beat in 0..<4 { tasks.open(0, beat: beat); try await shoot("j-\(template)\(beat)", tasks) }
            tasks.open(0, beat: 0)
            try await shoot("j-\(template)w", tasks, Self.screens[1])
            try await shoot("j-\(template)t", tasks, Self.screens[2])
            for (name, change) in [("g", { tasks.preferences.text = 2 }), ("c", { tasks.preferences.colors = .contrast }), ("d", { tasks.preferences.colors = .dark })] as [(String, () -> Void)] {
                change()
                try await shoot("j-\(template)\(name)", tasks)
                tasks.preferences.reset()
            }
            let moving = PresentationEngine()
            try await shoot("j-\(template)-a", tasks, from: moving)
            tasks.open(0, beat: 1)
            for step in 1...6 { try await shoot("j-\(template)-b\(step)", tasks, seconds: 0.2, from: moving) }
            tasks.another()
        }
        tasks.another()
        tasks.open(0); tasks.handle(.deeper)
        try await shoot("j-x", tasks)
        let last = await Self.answered()
        last.target = "Mail"
        last.open(0)
        try await shoot("e-antes", last)
        last.copy()
        try await shoot("e-0", last)
        last.choose(1)
        try await shoot("e-1", last)
        last.choose(0)
        try await shoot("e-w", last, Self.screens[1])
        try await shoot("e-t", last, Self.screens[2])
        for (name, change) in [("g", { last.preferences.text = 2 }), ("c", { last.preferences.colors = .contrast }), ("d", { last.preferences.colors = .dark }), ("k", { last.preferences.colors = .calm })] as [(String, () -> Void)] {
            change()
            try await shoot("e-\(name)", last)
            if name == "g" { try await shoot("e-gt", last, Self.screens[2]) }
            last.preferences.reset()
        }
        let noReply = await Self.answered("FAZER: Responda à Rota Verde e feche o mês.\nPORQUE: O frete atual é mais caro, e o fim do mês depende das notas.\nPARA:\n")
        noReply.finish()
        try await shoot("e-lista", noReply)
        let slow = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in Self.tasks }, writer: PresentationWriter(complete: { _, _, _, _ in
            try await Task.sleep(for: .seconds(30)); return ""
        }), preferences: Self.preferences())
        slow.present(Self.source())
        await slow.work?.value
        slow.finish()
        try await shoot("e-escrevendo", slow)
        slow.clear()
        model.handle(.settings)
        try await shoot("p-leitura", model)
        model.panel = .library
        try await shoot("p-biblioteca", model)
        try await shoot("p-biblioteca-alta", model, Self.screens[2])
        model.panel = nil
        // The moments between two places.
        model.handle(.shallower); model.handle(.shallower); model.handle(.shallower)
        let moving = PresentationEngine()
        if only == nil || only!.contains("m") {
            try await shoot("m-0", model, seconds: 2, from: moving)
            model.handle(.next)
            for step in 1...3 { try await shoot("m-1\(step)", model, seconds: 0.12, from: moving) }
            try await shoot("m-19", model, seconds: 2, from: moving)
            model.handle(.pick(2))
            for step in 1...4 { try await shoot("m-2\(step)", model, seconds: 0.14, from: moving) }
            model.open(model.deck.themes[0].id)
            try await shoot("m-3", model, seconds: 2, from: moving)
            model.handle(.next)
            for step in 1...3 { try await shoot("m-3\(step)", model, seconds: 0.12, from: moving) }
        }
        // Every drawing of the sentence template.
        let kinds: [(String, String)] = [
            ("decisao", #"{"titulo":"Três saídas","frase":"O muro pede uma escolha.","natureza":"decisao","itens":[{"rotulo":"Consertar","valor":"$140,000","fala":"Consertar custa $140,000."},{"rotulo":"Reconstruir","valor":"$1.2 milhão","fala":"Reconstruir traz uma sala nova."},{"rotulo":"Mudar de prédio","valor":"Grátis","fala":"Mudar é grátis, mas fica longe."}],"linhas":[1]}"#),
            ("conceito", #"{"titulo":"A ideia","frase":"Uma biblioteca é uma sala antes de ser uma coleção.","natureza":"conceito","itens":[{"rotulo":"Quente","fala":"As pessoas vêm porque é quente."},{"rotulo":"Silenciosa","fala":"Ela também é silenciosa."},{"rotulo":"De graça","fala":"E não custa nada entrar."}],"linhas":[1]}"#),
            ("lista", #"{"titulo":"O que não deu certo","frase":"Duas tentativas fecharam.","natureza":"lista","itens":[{"rotulo":"Café dentro do prédio","fala":"O café perdeu dinheiro por três anos."},{"rotulo":"Aplicativo de celular","fala":"O aplicativo quase não foi usado."},{"rotulo":"Horário da manhã","valor":"2 visitas","fala":"De manhã quase ninguém vinha."}],"linhas":[1]}"#),
            ("numeros", #"{"titulo":"Hoje","frase":"","natureza":"numeros","itens":[{"rotulo":"Horas por semana","valor":"62 horas","fala":"Ela abre 62 horas por semana."},{"rotulo":"Funcionários","valor":"11","fala":"Tem 11 funcionários."},{"rotulo":"Voluntários","valor":"85","fala":"E 85 voluntários."}],"linhas":[1]}"#),
            ("tempo", #"{"titulo":"A história","frase":"","natureza":"tempo","itens":[{"rotulo":"Quase fechou","valor":"1998","fala":"A cidade quase fechou a biblioteca."},{"rotulo":"Lanternas","valor":"março de 2001","fala":"Voluntários abriram à noite com lanternas."},{"rotulo":"Telhado","valor":"junho de 2009","fala":"Uma doação pagou o telhado novo."},{"rotulo":"Um milhão","valor":"2016","fala":"Saiu o item número um milhão."}],"acao":"","linhas":[1]}"#),
            ("passos", #"{"titulo":"Votar","frase":"Cinco passos até o voto.","natureza":"passos","itens":[{"rotulo":"Cadastro","fala":"Cadastre-se na recepção."},{"rotulo":"Resumo","fala":"Leia o resumo de uma página."},{"rotulo":"Comparar","fala":"Compare as três opções."},{"rotulo":"Conversar","fala":"Converse com os vizinhos."},{"rotulo":"Voto","fala":"Vote pela internet ou no papel."}],"linhas":[1]}"#),
        ]
        let other = await Self.model("{\"essencia\":\"A biblioteca precisa de uma decisão antes de maio.\",\"temas\":[" + kinds.map(\.1).joined(separator: ",") + "]}",
                                     source: PresentationSource(kind: .selection, name: "Safari", text: Self.english + " 1.2 milhão três cinco duas 2 visitas um"))
        try await tour("k", other)
        other.preferences.toggle(.wheel, in: .tempo); other.preferences.toggle(.machine, in: .passos)
        try await tour("s", other, every: false)
        let failed = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in
            try await Task.sleep(for: .seconds(3))
            throw MiniBoxAIRunnerError.serverUnreachable("x")
        }, preferences: Self.preferences())
        failed.showEmpty()
        try await shoot("y-vazio", failed)
        failed.present(Self.source())
        try await shoot("y-lendo", failed, seconds: 1.4)
        await failed.work?.value
        try await shoot("y-falha", failed)
        failed.handle(.next)
        try await shoot("y-falha-1", failed)
        failed.open(failed.deck.themes[0].id)
        try await shoot("y-falha-2", failed)
        guard ProcessInfo.processInfo.environment["MINIBOX_PRESENTATION_LIVE"] != nil else { return }
        for (name, source) in [("z", PresentationSource(kind: .selection, name: "Safari", text: Self.english)), ("v", Self.source()), ("u", PresentationSource(kind: .selection, name: "Mail", text: Self.request))] {
            let live = PresentationStageModel(writer: PresentationWriter(reader: "Ana Souza"), preferences: Self.preferences())
            live.present(source)
            await live.work?.value
            await live.writerWork?.value
            #expect(live.status == .ready)
            try await tour(name, live)
            print("LIVE answer", name, String(describing: live.answer))
            live.finish()
            try await shoot("\(name)-9", live)
        }
    }
}
