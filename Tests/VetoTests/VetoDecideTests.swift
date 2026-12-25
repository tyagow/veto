import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import MiniBoxRefine

@MainActor @Suite(.serialized)
struct VetoDecideTests {
    static let reply = """
    Olá, Renata!

    Sobre a pintura externa: [entra agora / fica para depois].
    Sobre o estoque: [pode ficar no galpão / será retirado antes do início].

    Sobre o seguro da obra, [minha apólice cobre a obra / preciso verificar e confirmo até [data]].

    Abraço,
    Ana
    """

    static func model(_ text: String = reply, others: [PresentationAnswer.Reply] = []) -> PresentationStageModel {
        let preferences = PresentationPreferences(defaults: UserDefaults(suiteName: "veto.decide." + UUID().uuidString)!)
        preferences.form = .folha
        let model = PresentationStageModel(preferences: preferences)
        let source = PresentationSource(kind: .window, name: "Mail", text: VetoSampleTexts.window)
        let deck = PresentationDeck(essence: "Decida sobre pintura externa e estoque antes de 5 de janeiro", themes: [
            .init(id: 1, title: "Decida se a pintura externa entra agora", line: "Custa mais R$ 6.400.", nature: .decisao, lines: [10]),
            .init(id: 2, title: "Decida se a obra pode ocorrer com estoque dentro", line: "O estoque ficaria no galpão durante os 12 dias úteis.", nature: .decisao, lines: [10]),
            .init(id: 3, title: "Verifique o seguro da obra", line: "O seguro não está incluído e depende da sua apólice.", nature: .tarefa, lines: [11])])
        let answer = PresentationAnswer(action: "Responda", to: "Renata Lopes", deadline: "5 de janeiro", replies: [.init(name: "Responder", text: text)] + others)
        model.present(source, saved: .init(source: source, deck: deck, answer: answer))
        return model
    }

