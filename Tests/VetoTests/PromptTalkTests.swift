import Foundation
@testable import MiniBoxCore
import MiniBoxPresentation
@testable import MiniBoxPrompt
import SwiftUI
import Testing
import os

/// ⌥⇧B: the person talks, the AI asks one thing at a time, and the prompt grows.
@MainActor
@Suite("Prompt talk", .serialized)
struct PromptTalkTests {
    /// Each answer depends on what was asked, and each request takes a moment.
    final class Brain: Sendable {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let delay: Duration
        init(delay: Duration = .milliseconds(5)) { self.delay = delay }
        nonisolated static func reply(_ user: String) -> String {
            let has = { (text: String) in user.contains(text) }
            let question = has("Para quem é? →")
                ? has("Quando avisar? →") ? "null" : #"{"texto":"Quando avisar?","respostas":["Na hora","De manhã"],"porque":"Você quer agir logo."}"#
                : #"{"texto":"Para quem é?","respostas":["Só para mim","Para a equipe"],"porque":"Você falou do seu dia."}"#
            let who = has("Para quem é? → Para a equipe") ? "para a equipe" : "para mim"
            let when = has("Quando avisar? → De manhã") ? " de manhã" : ""
            return #"{"pergunta":\#(question),"pedido":"Crie um aviso \#(who)\#(when).\#(has("no iPad") ? " Também no iPad." : "")"}"#
        }
        var complete: PromptWriter.Complete {
            { [self] _, user, _, onPartial in
                asked.withLock { $0.append(user) }
                let reply = Self.reply(user)
                onPartial(String(reply.prefix(upTo: reply.range(of: "\"pedido\"")!.lowerBound)))
                try await Task.sleep(for: delay)
                return reply
            }
        }
    }

    private func talk(_ brain: Brain, voice: @escaping @MainActor () -> MiniBoxTalkVoice = { MiniBoxTalkVoice(defaults: UserDefaults(suiteName: "talk-" + UUID().uuidString)!) }) -> PromptSession {
        let session = PromptSession(defaults: UserDefaults(suiteName: "talk-" + UUID().uuidString)!, voice: voice, complete: brain.complete)
        session.rest = .milliseconds(40); session.shortRest = .milliseconds(20)
        return session
    }

    private func until(_ what: () -> Bool) async {
        for _ in 0..<300 where !what() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(what())
    }

    private let place = PromptPlace(app: "T3 Code", project: "loja", conversation: "Avisos", messages: [.init(role: "user", text: "Faça os avisos"), .init(role: "assistant", text: "Os avisos estão prontos no computador.")])

