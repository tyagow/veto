import SwiftUI
import AppKit
import Testing
@testable import MiniBoxPresentation
@testable import MiniBoxCore

@MainActor
struct VetoSheetAdoptionTests {
    @Test func once() {
        let name = UUID().uuidString, key = "minibox.veto.folha-ok"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let p = PresentationPreferences(defaults: defaults)
        p.form = .windows
        p.place = .window
        let opened = PresentationPreferences(defaults: defaults)
        opened.adoptSheetOnce()
        #expect(opened.form == .folha && defaults.bool(forKey: key))
        let stage = PresentationStageController(preferences: opened, history: nil)
        let work = CGRect(x: -1512, y: 83, width: 1512, height: 823)
        #expect(stage.readingFrame(in: work) == work && opened.place == .window)
        opened.form = .windows
        let next = PresentationPreferences(defaults: defaults)
        next.adoptSheetOnce()
        #expect(next.form == .windows && next.place == .window)
    }
}

extension VetoScreen {
    static let mail = """
    Oi! Juntei aqui o que falta para a gente decidir a Orbe.
    Passamos R$ 1.240.000 por mês no cartão. Hoje a taxa é de 2,9%, o que dá R$ 35.960. A proposta nova é de 2,3%, ou R$ 28.520. São R$ 7.440 a menos por mês, sem mudar nada do nosso lado.
    O Pátio cobra 2,1%, mas sair do contrato atual custa R$ 18.000, e a troca só compensa no 8º mês. Por mim, renove com a Orbe.
    O que me incomoda são as quedas. Foram 3 em novembro, a maior de 47 minutos, e estamos sem multa por queda. O contrato não prevê nada.
    Preciso da sua posição até sexta, 22 de janeiro. O Jurídico precisa de 2 dias para revisar, então não dá para deixar para a última hora.
    Beijo, Helena
    """
    static let partial = """
    {"essencia":"A Helena recomenda renovar com a Orbe.","temas":[
    {"titulo":"Renove com a Orbe","frase":"É o que a Helena recomenda. Sair custa R$ 18.000.","natureza":"decisao","quadro":[{"rotulo":"Opção","valores":["Orbe","Pátio"]},{"rotulo":"Taxa","valores":["2,3%","2,1%"]}],"linhas":[3]},
    {"titulo":"R$ 7.440 a menos por mês","frase":"A taxa cai de 2,9% para 2,3%. Nada muda do seu lado.","natureza":"numeros","itens":[{"rotulo":"Hoje, 2,9%","valor":"R$ 35.960"},{"rotulo":"Orbe, 2,3%","valor":"R$ 28.520"}],"linhas":[2]}]}
    """
    @MainActor func reading(defaults: UserDefaults) async throws -> PresentationStageModel {
        let preferences = PresentationPreferences(defaults: defaults)
        preferences.form = .folha
        preferences.motion = .still
        let (finish, gate) = AsyncStream<Void>.makeStream()
        let planner = PresentationPlanner { _, _, _, send in
            if self == .lerErro || self == .lerCarregando {
                send(Self.partial)
                for await _ in finish {}
            }
            if self == .lerCurta { return "" }
            throw MiniBoxAIRunnerError.serverUnreachable("local")
        }
        let model = PresentationStageModel(planner: planner, preferences: preferences)
        var source = PresentationSource(kind: .window, name: "O e-mail inteiro", text: Self.mail)
        var answer = PresentationAnswer()
        var deck = PresentationDeck()
        switch self {
        case .lerCarregando, .lerErro, .lerSemia, .lerCurta:
            if self == .lerCurta { source = .init(kind: .selection, name: "Recursos Humanos", text: "Segunda, 25 de janeiro, é feriado.") }
            model.present(source)
            if self == .lerCarregando || self == .lerErro {
                for _ in 0..<2000 where model.deck.themes.count < 2 { await Task.yield() }
                try #require(model.deck.themes.count == 2)
                if self == .lerCarregando { model.stop(); gate.finish(); return model }
            }
            gate.finish()
            await model.work?.value
            return model
        case .lerEmail:
            deck = PresentationDeck.parse(Self.partial)
            deck.themes += [
                .init(id: 3, title: "Sem multa por queda", line: "Foram 3 quedas em novembro. A maior durou 47 minutos.", nature: .lista, lines: [4]),
                .init(id: 4, title: "Até sexta, 22 de janeiro", line: "O Jurídico precisa de 2 dias antes disso.", nature: .tempo,
                      items: [.init(label: "Hoje", value: "19"), .init(label: "Jurídico", value: "20"), .init(label: "Responder", value: "22")], lines: [5])]
            answer = PresentationAnswer.parse("""
            PARA: Helena Prado
            PRAZO: Sexta, 22
            FAZER: Responda hoje e peça a multa
            PORQUE: O Jurídico precisa de 2 dias.
            ### Renovar
            Helena, vamos renovar com a Orbe se incluírem a multa por queda.
            """, isComplete: true).grounded(in: PresentationNumber.stated(in: Self.mail))
        case .lerConversa:
            source = .init(kind: .window, name: "Conversa sobre o login", text: "Bia: 312 pessoas sem entrar.\nCaio: Certificado vencido. Trocado às 14:51.\nDuda: E os clientes? Quem avisa?")
            deck = .init(essence: "Falta decidir quem avisa os clientes.", themes: [
                .init(id: 1, title: "Falta decidir quem avisa", line: "Duda perguntou e ninguém respondeu.", nature: .tarefa, items: [.init(label: "Clientes", who: "Duda")], lines: [3]),
                .init(id: 2, title: "Certificado vencido", line: "Trocado às 14:51.", nature: .causa, why: "312 pessoas sem entrar.", lines: [1, 2])])
            answer = .init(action: "Escolha um nome hoje", to: "Duda", replies: [.init(name: "Responder", text: "Vou avisar os clientes.")])
        case .lerPlanilha:
            source = .init(kind: .window, name: "Entregas de novembro", text: "Sul 310\nLeste 190\nNorte 120\nOeste 75")
            let items = zip(["Sul", "Leste", "Norte", "Oeste"], ["310", "190", "120", "75"]).map { PresentationItem(label: $0, value: $1) }
            deck = .init(essence: "O Sul fez mais entregas.", themes: [
                .init(id: 1, title: "Sul fez 310", line: "É a maior região.", nature: .comparacao, items: items, lines: [1, 2, 3, 4]),
                .init(id: 2, title: "Oeste fez 75", line: "É a menor região.", nature: .numeros, items: [items[3]], lines: [4])])
        case .lerRelatorio:
            source = .init(kind: .window, name: "Baterias para bicicletas", text: "One charge covers 80 km on flat ground.\nRange drops by 25% in the cold.\nAvoid fast charging.")
            deck = .init(essence: "Uma carga rende 80 km.", themes: [
                .init(id: 1, title: "Uma carga rende 80 km", line: "Em terreno plano.", nature: .conceito, lines: [1]),
                .init(id: 2, title: "No frio, rende 25% menos", line: "Temperatura e autonomia.", nature: .numeros, items: [.init(label: "Frio", value: "25%")], lines: [2]),
                .init(id: 3, title: "Evite a carga rápida", nature: .passos, items: [.init(label: "Carregar", context: "Devagar")], lines: [3])])
        case .lerFoto:
            let board = NSImage(size: .init(width: 600, height: 240), flipped: false) { rect in
                NSColor.white.setFill()
                rect.fill()
                ("Orbe → sexta\nOeste → rever a rota" as NSString).draw(at: .init(x: 36, y: 52), withAttributes: [.font: NSFont.systemFont(ofSize: 42), .foregroundColor: NSColor.black])
                return true
            }
            source = .init(kind: .window, name: "Quadro da reunião", text: "Orbe → sexta\nOeste → rever a rota", image: board.tiffRepresentation)
            deck = .init(essence: "Duas tarefas no quadro.", image: .init(kind: "foto", summary: "Quadro", readings: [.init(label: "Orbe", value: "sexta")]), themes: [
                .init(id: 1, title: "Orbe: responder até sexta", line: "Primeiro item do quadro.", nature: .imagem, lines: [1]),
                .init(id: 2, title: "Oeste: rever a rota", nature: .tarefa, lines: [2])])
        default: throw MiniBoxAIRunnerError.emptyResponse
        }
        model.present(source, saved: .init(source: source, deck: deck, answer: answer))
        return model
    }
}

