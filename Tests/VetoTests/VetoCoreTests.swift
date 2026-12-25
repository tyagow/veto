import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation

/// The first page of a reading: what matters is on it, whole, before any press.
@MainActor struct VetoCoreTests {
    static let report = """
    {"essencia":"A sincronização ficou rápida, mas ainda está desligada para todos.",
    "pontos":["Duas pessoas editando a mesma nota: só a última edição fica.","Ninguém testou em um celular de verdade, nem sem internet.","A espera caiu de 5 s para 0,3 s."],
    "voce":"Decida: guardar as duas versões da nota ou só a última.",
    "temas":[{"titulo":"Decida o que fazer com conflitos","frase":"Hoje só a última edição fica.","natureza":"decisao","linhas":[11]},{"titulo":"Ative para 5% dos usuários","frase":"A novidade está desligada.","natureza":"tarefa","linhas":[13]}]}
    """

    private func model(_ raw: String = report, _ text: String = VetoSampleTexts.report, defaults: UserDefaults) async -> PresentationStageModel {
        let preferences = PresentationPreferences(defaults: defaults)
        preferences.form = .folha
        preferences.motion = .still
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in raw }, preferences: preferences)
        model.present(.init(kind: .window, name: "Claude", text: text))
        await model.work?.value
        return model
    }

    private func press(_ model: PresentationStageModel, _ code: UInt16, _ text: String = "", _ held: NSEvent.ModifierFlags = []) -> Bool {
        model.takeReadingKey(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: held, timestamp: 0, windowNumber: 0, context: nil,
                                              characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
    }

    private func scratch() -> (UserDefaults, String) { let name = UUID().uuidString; return (UserDefaults(suiteName: name)!, name) }

    /// Another reading takes the place of this one: the subjects get fewer under a page that is still on the display.
    @Test func thePageStaysWhileItsSubjectsGetFewer() async throws {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        func theme(_ title: String) -> String { #"{"titulo":"\#(title)","frase":"A equipe decide hoje.","natureza":"tarefa","itens":[{"forma":"lista","rotulo":"A equipe","fala":"A equipe decide hoje.","linha":1}],"linhas":[1]}"# }
        let raw = #"{"essencia":"A equipe decide hoje.","pontos":["Hoje: a equipe decide"],"voce":"","temas":[\#(["Escolha a loja", "Chame o pintor", "Compre a tinta"].map(theme).joined(separator: ","))]}"#
        let model = await model(raw, "A equipe decide hoje. Escolha a loja, chame o pintor e compre a tinta.", defaults: defaults)
        #expect(model.isAtCore && model.details.count == 3)
        let host = NSHostingView(rootView: VetoReadSheet(model: model).frame(width: 1512, height: 948))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1512, height: 948), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for change in [{ model.present(.init(kind: .window, name: "Claude", text: "A equipe decide hoje. É outro texto.")) }, { model.clear() }] as [@MainActor () -> Void] {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
            change()
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(model.details.isEmpty)
        window.contentView = nil
    }

    @Test func eachSentenceComesWhenItIsWhole() {
        let raw = #"{"essencia":"Pronto.","pontos":["Um \"bom\" fato.","Outro fa"#
        #expect(PresentationDeck.parse(raw).core == ["Um \"bom\" fato."])
        #expect(PresentationDeck.parse(#"{"essencia":"Pronto.","pontos":["#).core == nil)
        let whole = PresentationDeck.parse(Self.report)
        #expect(whole.core?.count == 3 && whole.ask?.hasPrefix("Decida") == true && whole.themes.count == 2)
        #expect(PresentationDeck.parse(#"{"essencia":"Pronto.","pontos":[],"voce":"","temas":[]}"#).core == nil)
    }

    @Test func inventedNumbersAndRepetitionsDoNotStay() {
        let source = PresentationSource(kind: .window, name: "", text: "A obra custa R$ 900 e começa na segunda-feira. O pintor pediu a chave do portão.")
        let deck = PresentationDeck(essence: "A obra começa na segunda-feira.", core: ["A obra custa R$ 900.", "A obra custa R$ 700.", "Na segunda-feira começa a obra."],
                                    ask: "Entregue a chave do portão ao pintor.").grounded(in: source)
        #expect(deck.core == ["A obra custa R$ 900."] && deck.ask != nil)
        #expect(!PresentationDeck.repeats("A equipe não testou o aplicativo no celular", "A equipe testou o aplicativo no celular"))
        let old = PresentationDeck(essence: "Oi", themes: []).grounded(in: source)
        #expect(old.core == nil)
    }

    @Test func eachFactHasSomethingToCatchTheEye() {
        func cut(_ point: String) -> String { PresentationDeck.highlight(point).map { $0.head + " | " + $0.rest } ?? "-" }
        #expect(cut("96 clientes: cobrados sem receber o pedido.") == "96 clientes | cobrados sem receber o pedido")
        #expect(cut("Correção pronta e testada, mas sem publicar: falhas continuam agora") == "Correção pronta e testada | mas sem publicar: falhas continuam agora")
        #expect(cut("$18.220 em 143 pedidos falharam hoje entre 09:12 e 13:40") == "$18.220 | em 143 pedidos falharam hoje entre 09:12 e 13:40")
        #expect(cut("60% dos alunos desistem ali") == "60% | dos alunos desistem ali")
        #expect(cut("O backup falha toda noite") == "-" && cut("Às 09:12 tudo parou") == "-")
    }

    @Test func aDifferenceTakesNoSideThatTheTextDoesNot() {
        let point = "R$ 550: diferença mensal a favor da compra, sem IPTU e manutenção"
        func core(_ text: String) -> [String]? { PresentationDeck(essence: "Espere até julho.", core: [point]).grounded(in: PresentationSource(kind: .window, name: "", text: text)).core }
        #expect(core("A diferença mensal cai para R$ 550, sem IPTU e manutenção.") == ["R$ 550: diferença mensal, sem IPTU e manutenção"])
        #expect(core("A diferença mensal é de R$ 550 a favor da compra, sem IPTU e manutenção.") == [point])
    }

    @Test func aHeadlineIsNotAParagraph() {
        #expect(PresentationDeck.headline("A busca nova foi aceita: funções com erro indireto agora podem ser usadas, e quando o tipo é simples o erro vira direto") == "A busca nova foi aceita")
        for whole in ["Feche com a Papelix: chega antes do estoque acabar e tem menos defeitos", "Atenção: a sincronização ficou rápida para quem usa o celular em casa, mas ainda está desligada para todos os clientes"] {
            #expect(PresentationDeck.headline(whole) == whole)
        }
    }

    @Test func anAIThatAsksForAccessGetsItAndInPortuguese() {
        func reply(_ text: String) -> PresentationAnswer? {
            var deck = PresentationDeck(essence: "O backup falha.", themes: [])
            deck.reply = PresentationAnswer(["para": "IA", "caminhos": [["nome": "Dar acesso", "texto": text]]])
            return deck.grounded(in: PresentationSource(kind: .window, name: "", text: "O backup falha. I can fix it right away if you give me write access to the bucket.")).reply
        }
        #expect(reply("Pode publicar hoje. Me dá acesso de escrita ao bucket para eu corrigir o backup.")?.replies.first?.text == "Pode publicar hoje. Vou te dar acesso de escrita ao bucket para você corrigir o backup.")
        #expect(reply("Publish the calendar fix tonight. Give me write access to the bucket so I can fix it.") == nil)
    }

    @Test func theLastLineNeverHoldsALonelyWord() {
        let text = "A compra dá 40% mais área e permitiria devolver o depósito de R$ 2.100"
        #expect(VetoCoreView.settled(text, whole: ["40%", "R$ 2.100"]).hasSuffix("o depósito\u{A0}de\u{A0}R$\u{A0}2.100"))
        #expect(VetoCoreView.settled("A entrada de R$ 310 mil consumiria quase toda a reserva", whole: ["R$ 310 mil"]).contains("R$\u{A0}310\u{A0}mil "))
        #expect(VetoCoreView.settled("Feche com a Papelix") == "Feche com a Papelix")
    }

    @Test func foreignNumbersAreWrittenInPortuguese() {
        let source = "The studio is $5,400 per month for 8.4 million plays. The bulb is $3.10. We run 7.10 since 2,024 days, p95 is 41.5 ms."
        #expect(PresentationNumber.inPortuguese("O estúdio custa $5,400 por 8.4 milhões de execuções, a lâmpada $3.10, na versão 7.10", from: source)
                == "O estúdio custa $5.400 por 8,4 milhões de execuções, a lâmpada $3,10, na versão 7.10")
        #expect(PresentationNumber.inPortuguese("Sobe para 0,375 e R$ 1,250", from: source) == "Sobe para 0,375 e R$ 1,250")
    }

    @Test func whatIsAskedHasItsOwnPlace() {
        let raw = #"{"essencia":"A correção está pronta, mas não publicada.","pontos":["96 clientes foram cobrados sem receber.","A IA pergunta se pode publicar a correção agora."],"voce":"","temas":[{"titulo":"Publicar","linhas":[1]}]}"#
        let deck = PresentationDeck.parse(raw).grounded(in: .init(kind: .window, name: "", text: "A correção está pronta e não publicada. 96 clientes foram cobrados sem receber. Posso publicar a correção agora?"))
        #expect(deck.core == ["96 clientes foram cobrados sem receber."] && deck.ask == "A IA pergunta se pode publicar a correção agora.")
    }

    @Test func aTableSaysEachThingOnce() {
        var theme = PresentationTheme(id: 0, title: "Escolha", nature: .comparacao,
                                      items: [.init(label: "Opção A – servidor próprio", value: "US$ 40/mês"), .init(label: "Opção B – gerenciado", value: "US$ 115/mês")])
        theme.rows = [.init(label: "Critério", values: ["Opção A", "Opção B"]), .init(label: "Custo", values: ["US$ 40", "US$ 115"]), .init(label: "Backup", values: ["Manual", "não diz"])]
        theme.tidyTable()
        #expect(theme.rows.map(\.label) == ["Custo", "Backup"] && theme.rows[0].values == ["US$ 40/mês", "US$ 115/mês"])
        #expect(["preço vale até 23/12", "npm 11", "até amanhã", "iOS 17"].map(PresentationDeck.opened) == ["Preço vale até 23/12", "npm 11", "Até amanhã", "iOS 17"])
        #expect(VetoCoreView.settled("plano vence em 9 de janeiro").hasSuffix("9\u{A0}de\u{A0}janeiro"))
    }

    @Test func aLongPointIsReadInBreaths() {
        let turn = PresentationDeck.breaths("A diferença mensal entre comprar e alugar cai para R$ 550, mas IPTU, seguro e manutenção somam até R$ 1.400 por mês e ainda não foram confirmados.")
        #expect(turn == "A diferença mensal entre comprar e alugar cai para R$ 550. Mas IPTU, seguro e manutenção somam até R$ 1.400 por mês e ainda não foram confirmados.")
        let after = PresentationDeck.breaths("A entrada de R$ 310 mil consumiria quase toda a reserva de R$ 340 mil, deixando pouca margem para imprevistos como atraso de fornecedor")
        #expect(after == "A entrada de R$ 310 mil consumiria quase toda a reserva de R$ 340 mil")
        let two = PresentationDeck.breaths("Marcar aula em feriado não funciona; 6 de 10 alunos desistem ali, e a correção já está pronta.")
        #expect(two == "Marcar aula em feriado não funciona. 6 de 10 alunos desistem ali, e a correção já está pronta.")
        #expect(PresentationDeck.breaths("A busca ficou rápida, mas ainda está desligada.") == "A busca ficou rápida, mas ainda está desligada.")
    }

    @Test func theSameOrderIsNotReadTwice() {
        #expect(PresentationDeck.asksTheSame("Aprove a Fase 1 e decida se assume os R$ 3.400 extras ou começa com 120 clientes", "Aprove a Fase 1 e responda se os R$ 3.400 extras são aceitáveis"))
        #expect(PresentationDeck.asksTheSame("Decida se assume os R$ 3.400 extras ou começa só com os 120 clientes de cartão", "Aprove a Fase 1, mas decida antes se assume os R$ 3.400 extras por mês"))
        #expect(!PresentationDeck.asksTheSame("Aprove o orçamento até sexta", "Aprove a Fase 1 da obra"))
        #expect(!PresentationDeck.asksTheSame("Confirme se pode ser nesta sexta", "Dá para trocar sem perder mensagens nesta sexta"))
    }

    @Test func aStrayEnglishWordBecomesPortuguese() {
        let source = PresentationSource(kind: .window, name: "", text: "O link público da agenda não expira. Qualquer pessoa pode trocar o número e abrir a agenda de outro cliente. O plano se chama Never Stop.")
        let deck = PresentationDeck(essence: "O link público não expira and anyone pode abrir a agenda.", core: ["O plano never stop continua, disse Anyone."]).grounded(in: source)
        #expect(deck.essence == "O link público não expira e qualquer pessoa pode abrir a agenda." && deck.core == ["O plano never stop continua, disse Anyone."])
        let review = PresentationSource(kind: .screen, name: "Janela", text: VetoSampleTexts.review)
        let point = PresentationDeck(essence: "Corrija os dois problemas críticos.", core: ["O link de agenda pública não expira e anyone pode trocar o número e ver outra agenda"]).grounded(in: review)
        #expect(point.core?.first?.contains("e qualquer pessoa pode trocar") == true)
        let english = PresentationSource(kind: .window, name: "", text: "The public link never expires, so anyone can open the calendar of another client today.")
        #expect(PresentationDeck(essence: "The link is open and anyone can use it.").grounded(in: english).essence == "The link is open and anyone can use it.")
    }

    @Test func theCoreNeedsNoActionAndDetailsAreOneStepAway() async {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = await model(defaults: defaults)
        // Said in simple words that the report does not use, and still there.
        #expect(model.deck.core?.count == 3 && model.coreText.contains("celular de verdade"))
        #expect(model.isAtCore && model.readingPage == "core" && !model.showsProof)
        var copied = "", closed = false
        model.onCopy = { copied = $0 }
        model.onClose = { closed = true }
        #expect(press(model, 8, "c", .command) && copied == model.coreText && copied.contains("5 s para 0,3 s") && copied.hasSuffix("só a última."))
        #expect(press(model, 126) && model.isAtCore)
        #expect(press(model, 125) && !model.isAtCore && model.readSelection == nil && model.readingPage == "topics")
        #expect(press(model, 53) && model.isAtCore && !closed)
        #expect(press(model, 124) && !model.isAtCore)
        model.markReading(1)
        #expect(press(model, 53) && !model.isAtCore && press(model, 53) && model.isAtCore)
        #expect(press(model, 53) && closed)
    }

    @Test func theTradeWordsOfTheTextAreNamed() {
        let found = PresentationPlanner.trade(in: VetoSampleTexts.report)
        #expect(found.contains("sync_v2") && found.contains("RealtimeChannel.swift") && found.contains("flag") && found.contains("refatoração"))
        #expect(PresentationPlanner.trade(in: VetoScreen.mail).isEmpty)
    }

    @Test func aHeadlineThatDoesNotHoldGivesItsPlaceToTheFirstFact() {
        let source = PresentationSource(kind: .clipboard, name: "", text: "A obra custa R$ 900. O pintor pediu a chave do portão.")
        let deck = PresentationDeck(essence: "A obra custa R$ 777.", core: ["A obra custa R$ 900.", "O pintor quer a chave."]).grounded(in: source)
        #expect(deck.essence == "A obra custa R$ 900." && deck.core == ["O pintor quer a chave."])
    }

    @Test func theSmallPageGoesToTheListAndBack() async {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = await model(defaults: defaults)
        model.present(model.source!, style: .short)
        await model.work?.value
        #expect(model.compactReading && press(model, 124))
        await model.work?.value
        #expect(!model.compactReading && !model.isAtCore && model.hasCore && model.readingCount == 2)
        #expect(press(model, 53) && model.compactReading && model.hasCore)
    }

    @Test func theOnlySubjectOpensWithoutAListBeforeIt() async {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let one = Self.report.replacing(/,\{"titulo":"Ative.*?\}\]/, with: "]")
        let model = await model(one, defaults: defaults)
        #expect(model.readingCount == 1)
        model.openDetails()
        #expect(model.readSelection == 0 && model.readingBack == "Resumo")
        model.leaveReading()
        #expect(model.isAtCore && model.readSelection == nil)
    }

    @Test func theSummarySaysWhatItLeavesOut() async throws {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let more = Self.report.replacingOccurrences(of: #""linhas":[13]}"#, with: #""linhas":[13]},{"titulo":"Filtre a busca pública","frase":"Uma brecha chega por ela.","natureza":"tarefa","linhas":[5]}"#)
        let model = await model(more, defaults: defaults)
        #expect(model.untold.map { model.deck.themes[$0].title }.contains("Filtre a busca pública") && !model.untold.contains(0))
        // To go deeper is to scroll, and the page says so.
        #expect(Set(model.details).isSuperset(of: model.untold) && model.detailsNote == "Role para ver os detalhes")
        let window = VetoTestWindow(VetoReadSheet(model: model), screen: CGSize(width: 1512, height: 982), form: .cheia, scale: 1, dark: true, singleColumn: true)
        defer { window.window.contentView = nil }
        try window.photo("essencial-6-resto")
        model.markReading(2)
        #expect(model.currentTopic?.title == "Filtre a busca pública" && model.readingBack == "Resumo")
        model.leaveReading()
        #expect(model.isAtCore)
    }

    @Test func aReadingWithoutItOpensOnTheList() async {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = await model(VetoScreen.partial, VetoScreen.mail, defaults: defaults)
        #expect(!model.isAtCore && model.readingPage == "topics" && model.readingCount == 2)
    }

    @Test func pages() async throws {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        for (w, h, scale, dark) in [(1512, 982, 1.0, true), (1512, 982, 1.0, false), (1512, 982, 1.44, true), (2560, 1440, 1.0, true), (1080, 1920, 1.0, false)] {
            let model = await model(defaults: defaults), size = CGSize(width: w, height: h)
            let window = VetoTestWindow(VetoReadSheet(model: model), screen: size, form: .cheia, scale: scale, dark: dark, singleColumn: true)
            defer { window.window.contentView = nil }
            try window.photo("essencial-1")
            model.openDetails()
            try window.photo("essencial-2-mais")
            model.wantsOriginalBeside = true
            try window.photo("essencial-3-comparar")
            model.showsDetails = false
            model.openAsking()
            try window.photo("essencial-4-perguntar")
            let small = await self.model(defaults: defaults)
            small.changeDepth(.short)
            await small.work?.value
            #expect(small.compactReading && small.hasCore)
            let sheet = VetoTestWindow(VetoReadSheet(model: small), screen: size, form: .pequena, scale: scale, dark: dark)
            defer { sheet.window.contentView = nil }
            try sheet.photo("essencial-5-copia")
        }
    }
}