    @Test func theQuestionIsReadBeforeThePrompt() {
        let raw = #"{"pergunta":{"texto":"Para quem?","respostas":["Mim","Equipe"],"porque":"x"},"pedido":"Crie um av"#
        #expect(PromptReply.parse(raw).questions.map(\.text) == ["Para quem?"] && PromptReply.parse(raw).prompt == "Crie um av")
        #expect(PromptReply.parse(raw + #"iso"}"#) == PromptReply(prompt: "Crie um aviso", questions: PromptReply.parse(raw).questions))
        #expect(PromptReply.parse(#"{"pergunta":null,"pedido":"Crie"}"#) == PromptReply(prompt: "Crie"))
        #expect(PromptReply.parse(#"{"pergunta":{"texto":"Para qu"#) == PromptReply())
        // An answer that gives the work back is no answer, and a reason for having asked is no reason.
        let lazy = PromptReply.parse(#"{"pergunta":{"texto":"O que falta?","respostas":["A animação","Vou listar agora","O clique"],"vantagem":"Define se é um ponto ou uma lista."},"pedido":"A"}"#)
        #expect(lazy.questions.first?.answers == ["A animação", "O clique"] && lazy.questions.first?.why == "")
        #expect(PromptReply.parse(#"{"pergunta":{"texto":"O que falta?","respostas":["A animação","Tem mais, descrevo agora"]},"pedido":"A"}"#).questions.isEmpty)
    }

    @Test func aDumpBecomesATalkAndThenAPrompt() async {
        let brain = Brain(), session = talk(brain)
        session.look(isTalk: true)
        // The first words come before the window was read, and are not lost.
        session.hear("queria um negocio que me avisa")
        #expect(session.status == .looking && brain.asked.withLock { $0.isEmpty })
        session.begin("", at: place)
        session.hear("quando chega pedido novo")
        await until { session.status == .ready }
        #expect(session.draft == "queria um negocio que me avisa\nquando chega pedido novo")
        #expect(session.questions.map(\.text) == ["Para quem é?"] && session.prompt == "Crie um aviso para mim." && !session.isOver)
        // Said in other words: it is the answer, and not a new draft.
        session.hear("ah é só para mim mesmo")
        session.hear("e no iPad também")
        await until { session.questions.count == 2 && session.status == .ready }
        #expect(session.questions[0].answer == "ah é só para mim mesmo e no iPad também" && session.changes.isEmpty)
        #expect(session.prompt.hasSuffix("Também no iPad.") && brain.asked.withLock { $0.contains { $0.contains("nas palavras dela") } })
        session.hear("a segunda")
        await until { session.isOver }
        #expect(session.prompt == "Crie um aviso para mim de manhã. Também no iPad.")
        // More is a change, and the talk does not start again.
        session.hear("em letra grande")
        await until { session.status == .ready && session.changes == ["em letra grande"] }
        session.undo()
        #expect(session.changes.isEmpty && session.status == .ready)
        // One step back is the question before, open again.
        session.undo()
        #expect(session.open?.text == "Quando avisar?" && session.prompt == "Crie um aviso para mim. Também no iPad.")
    }

    /// The answer to the recommended choice is made while the question is read.
    @Test func agreeingHasNoWait() async {
        let brain = Brain(delay: .milliseconds(250)), session = talk(brain)
        session.look(isTalk: true)
        session.begin("um aviso", at: place)
        await until { session.status == .ready }
        // Both answers are made ahead, one after the other.
        await until { brain.asked.withLock { $0.count } == 3 }
        #expect(brain.asked.withLock { $0[1].contains("→ Só para mim") && $0[2].contains("→ Para a equipe") })
        session.hear("concordo")
        await until { session.questions.count == 2 && session.status == .ready }
        // The count below says that nothing was asked again: a clock only measures how busy the computer is.
        #expect(session.questions[0].answer == "Só para mim")
        #expect(brain.asked.withLock { $0.filter { $0.contains("Para quem é? → Só para mim") && !$0.contains("Quando avisar? →") }.count } == 1)
        // Another answer throws away what was made ahead.
        session.answer(session.questions[1], "De manhã")
        #expect(session.shown?.text == "Quando avisar?" && session.open == nil)
        await until { session.isOver }
        #expect(session.prompt == "Crie um aviso para mim de manhã.")
    }

    @Test func thePersonStopsWhenItIsEnoughAndCanAnswerAgain() async {
        let session = talk(Brain())
        session.look(isTalk: true)
        session.begin("um aviso", at: place)
        await until { session.status == .ready }
        session.hear("chega de perguntas")
        #expect(session.isOver && session.questions[0].answer == "Só para mim" && session.prompt == "Crie um aviso para mim.")
        session.reopen(session.questions[0])
        #expect(session.open?.text == "Para quem é?" && !session.isOver)
        session.answer(session.questions[0], "Para a equipe")
        await until { session.status == .ready }
        #expect(session.prompt == "Crie um aviso para a equipe.")
        // Closed in the middle: it comes back as it was, also from the other key.
        session.close(isDelivered: false)
        session.look()
        session.begin("", at: PromptPlace())
        session.goBack()
        #expect(session.isTalk && session.questions[0].answer == "Para a equipe" && session.prompt == "Crie um aviso para a equipe.")
    }

    /// A brain that never runs out of questions, unless it is told to stop.
    private func curious(_ asked: OSAllocatedUnfairLock<[String]>) -> PromptWriter.Complete {
        { _, user, _, _ in
            asked.withLock { $0.append(user) }
            let count = user.components(separatedBy: " → ").count - 1
            let question = user.contains("é null agora") ? "null" : #"{"texto":"Pergunta \#(count + 1)?","respostas":["A\#(count)","B\#(count)"],"vantagem":"Assim você testa hoje."}"#
            return #"{"pergunta":\#(question),"pedido":"Versão \#(count)."}"#
        }
    }

    @Test func theTalkIsAsLongAsThePersonWants() async {
        let asked = OSAllocatedUnfairLock(initialState: [String]()), defaults = UserDefaults(suiteName: "talk-" + UUID().uuidString)!
        let session = PromptSession(defaults: defaults, voice: { MiniBoxTalkVoice(defaults: defaults) }, complete: curious(asked))
        session.rest = .milliseconds(40); session.shortRest = .milliseconds(20)
        func agree() async { let count = session.questions.count; session.hear("concordo"); await until { session.status == .ready && (session.questions.count > count || session.isOver) } }
        session.look(isTalk: true)
        #expect(session.level == .medium)
        // Chosen before the first question, it is the choice of the next talks too.
        session.go(to: .quick)
        #expect(PromptLevel.remembered(in: defaults) == .quick)
        session.begin("um aviso", at: place)
        await until { session.status == .ready }
        await agree(); await agree()
        #expect(session.isOver && session.questions.count == 2 && asked.withLock { $0.last?.contains("é null agora") == true })
        // Further from the end: the next question comes, and what was answered stays.
        session.hear("mais fundo")
        await until { session.open?.text == "Pergunta 3?" && session.status == .ready }
        #expect(session.level == .medium && session.questions.map(\.answer).prefix(2) == ["A0", "A1"] && PromptLevel.remembered(in: defaults) == .quick)
        #expect(asked.withLock { $0.contains { $0.contains("null não serve agora") } })
        // Deeper with a question on the screen: it does not move.
        session.go(to: .deep)
        #expect(session.open?.text == "Pergunta 3?" && session.status == .ready)
        for _ in 3...6 { await agree() }
        #expect(session.open?.text == "Pergunta 7?" && asked.withLock { $0.last?.contains("NÍVEL PROFUNDO") == true })
        // Shorter in the middle: it ends there, with the recommendation of the open one.
        session.go(to: .quick)
        #expect(session.isOver && session.isDone && session.questions.last?.answer == "A6" && session.prompt == "Versão 6.")
        // A change after the end is only a change.
        session.hear("em letra grande")
        await until { session.changes == ["em letra grande"] && session.status == .ready }
        #expect(session.isOver && session.questions.count == 7)
        // The deepest level has more too, when the person wants it.
        session.go(to: .deep)
        await until { session.open?.text == "Pergunta 8?" && session.status == .ready }
        session.finish()
        session.goDeeper()
        await until { session.open?.text == "Pergunta 9?" && session.status == .ready }
        // The next talk starts as the person likes it.
        session.look(isTalk: true)
        #expect(session.level == .quick && session.questions.isEmpty && !session.isDone)
    }

    @Test func theLevelIsSaidAndIsNotTakenForAnAnswer() {
        #expect(PromptSession.order("mais fundo") == .deeper && PromptSession.order("Só o essencial.") == .shallower)
        #expect(PromptSession.order("modo rápido") == .level(.quick) && PromptSession.order("deep dive") == .level(.deep))
        // A word that could be the answer stays an answer.
        #expect(PromptSession.order("média") == nil && PromptSession.order("rápida") == nil)
        let defaults = UserDefaults(suiteName: "talk-" + UUID().uuidString)!, desk = PromptDesk(defaults: defaults)
        desk.session.look(isTalk: true)
        #expect(desk.press(command: "3") && desk.session.level == .deep && !desk.press(command: "c") && !desk.press(command: "7"))
        desk.session.look()
        #expect(!desk.press(command: "1"))
    }

    @Test func itSaysTheQuestionOnlyWhenAskedAndIsQuietWhenThePersonSpeaks() async {
        let speaker = FakeSpeaker(), defaults = UserDefaults(suiteName: "talk-" + UUID().uuidString)!
        let session = talk(Brain()) { let voice = MiniBoxTalkVoice(defaults: defaults, player: speaker, synthesize: { _, _ in Data([1]) }); voice.choice = .mac; return voice }
        session.look(isTalk: true)
        session.begin("um aviso", at: place)
        await until { session.status == .ready }
        #expect(speaker.said.isEmpty && !session.ear.isHeld && session.voiceName != nil)
        session.toggleSpeaking()
        await until { speaker.said == ["Para quem é?"] && session.ear.isHeld }
        session.hear("a primeira")
        await until { speaker.said == ["Para quem é?", "Quando avisar?"] }
        session.close(isDelivered: true)
        #expect(!session.ear.isHeld)
    }

    @Test func aWindowThatIsNarrowShowsTheLastWords() {
        #expect(PromptSheet.tail("um dois três", 40) == "um dois três" && PromptSheet.tail("um dois três quatro", 11) == "… quatro")
    }

    /// Every moment of the talk. `VETO_FOTOS` keeps the pictures.
    @Test func theWindowFits() async throws {
        let speaking = talk(Brain()), thinking = talk(Brain(delay: .seconds(60))), asking = talk(Brain()), marked = talk(Brain()), over = talk(Brain()), cut = talk(Brain())
        let said = "queria um negócio que me avisa quando chega pedido novo, porque hoje eu fico abrindo a tela toda hora para ver"
        for one in [speaking, thinking, asking, marked, over, cut] { one.look(isTalk: true) }
        speaking.begin("", at: place)
        speaking.rest = .seconds(600)
        speaking.hear(said)
        thinking.begin(said, at: place)
        for one in [asking, marked, over, cut] { one.begin(said, at: place) }
        await until { asking.status == .ready && marked.status == .ready && over.status == .ready && cut.status == .ready }
        cut.go(to: .deep); over.go(to: .deep)
        cut.go(to: .quick); cut.finish()
        over.answer(over.questions[0], "Para a equipe")
        marked.answer(marked.questions[0], "Só para mim")
        await until { over.questions.count == 2 && over.status == .ready && marked.questions.count == 2 && marked.status == .ready }
        over.answer(over.questions[1], "De manhã")
        await until { over.isOver }
        for (name, one) in [("conversa-1-fala", speaking), ("conversa-2-pensa", thinking), ("conversa-3-pergunta", asking), ("conversa-4-segunda", marked), ("conversa-5-fim", over), ("conversa-6-corte", cut)] {
            for (w, h) in [(1512, 982), (1280, 720)] {
                for (scale, dark) in [(1.0, true), (1.0, false), (1.5, true)] {
                    let test = VetoTestWindow(PromptSheet(session: one), screen: CGSize(width: w, height: h), form: .meia, scale: scale, dark: dark)
                    try test.photo(name)
                    test.window.contentView = nil
                }
            }
        }
        for one in [speaking, thinking, asking, marked, over, cut] { one.close(isDelivered: true) }
    }
}