@MainActor
struct VetoReadTests {
    @Test func summaryDetailsAndOriginal() async throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in VetoScreen.partial },
                                           preferences: PresentationPreferences(defaults: defaults))
        let stage = PresentationStageController(model: model)
        let area = CGRect(x: 0, y: 0, width: 1512, height: 823)
        let text = "# Contrato\n\n**Orbe**\n\n    Confirmar renovação"
        let source = PresentationSource(kind: .clipboard, name: "Clipboard", text: text)
        model.present(source)
        await model.work?.value
        let summary = model.readingID
        #expect(stage.readingFrame(in: area).height < area.height)
        model.readLayer = .original
        #expect(stage.readingFrame(in: area) == area && model.readingText == text)
        model.leaveReading()
        model.readingAction()
        await model.work?.value
        #expect(model.readingStyle == .standard && stage.readingFrame(in: area) == area)
        model.leaveReading()
        #expect(model.readingID == summary && model.compactReading && model.status == .ready)
    }

    /// Real additions of the local model, in invented texts. What the text says stays, with other words too.
    @Test func inventedReasonsAreCut() throws {
        let source = PresentationSource(kind: .window, name: "Mail", text: """
        Proposta de manutenção, segunda versão. O valor ficou em R$ 48.900. Se passar de 5 de janeiro, a equipe vai para outro cliente e só temos agenda de novo em março.
        Dois pontos precisam da sua decisão: se a pintura externa entra agora (mais R$ 6.400) e se a obra pode acontecer com o estoque dentro do galpão.
        """)
        let support = try #require(PresentationSupport(source))
        #expect(support.kept("Custa mais R$ 6.400, mas evita uma segunda mobilização da equipe.") == "Custa mais R$ 6.400.")
        #expect(support.kept("Decidir agora evita retrabalho e possível custo adicional de uma segunda visita.").isEmpty)
        for said in ["Depois dessa data a equipe vai para outro cliente, e a agenda só volta em março.", "Custa mais R$ 6.400.", "Reduzindo escopo, orçamento cai para R$ 48.900.", ""] {
            #expect(support.kept(said) == said)
        }
        #expect(PresentationSupport(.init(kind: .window, name: "Mail", text: "The total price is nine thousand and the team starts in January if you sign the contract.")) == nil)
        let deck = PresentationDeck.parse(#"{"essencia":"Decida a pintura","temas":[{"titulo":"Decida a pintura externa","frase":"Custa mais R$ 6.400, mas evita uma segunda mobilização da equipe.","natureza":"decisao","itens":[],"porque":"Decidir agora evita retrabalho e uma segunda visita.","linhas":[2]}]}"#).grounded(in: source)
        #expect(deck.themes.first?.line == "Custa mais R$ 6.400." && deck.themes.first?.why == "")
    }

    /// Inside a subject the main button acts on it. Going back is Esc and the link at the top.
    @Test func aSubjectOffersWhatToDo() async throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let mail = try await VetoScreen.lerEmail.reading(defaults: defaults)
        var replied = "", asked = ""
        mail.onReplyReading = { text, _ in replied = text }
        mail.onAskReading = { asked = $0.name }
        mail.markReading(0)
        #expect(mail.actionTitle.hasPrefix("Responder"))
        mail.readingAction()
        #expect(replied == mail.reply?.text && asked.isEmpty)
        mail.askReading()
        #expect(asked == mail.deck.themes[0].title + " · " + (mail.source?.name ?? ""))
        mail.leaveReading()
        #expect(mail.readSelection == nil)
    }

    @Test func screenClipboardContext() async {
        let source = PresentationSource(kind: .screen, name: "Mail", text: "Contrato AUR-214 para a nova loja")
        let skipped: @Sendable (String, String) async -> Bool? = { _, _ in Issue.record("Unexpected model call"); return nil }
        let together = await source.includingClipboard("A revisão AUR-214 vence na sexta.", related: skipped)
        #expect(together.clipboardStart != nil && PresentationPlanner.prompt(together, hasImage: false).contains("vence na sexta"))
        let semantic = await source.includingClipboard("O acordo do estabelecimento expira amanhã.") { _, _ in true }
        let unrelated = await source.includingClipboard("Contrato da loja de outra empresa") { _, _ in false }
        let secret = await source.includingClipboard("Contrato AUR-214 password=example", related: skipped)
        let long = "Contrato AUR-214. " + String(repeating: "Mais uma linha. ", count: 600)
        let conversation = PresentationSource(kind: .screen, name: "Chat", text: "Contrato AUR-214 para a nova loja.\n" + String(repeating: "Uma conversa com assunto próprio. ", count: 60))
        let answered = await source.includingClipboard(long, related: skipped), alone = await conversation.includingClipboard(long, related: skipped)
        #expect(answered.clipboardStart != nil && alone == conversation, "A window with a text of its own is not a note to a long copy")
        let close = await conversation.includingClipboard("Uma conversa sobre o contrato da nova loja, com assunto próprio e prazo.", related: skipped)
        let far = await conversation.includingClipboard("Receita de bolo de laranja com cobertura para a festa da nova escola", related: skipped)
        #expect(close.clipboardStart != nil && far == conversation, "Nobody waits for the model here")
        let words = "O contrato da loja vence na sexta e o acordo novo custa menos do que o atual para todos"
        let page = PresentationSource(kind: .screen, name: "Janela", text: "Antes de tudo.\n" + words + "\nO resto da página.")
        let again = await page.includingClipboard("**O contrato** da loja vence na sexta e o acordo novo custa menos do que o atual para todos. Copiado em 22/12.", related: skipped)
        #expect(again == page, "It came from this same window")
        #expect(semantic.clipboardStart != nil && unrelated == source && secret == source)
    }

    @Test func mixedReadingSurvivesHistory() throws {
        let items = (1...10).map { i in
            let form = i <= 2 ? "fluxo" : "barras"
            return #"{"rotulo":"Local \#(i)","forma":"\#(form)","valor":"\#(i) km","linha":\#(i)}"#
        }.joined(separator: ",")
        let topics = (1...9).map { #"{"titulo":"Rota \#($0)","itens":[\#(items)]}"# }.joined(separator: ",")
        let text = (1...10).map { "Local \($0) a \($0) km" }.joined(separator: "\n")
        let source = PresentationSource(kind: .screen, name: "Mapa", text: text)
        let deck = PresentationDeck.parse(#"{"temas":[\#(topics)]}"#).grounded(in: source)
        let saved = try JSONDecoder().decode(PresentationDeck.self, from: JSONEncoder().encode(deck))
        try #require(saved.themes.count == 9)
        let last = saved.themes[8]
        #expect(last.blocks.map(\.form) == [.fluxo, .barras])
        #expect(last.blocks.map(\.range) == [0..<2, 2..<10])
        #expect(last.items.last?.line == 10)
    }

    @Test func pointAndSource() throws {
        let text = """
        | Opção | Entrega |
        |---|---|
        | **Retirada** | Hoje |
        | **Frete** | Amanhã |
        """
        let source = PresentationSource(kind: .screen, name: "Pedido", text: text)
        let theme = PresentationTheme(id: 0, title: "Entrega", nature: .decisao, items: [
            .init(label: "Retirada", line: 3), .init(label: "Frete", line: 4)], lines: [3, 4])
        let model = PresentationStageModel(preferences: PresentationPreferences())
        model.present(source, saved: .init(source: source, deck: .init(themes: [theme])))
        model.markReading(0)
        model.readingPoint = 1
        #expect(MiniBoxMarkdownParser.parse(model.readingQuote) == [.table(headers: ["Opção", "Entrega"], rows: [["**Frete**", "Amanhã"]])])
        #expect(model.currentPoint?.label == "Frete")
        model.leaveReading()
        #expect(model.currentPoint == nil && model.currentTopic == theme)
        model.leaveReading()
        #expect(model.readSelection == nil)
    }

    @Test func email() async throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = try await VetoScreen.lerEmail.reading(defaults: defaults)
        #expect(model.answer.deadline == "Sexta, 22")
        #expect(PresentationAnswer.parse("PRAZO: 99 dias", isComplete: true).grounded(in: []).deadline == nil)
        #expect(model.readingCount == 4 && model.readingTitle == model.deck.essence)
        // Helena waits for an answer, so the button is what to do. The suggestion is a line only when nobody waits.
        #expect(model.actionTitle == "Responder a Helena")
        for i in model.deck.themes.indices { #expect(model.readingLine(i).title == model.deck.themes[i].title) }
        model.markReading(1)
        #expect(model.readSelection == 1 && model.readingQuote.contains("R$ 7.440"))
        for code: UInt16 in [125, 126, 124, 123, 124, 53] {
            let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                  characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
            #expect(model.takeReadingKey(key))
            #expect(model.readLayer == (code == 124 ? .original : .proof) && model.readSelection == (code == 125 ? 2 : 1))
        }
        let bare = PresentationSource(kind: .window, name: "Trecho", text: "Outro")
        model.present(bare, saved: .init(source: bare, deck: .init(themes: model.deck.themes)))
        #expect(model.readingTitle == model.deck.themes.first?.title)
        model.present(bare, saved: .init(source: bare, deck: .init(themes: model.deck.themes), answer: .init(action: "Guarde o aviso.")))
        #expect(model.readingCount == 5 && model.readingLine(4).suggested && model.readingLine(4).title == "Guarde o aviso.")
        #expect(model.actionTitle == "Perguntar sobre isto")
    }
}

extension VetoShiftTests {
    @Test func readSheets() async throws {
        var total = 0, largest: CGFloat = 0
        var covered = Set<PresentationNature>()
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        for screen in VetoScreen.allCases.reversed() where screen.rawValue.hasPrefix("ler-") {
            let model = try await screen.reading(defaults: defaults)
            defer { model.stop() }
            if screen == .lerErro { try #require(model.hasPartialReading && model.readingCount == 2) }
            if screen == .lerCurta { try #require(model.shortReading) }
            if screen == .lerSemia { try #require(model.readingError != nil && !model.deck.themes.isEmpty && !model.hasPartialReading) }
            covered.formUnion(model.deck.themes.map(\.nature))
            let ready = try await VetoScreen.lerEmail.reading(defaults: defaults)
            defer { ready.stop() }
            for (w, h) in VetoSheetLayoutTests.screens {
                for scale in VetoSheetLayoutTests.scales {
                    for dark in [false, true] {
                        let current = screen == .lerCarregando || screen == .lerErro ? try await screen.reading(defaults: defaults) : model
                        try autoreleasepool {
                            current.readSelection = nil
                            current.readLayer = .proof
                            let test = VetoTestWindow(VetoReadSheet(model: current), screen: .init(width: w, height: h),
                                                      form: current.shortReading ? .pequena : .cheia, scale: scale, dark: dark, singleColumn: true)
                            defer { test.window.contentView = nil }
                            try test.transition { _ in }
                            if screen == .lerPlanilha || screen == .lerFoto { current.markReading(0) }
                            if screen == .lerEmail { current.markReading(1) }
                            try test.photo(screen.rawValue)
                            if screen == .lerCarregando {
                                try test.transition { step in if step == 1, let saved = ready.record { current.present(saved.source, saved: saved) } }
                            } else if screen == .lerErro {
                                try test.transition { step in if step == 1 { current.retry() } }
                                #expect(current.deck.themes.count == 2)
                                current.stop()
                            } else {
                                for i in 0..<current.readingCount {
                                    try test.transition(opening: true) { step in if step == 1 { current.readSelection = i } }
                                    try test.transition(opening: true) { step in if step == 1 { current.readSelection = nil } }
                                }
                                if current.readingCount > 0 {
                                    try test.transition(opening: true) { step in if step == 1 { current.readLayer = .original } }
                                    try test.transition(opening: true) { step in if step == 1 { current.leaveReading() } }
                                }
                            }
                            total += test.comparisons
                            largest = max(largest, test.shift)
                        }
                        await Task.yield()
                    }
                }
            }
        }
        #expect(covered == Set(PresentationNature.allCases))
        print("Ler · abrir, fechar e trocar de estado: \(largest) pt · \(total) comparações")
    }
}
