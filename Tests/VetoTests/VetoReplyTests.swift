import AppKit
import os
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation

/// The reply on the first page, and how it gets to the message box.
@MainActor struct VetoReplyTests {
    static let ways = PresentationAnswer(action: "Decida se ativa", to: "Claude", replies: [
        .init(name: "Ativar para 5%", when: "se aceita o risco", text: "Ative para 5% dos usuários e me avise em 24 horas se alguma nota se perdeu."),
        .init(name: "Testar antes", when: "se prefere esperar", text: "Antes de ativar, teste em um celular de verdade e sem internet. Depois me mostre o resultado.")])
    static let question = PresentationAnswer(to: "Claude", replies: [.init(name: "Responder", text: "Quando duas pessoas editarem a mesma nota, [guarde as duas versões / fique só com a última].")])

    private func model(_ answer: PresentationAnswer, target: String? = "T3 Code", _ defaults: UserDefaults) -> PresentationStageModel {
        let preferences = PresentationPreferences(defaults: defaults)
        preferences.form = .folha
        preferences.motion = .still
        let model = PresentationStageModel(preferences: preferences)
        let source = PresentationSource(kind: .window, name: "T3 Code", text: VetoSampleTexts.report)
        let deck = PresentationDeck.parse(VetoCoreTests.report)
        model.present(source, saved: .init(source: source, deck: deck, answer: answer))
        model.target = target
        return model
    }