    static func press(_ code: UInt16, _ characters: String = "", in model: PresentationStageModel) throws -> Bool {
        model.takeReadingKey(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                           characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
    }

    @Test func placesBecomeChoices() {
        let draft = VetoReplyDraft(Self.reply)
        #expect(draft.choices.map(\.subject) == ["Pintura externa", "Estoque", "Seguro da obra"])
        #expect(draft.choices[2].options == ["minha apólice cobre a obra", "preciso verificar e confirmo até [data]"])
        #expect(draft.text == Self.reply && draft.open.count == 3)
        // A choice can ask for one more thing, and only then.
        let asked = VetoReplyDraft(Self.reply, picks: ["0": "entra agora", "2": "preciso verificar e confirmo até [data]"])
        #expect(asked.choices.map(\.id) == ["0", "1", "2", "2.0"] && asked.choices[3].options.isEmpty && asked.choices[3].subject == "Data")
        let done = VetoReplyDraft(Self.reply, picks: ["0": "entra agora", "1": "pode ficar no galpão", "2": "preciso verificar e confirmo até [data]", "2.0": "sexta"])
        #expect(done.open.isEmpty && !done.text.contains("["))
        #expect(done.text.contains("Sobre a pintura externa: entra agora.") && done.text.contains("preciso verificar e confirmo até sexta."))
        // An answer that is not one of the options is not a decision.
        #expect(VetoReplyDraft(Self.reply, picks: ["0": "talvez"]).open.count == 3)
    }

    @Test func oddReplies() {
        #expect(VetoReplyDraft("Sem escolhas.").choices.isEmpty && VetoReplyDraft("").text.isEmpty)
        #expect(VetoReplyDraft("Um [aberto sem fim").text == "Um [aberto sem fim" && VetoReplyDraft("Vazio [] aqui").choices.isEmpty)
        #expect(VetoReplyDraft("Até [dia 5/1].").choices.first?.options.isEmpty == true)
        #expect(VetoReplyDraft("[sim, confirmo / não vou]. Até.", picks: ["0": "sim, confirmo"]).text == "Sim, confirmo. Até.")
        let named = VetoReplyDraft("Peça a multa. [Critério da multa: valor fixo / por minuto].", picks: ["0": "valor fixo"])
        #expect(named.choices[0].subject == "Critério da multa" && named.choices[0].options == ["valor fixo", "por minuto"] && named.text == "Peça a multa. Valor fixo.")
        let nested = VetoReplyDraft("Peça a multa. [Valor da multa: [a nossa proposta / a proposta deles]].", picks: ["0.0": "a nossa proposta"])
        #expect(nested.choices.map(\.subject) == ["Valor da multa"] && nested.text == "Peça a multa. Valor da multa: a nossa proposta.")
        let model = Self.model()
        #expect(VetoReplyDraft.title(of: VetoReplyDraft("[seguro da obra incluso / por conta própria]").choices[0], in: model.deck) == "Verifique o seguro da obra")
        #expect(VetoReplyDraft("Então o total fica em R$ [conferir].").choices.first?.subject == "Confira: o total fica em R$ …")
        #expect(VetoReplyDraft("Oi.\nProponho [valor ou percentual].").choices.first?.subject == "Valor ou percentual")
    }

    @Test func factsStandBesideTheChoice() {
        let model = Self.model()
        let facts = VetoReplyDraft(Self.reply).choices.map { VetoReplyDraft.fact(for: $0, in: model.deck) }
        #expect(facts == model.deck.themes.map(\.line))
        let insurance = VetoReplyDraft("Sobre o seguro: [a apólice cobre / preciso verificar o estoque externo]").choices[0]
        #expect(VetoReplyDraft.fact(for: insurance, in: model.deck) == model.deck.themes[2].line)
        #expect(VetoReplyDraft.fact(for: VetoReplyDraft("Café: [sim / não]").choices[0], in: model.deck).isEmpty)
    }

    @Test func theKeyboardDecidesAll() throws {
        let model = Self.model()
        var used = ""
        model.onReplyDecided = { text, _ in used = text }
        #expect(model.actionTitle == "Responder a Renata" && model.decisionNote == "3 escolhas suas")
        #expect(try Self.press(36, in: model) && model.readLayer == .reply && model.decisionFocus == "0:0")
        #expect(try Self.press(18, "1", in: model) && model.decisionFocus == "0:1")
        // Return with something open never sends a half answer. It goes on to the next open choice.
        #expect(try Self.press(36, in: model) && used.isEmpty && model.decisionFocus == "0:2")
        #expect(try Self.press(126, in: model) && model.decisionFocus == "0:1")
        #expect(try Self.press(19, "2", in: model) && model.decisionFocus == "0:2")
        #expect(try Self.press(19, "2", in: model) && model.decisionFocus == "0:2.0")
        model.isTypingDecision = true
        #expect(try !Self.press(18, "1", in: model), "The digits belong to the text being typed")
        model.decide("0:2.0", "sexta", moves: false)
        #expect(try Self.press(53, in: model) && model.readLayer == .reply && !model.isTypingDecision)
        #expect(try Self.press(126, in: model) && model.decisionFocus == "0:2")
        #expect(try Self.press(36, in: model))
        #expect(used.contains("pintura externa: entra agora.") && used.contains("retirado antes") && used.contains("até sexta.") && !used.contains("["))
        #expect(try Self.press(53, in: model) && model.readLayer == .proof && model.decisionNote == "Suas escolhas estão feitas")
        // Another text starts with nothing decided.
        model.beginCapture()
        #expect(model.decisions.isEmpty && model.readLayer == .proof)
    }

    /// Closing in the middle loses nothing, and the dot says what still waits.
    @Test func choicesSurviveClosing() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), suite = "veto.decide." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: folder); defaults.removePersistentDomain(forName: suite) }
        let preferences = PresentationPreferences(defaults: defaults), history = PresentationHistory(folder: folder, defaults: defaults)
        preferences.form = .folha
        let first = PresentationStageModel(preferences: preferences, history: history), base = try #require(Self.model().record)
        first.present(base.source, saved: base)
        first.openDecisions()
        first.decide("0:0", "entra agora")
        first.stop()
        let kept = try #require(PresentationHistory(folder: folder, defaults: defaults).all.first)
        #expect(kept.openChoices == 2)
        let again = PresentationStageModel(preferences: preferences, history: history)
        again.present(kept.source, saved: kept)
        #expect(again.replyDraft?.open.count == 2 && again.decisionNote == "2 escolhas suas")
        again.openDecisions()
        #expect(again.decisionFocus == "0:1")
        again.decide("0:1", "pode ficar no galpão")
        again.decide("0:2", "minha apólice cobre a obra")
        again.finishDecisions()
        #expect(history.all.first?.openChoices == 0 && history.all.first?.replied != nil)
        // Reading the text again asks again.
        again.retry()
        #expect(again.decisions.isEmpty && again.record?.replied == nil)
        again.stop()
    }

    @Test func waysToAnswerKeepTheirOwnChoices() {
        let model = Self.model("Vamos em frente.", others: [.init(name: "Adiar", when: "se o caixa apertar", text: "Podemos adiar para [março / abril]?")])
        #expect(model.needsDecision && model.answer.wayNames == ["Responder", "Adiar"])
        let twice = PresentationAnswer.parse("PARA: Bia\n### Responder | se já decidiu\nVamos — sim.\n### Responder | \nDepois.", isComplete: true)
        #expect(twice.wayNames == ["Se já decidiu", "Opção 2"] && twice.replies[0].text == "Vamos, sim.")
        model.readingAction()
        model.choose(1)
        model.decide("1:0", "abril")
        #expect(model.replyDraft?.text == "Podemos adiar para abril?")
        model.choose(0)
        #expect(model.replyDraft?.text == "Vamos em frente." && model.replyDraft?.open.isEmpty == true)
    }

    /// Closing in the middle of a blank of the second way to answer: both come back.
    @Test func theSecondWayAndAHalfWrittenBlankComeBack() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), suite = "veto.decide." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: folder); defaults.removePersistentDomain(forName: suite) }
        let preferences = PresentationPreferences(defaults: defaults), history = PresentationHistory(folder: folder, defaults: defaults)
        preferences.form = .folha
        let model = PresentationStageModel(preferences: preferences, history: history)
        let base = try #require(Self.model("Vamos até [data].", others: [.init(name: "Adiar", when: "", text: "Só em [mês].")]).record)
        model.present(base.source, saved: base)
        model.openDecisions()
        model.choose(1)
        model.openDecisions()
        model.isTypingDecision = true
        model.decide("1:0", "mar", moves: false)
        model.clear()
        let kept = try #require(PresentationHistory(folder: folder, defaults: defaults).all.first)
        #expect(kept.way == 1 && kept.openChoices == 0)
        model.present(kept.source, saved: kept)
        #expect(model.chosen == 1 && model.replyDraft?.text == "Só em mar." && !model.isTypingDecision)
        model.stop()
    }

    @Test func theMainButtonAlwaysAnswers() throws {
        let model = Self.model()
        model.openDecisions()
        #expect(model.decisionFocus == "0:0")
        for goal in ["0:1", "0:2", "0:0"] { model.finishDecisions(); #expect(model.decisionFocus == goal) }
        // Alone, it asks for its place again.
        let alone = Self.model("Confirmo até [data].")
        alone.openDecisions()
        let asks = alone.decisionAsks
        alone.finishDecisions()
        #expect(alone.decisionFocus == "0:0" && alone.decisionAsks == asks + 1)
        // Leaving in the middle of a blank gives the keys back to the page.
        alone.isTypingDecision = true
        alone.leaveReading()
        #expect(!alone.isTypingDecision)
    }

    @Test func copyTakesTheReply() throws {
        let model = Self.model()
        var copied = ""
        model.onCopy = { copied = $0 }
        model.openDecisions()
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                                                  characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))
        #expect(model.takeReadingKey(event) && copied == Self.reply)
    }

    /// The decided words reach the field as they are: no model runs again, and undo is there.
    @Test func theReplyGoesToTheField() async {
        let field = VetoWriteTests.Field()
        let refine = RefinePanelController(store: RefineStore(defaults: UserDefaults(suiteName: "veto.decide." + UUID().uuidString)!), presentsPanel: false) { _ in
            Issue.record("The model must not run"); fatalError()
        }
        refine.prepareReply("Vamos renovar.", name: "Mail", field: field)
        await refine.placeReply("Vamos renovar.") { _ in Issue.record("Copied instead") }
        #expect(field.text == "Vamos renovar." && refine.state.deep == nil && refine.state.shownOutput == "Vamos renovar.")
        var copied = ""
        refine.prepareReply("Vamos adiar.", name: "Mail", field: nil)
        await refine.placeReply("Vamos adiar.") { copied = $0 }
        #expect(copied == "Vamos adiar." && refine.state.delivery == .copied)
    }

    @Test func decidingMovesNothing() async throws {
        for (size, scale, dark) in [(CGSize(width: 1512, height: 982), 1.0, true), (CGSize(width: 1512, height: 982), 1.0, false), (CGSize(width: 2560, height: 1440), 1.0, true),
                                    (CGSize(width: 1080, height: 1920), 1.0, true), (CGSize(width: 1512, height: 982), 1.44, true)] {
            let model = Self.model()
            model.openDecisions()
            let window = VetoTestWindow(VetoReadSheet(model: model), screen: size, form: .cheia, scale: scale, dark: dark, singleColumn: true)
            defer { window.window.contentView = nil }
            try window.photo("decidir-0")
            try window.transition { step in if step == 1 { model.decide("0:0", "entra agora") } }
            try window.photo("decidir-1")
            model.decide("0:1", "pode ficar no galpão")
            model.decide("0:2", "preciso verificar e confirmo até [data]")
            try await Task.sleep(for: .milliseconds(200))
            try window.photo("decidir-2")
            model.decide("0:2.0", "sexta, dia 8")
            try await Task.sleep(for: .milliseconds(200))
            try window.photo("decidir-3")
        }
    }

    /// The answer is used and the page closes: the list of ways empties under a page that is still on the display.
    @Test func closingWithTwoWaysNeverReadsAWayThatIsGone() async throws {
        let model = Self.model(others: [.init(name: "Recusar", when: "se o prazo não serve", text: "Não consigo neste prazo.")])
        model.openDecisions()
        let host = NSHostingView(rootView: VetoReadSheet(model: model).frame(width: 1512, height: 948))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1512, height: 948), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for change in [{ model.choose(1) }, { model.clear() }] as [@MainActor () -> Void] {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
            change()
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(model.answer.replies.isEmpty && model.readLayer == .proof)
    }
}