    private func press(_ model: PresentationStageModel, _ code: UInt16, _ text: String = "") -> Bool {
        model.takeReadingKey(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                              characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
    }

    private func scratch() -> (UserDefaults, String) { let name = UUID().uuidString; return (UserDefaults(suiteName: name)!, name) }

    @Test func aNoteToTheReaderIsNotPartOfTheMessage() {
        let answer = PresentationAnswer(to: "IA", replies: [.init(name: "B", text: "Prefiro a opção B. [Confirme se o custo de US$ 115/mês cabe no orçamento.]"), .init(name: "a", text: "Fecho por [conferir]."), .init(name: "q", text: "Pode preparar. [Agendar para janeiro?]")])
        #expect(answer.grounded(in: ["US$ 115/mês"]).replies.map(\.text) == ["Prefiro a opção B.", "Fecho por [conferir].", "Pode preparar."])
    }

    @Test func anAssistantGetsNoThanks() {
        let answer = PresentationAnswer(to: "IA", replies: [.init(name: "a", text: "Obrigada pela análise. Eu mesmo vou esperar até julho."), .init(name: "b", text: "Obrigado.")])
        #expect(answer.grounded(in: []).replies.map(\.text) == ["Eu vou esperar até julho.", "Obrigado."])
        #expect(PresentationAnswer(to: "Renata", replies: [.init(name: "a", text: "Obrigada, Renata. Fico com a segunda.")]).grounded(in: []).replies[0].text.hasPrefix("Obrigada"))
    }

    @Test func whatIsMissingIsNamed() {
        let fact = VetoReplyDraft("Aprovo. [Quem do financeiro revisa os 28 contratos até o dia 8?]", picks: [:], path: "0:")
        #expect(fact.missing(1) == "1 informação sua" && fact.open.first?.label == "quem do financeiro revisa os 28 contratos até o dia 8")
        let pick = VetoReplyDraft("Pode ser. [entra agora / fica para depois]", picks: [:], path: "0:")
        #expect(pick.missing(1) == "1 escolha sua" && pick.missing(2) == "2 escolhas suas")
    }

    @Test func aReplyNeverHasAPlaceForAPassword() {
        #expect(PresentationAnswer.withoutSecrets("A senha é [senha / quem tem].") == "A senha é [quem tem].")
        #expect(PresentationAnswer.withoutSecrets("A senha é [senha ou quem tem a senha].") == "A senha é [quem tem a senha].")
        #expect(PresentationAnswer.withoutSecrets("A senha é [Senha do formulário].") == "A senha é [quem tem a senha].")
        #expect(PresentationAnswer.withoutSecrets("Fale com [quem tem a senha] até [data].") == "Fale com [quem tem a senha] até [data].")
        #expect(PresentationAnswer.withoutSecrets("Pode preparar. [Agendar para [data]] e confirme.") == "Pode preparar. [Agendar para data] e confirme.")
        for gap in ["[password / who has it]", "[the password or who has it]", "[your passcode, who has it]"] {
            #expect(PresentationAnswer.withoutSecrets("The password is \(gap).") == "The password is [who has it].")
        }
        #expect(PresentationAnswer.withoutSecrets("It is [password for the form].") == "It is [quem tem a senha].")
        #expect(PresentationAnswer.withoutSecrets("Ask [who has the password] by [date].") == "Ask [who has the password] by [date].")
    }

    @Test func inEnglishAReplyNeverTellsWhatTheReaderDidNotDo() {
        func claims(_ text: String, _ source: String = "Please open an email and test the links.") -> Bool {
            PresentationAnswer(to: "Ana", replies: [.init(name: "a", text: text)]).claimsDeeds(besides: source, in: .english)
        }
        #expect(claims("I tested the links.") && claims("I've tested the links.") && claims("I’ve already opened it.") && claims("I have run it.") && claims("I ran it."))
        #expect(!claims("Should I run the migration first?") && !claims("I will test the links.") && !claims("I tested the gate.", "Yesterday I tested the gate."))
    }

    @Test func aReplyNeverTellsWhatTheReaderDidNotDo() {
        let source = PresentationSource(kind: .window, name: "", text: "Está pronto. De manhã, abra um e-mail real e passe o mouse nas linhas. Ontem testei o portão.")
        func ways(_ texts: String...) -> [PresentationAnswer.Reply]? {
            var deck = PresentationDeck(essence: "A versão está pronta para o teste.")
            deck.reply = PresentationAnswer(to: "IA", replies: texts.map { .init(name: "Responder", when: "", text: $0) })
            return deck.grounded(in: source).reply?.replies
        }
        #expect(ways("Abri um e-mail real e passei o mouse nas linhas.", "Pode publicar.")?.isEmpty == true)
        #expect(ways("Vou testar de manhã e aviso.")?.count == 1)
        #expect(ways("Testei o portão ontem.")?.count == 1)
    }

    @Test func onePressTakesTheReplyFromTheFirstPage() {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = model(Self.ways, defaults)
        var used = ""
        model.onReplyDecided = { text, _ in used = text }
        #expect(model.isAtCore && model.showsReply && model.replyPicks == ["Ativar para 5%", "Testar antes"])
        #expect(model.actionTitle == "Colocar no T3 Code" && model.draftToLeave == Self.ways.replies[0].text)
        #expect(press(model, 19, "2") && model.isAtCore && model.draftToLeave == Self.ways.replies[1].text)
        #expect(press(model, 36, "\r") && used == Self.ways.replies[1].text)
        #expect(model.draftToLeave == nil, "Used once, it is not written again")
        model.target = nil
        #expect(model.actionTitle == "Copiar resposta")
    }

    @Test func theOnlyQuestionIsAnsweredOnTheFirstPage() {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = model(Self.question, defaults)
        #expect(model.quickChoice != nil && model.readyReply == nil && model.draftToLeave == nil && model.actionTitle == "Responder a Claude")
        #expect(press(model, 18, "1") && model.isAtCore && model.draftToLeave == "Quando duas pessoas editarem a mesma nota, guarde as duas versões.")
        #expect(press(model, 19, "2") && model.readyReply?.hasSuffix("fique só com a última.") == true && model.actionTitle == "Colocar no T3 Code")
    }

    @Test func nothingIsLeftAgainstTheWillOfTheReader() {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = model(Self.ways, defaults)
        model.refusesReply = true
        #expect(model.draftToLeave == nil)
        model.refusesReply = false
        #expect(model.draftToLeave != nil)
        model.preferences.leavesReply = false
        #expect(model.draftToLeave == nil && PresentationPreferences(defaults: defaults).leavesReply == false)
        model.preferences.leavesReply = true
        model.target = nil
        #expect(model.draftToLeave == nil)
        model.target = "T3 Code"
        model.beginCapture()
        #expect(model.draftToLeave == nil && !model.showsReply)
    }

    /// What is missing is named in its place, and nobody reads "a IA" where it is "à IA".
    @Test func theGapSaysWhatIsMissing() {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let gaps = PresentationAnswer(to: "IA", replies: [.init(name: "Sexta", text: "Pode ser na sexta. Quem tem o acesso é [nome da pessoa]."), .init(name: "Outro dia", text: "Prefiro [segunda / terça].")])
        let model = model(gaps, defaults), texts = model.replyTexts.all.map { String($0.characters) }
        #expect(texts == ["Pode ser na sexta. Quem tem o acesso é nome da pessoa.", "Prefiro segunda ou terça."])
        #expect(model.replyTexts.all[0].runs.filter { $0.underlineStyle != nil }.count == 1 && model.readyReply == nil)
        #expect(model.actionTitle == "Responder à IA" && model.answer.forWhom == "para a IA")
        let asked = self.model(Self.question, defaults)
        #expect(asked.replyTexts.all.map { String($0.characters) }[0] == "Quando duas pessoas editarem a mesma nota, …")
    }

    @Test func theReplyIsInOneLanguage() {
        func note(_ text: String) -> String { PresentationPlanner.replyLanguage(.init(kind: .clipboard, name: "", text: text)) }
        #expect(note(VetoSampleTexts.incident).contains("inteiro nessa língua") && note(VetoSampleTexts.incident).contains("inglês") && note(VetoSampleTexts.incident).contains(#"Quando "para" é "IA", texto também é em português"#))
        #expect(note(VetoSampleTexts.report).isEmpty && note(VetoScreen.mail).isEmpty && note("ok").isEmpty)
    }

    @Test func anEmptyFieldIsKnown() {
        #expect(MiniBoxReplyField.isBlank("\n", placeholder: nil) && MiniBoxReplyField.isBlank("Mensagem", placeholder: "Mensagem "))
        #expect(!MiniBoxReplyField.isBlank("oi", placeholder: "Mensagem"))
    }

    /// The clipboard comes back whole, and something newer is never replaced.
    @Test func theClipboardComesBack() throws {
        let board = NSPasteboard(name: .init("veto.reply." + UUID().uuidString))
        defer { board.releaseGlobally() }
        let item = NSPasteboardItem()
        item.setString("o que estava", forType: .string)
        item.setData(Data([1, 2, 3]), forType: .png)
        board.clearContents()
        board.writeObjects([item])
        let kept = try #require(MiniBoxPasteboardCopy(board))
        let count = MiniBoxPasteboardCopy.lend("resposta", on: board)
        #expect(board.string(forType: .string) == "resposta" && board.types?.contains(MiniBoxPasteboardCopy.transient) == true)
        kept.restore(on: board, ifStill: count)
        #expect(board.string(forType: .string) == "o que estava" && board.data(forType: .png) == Data([1, 2, 3]))
        let again = MiniBoxPasteboardCopy.lend("resposta", on: board)
        board.clearContents()
        board.setString("mais novo", forType: .string)
        kept.restore(on: board, ifStill: again)
        #expect(board.string(forType: .string) == "mais novo")
        board.clearContents()
        let empty = try #require(MiniBoxPasteboardCopy(board))
        empty.restore(on: board, ifStill: MiniBoxPasteboardCopy.lend("resposta", on: board))
        #expect(board.string(forType: .string) == nil)
    }

    @Test func pages() throws {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        for (w, h, scale, dark) in [(1512, 982, 1.0, true), (1512, 982, 1.0, false), (1512, 982, 1.44, true), (2560, 1440, 1.0, true), (1080, 1920, 1.0, false)] {
            for (label, answer) in [("caminhos", Self.ways), ("pergunta", Self.question)] {
                let model = model(answer, defaults)
                let window = VetoTestWindow(VetoReadSheet(model: model), screen: CGSize(width: w, height: h), form: .cheia, scale: scale, dark: dark, singleColumn: true)
                defer { window.window.contentView = nil }
                try window.photo("resposta-" + label)
                try window.transition { step in model.pickReply(step == 1 ? 1 : 0) }
                try window.transition { step in model.refusesReply = step == 1 }
                try window.photo("resposta-" + label + "-2")
            }
        }
    }

    /// The small page of a copied text has the answer too. Nobody knows which conversation it came from, so closing leaves nothing.
    @Test func whatWasCopiedIsAnsweredToo() async throws {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = PresentationPreferences(defaults: defaults)
        preferences.form = .folha
        preferences.motion = .still
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in Self.whole + #""temas":[]}"# }, preferences: preferences)
        model.present(.init(kind: .clipboard, name: "Texto copiado", text: VetoSampleTexts.report))
        model.target = "T3 Code"
        await model.work?.value
        #expect(model.compactReading && model.showsReply && model.actionTitle == "Colocar no T3 Code" && model.draftToLeave == nil)
        var used = ""
        model.onReplyDecided = { text, _ in used = text }
        #expect(press(model, 36, "\r") && used == "Ative para 5%, e me avise.")
        let full = self.model(Self.ways, defaults)
        let source = PresentationSource(kind: .clipboard, name: "Texto copiado", text: VetoSampleTexts.report)
        var copied = PresentationRecord(source: source, deck: PresentationDeck.parse(VetoCoreTests.report), answer: Self.ways)
        copied.style = .short
        full.present(source, saved: copied)
        full.target = "T3 Code"
        #expect(full.compactReading && full.showsReply)
        for (w, h, scale, dark) in [(1512, 982, 1.0, true), (1512, 982, 1.0, false), (1512, 982, 1.44, true), (2560, 1440, 1.2, true)] {
            let screen = CGSize(width: w, height: h - 32)
            let window = VetoTestWindow(VetoReadSheet(model: full), screen: screen, form: .pequena, scale: scale, dark: dark,
                                        size: PresentationStageController.summarySize(on: screen, text: scale))
            defer { window.window.contentView = nil }
            try window.photo("resposta-copia")
        }
        model.openDecisions()
        #expect(!model.compactReading, "To change the words there is a whole page")
        #expect(press(model, 53) && model.compactReading && model.showsReply)
    }

    nonisolated static let whole = #"{"essencia":"A sincronização ficou rápida, mas ainda está desligada.","pontos":["Ninguém testou em um celular de verdade."],"voce":"Decida se ativa para 5% dos usuários.","resposta":{"para":"IA","prazo":"","caminhos":[{"nome":"ativar para 5%","quando":"se aceita o risco","texto":"Ative para 5% — e me avise."},{"nome":"Esperar","quando":"","texto":"Espere até 77 testes."}]},"#

    @Test func theReplyComesWithTheReading() {
        // Half of it is no reply yet.
        #expect(PresentationDeck.parse(String(Self.whole.dropLast(12))).reply == nil)
        let source = PresentationSource(kind: .window, name: "T3 Code", text: VetoSampleTexts.report)
        let reply = PresentationDeck.parse(Self.whole).grounded(in: source).reply
        #expect(reply?.to == "IA" && reply?.replies.map(\.name) == ["Ativar para 5%", "Esperar"] && reply?.replies[0].text == "Ative para 5%, e me avise.")
        #expect(reply?.replies[1].text == "Espere até [conferir] testes.", "A number the text does not have is a place to check")
        for nobody in [#"{"resposta":{"para":"","prazo":"","caminhos":[]}}"#, #"{"resposta":{"para":"ninguém","caminhos":[{"nome":"A","texto":"Oi"}]}}"#, #"{"resposta":{"para":"IA","caminhos":[]}}"#] {
            #expect(PresentationDeck.parse(nobody).reply == PresentationAnswer())
        }
        #expect(PresentationDeck.parse(#"{"essencia":"Oi","temas":[]}"#).reply == nil)
    }

    /// The instructions go before the text, once, and with nothing of the person in them.
    @Test(.timeLimit(.minutes(20))) func theModelIsReadyBeforeTheText() async throws {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = PresentationPreferences(defaults: defaults)
        preferences.form = .folha
        let asked = OSAllocatedUnfairLock<[String]>(initialState: [])
        let model = PresentationStageModel(planner: PresentationPlanner { system, user, _, partial in
            asked.withLock { $0.append(system + "\n@" + user) }
            partial("{")
            return Self.whole + #""temas":[]}"#
        }, preferences: preferences)
        model.warmUp()
        await model.warming?.value
        let first = asked.withLock { $0 }
        #expect(first.count == 2 && first[0].hasPrefix(PresentationPlanner.system(for: .standard)) && first[1].hasPrefix(PresentationPlanner.system(for: .short)))
        #expect(first.allSatisfy { $0.hasSuffix("1| Oi.") })
        model.warmUp()
        #expect(model.warming == nil, "It was used a moment ago")
        model.warmUp(now: Date().addingTimeInterval(3_600))
        #expect(model.warming != nil)
        model.present(.init(kind: .clipboard, name: "Texto copiado", text: VetoSampleTexts.report))
        #expect(model.warming == nil, "The reading does not wait")
        await model.work?.value
    }

    /// The person can answer while the list is still being written.
    @Test(.timeLimit(.minutes(20))) func theAnswerDoesNotWaitForTheList() async throws {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = PresentationPreferences(defaults: defaults)
        preferences.form = .folha
        let (gate, open) = AsyncStream<Void>.makeStream()
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, partial in
            partial(Self.whole)
            for await _ in gate { break }
            return Self.whole + #""temas":[{"titulo":"Ative para 5%","frase":"Hoje está desligada.","natureza":"tarefa","linhas":[13]}]}"#
        }, preferences: preferences)
        model.present(.init(kind: .window, name: "T3 Code", text: VetoSampleTexts.report))
        model.target = "T3 Code"
        for _ in 0..<400 where !model.showsReply { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.status == .thinking && model.showsReply && model.actionTitle == "Colocar no T3 Code" && model.draftToLeave == "Ative para 5%, e me avise.")
        #expect(press(model, 19, "2") && model.readyReply == nil)
        #expect(press(model, 18, "1") && model.readyReply != nil)
        open.yield()
        await model.work?.value
        #expect(model.status == .ready && model.showsReply && model.chosen == 0 && model.record?.answer == model.deck.reply)
    }
}
