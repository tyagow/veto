import Foundation
@testable import MiniBoxCore
import MiniBoxPresentation
@testable import MiniBoxPrompt
import SwiftUI
import Testing
import os

/// The moments that decide whether the window is used again: the first seconds, a long draft, and coming back.
@MainActor
@Suite("Prompt moments", .serialized)
struct PromptMomentsTests {
    /// An ear without a microphone.
    final class Ear: MiniBoxHearing {
        let words: AsyncStream<String>, say: AsyncStream<String>.Continuation
        private let loud = OSAllocatedUnfairLock(initialState: 0.2)
        init() { (words, say) = AsyncStream.makeStream() }
        var level: Double { loud.withLock { $0 } }
        func set(_ level: Double) { loud.withLock { $0 = level } }
        func settle() async -> String { "" }
        func next() {}
        func close() async { say.finish() }
    }

    nonisolated static let long = "então deixa eu te falar uma coisa a tela de perfil lá do app o botão de salvar não está funcionando no android não sei porque no iphone funciona normal aí eu queria que você arrumasse isso mas sem mexer nas cores tá porque a Marina aprovou as cores ontem e ela não quer que mude nada e outra coisa pede pro clound testar no celular pequeno também porque da outra vez ficou cortado e o prazo é dia 28 porque a gente mostra para o cliente às 15 horas"
    nonisolated static let longAnswer = #"{"pedido":"Arrume o botão Salvar da tela de perfil, que não funciona no Android.\n\n- Não mude as cores: a Marina aprovou.\n- Peça ao Claude para testar também no celular pequeno.\n- Prazo: dia 28.","perguntas":[{"pergunta":"Onde testar?","respostas":["No Android e no iPhone","Só no Android"],"porque":"No iPhone já funciona e não pode quebrar."}]}"#

    private func session(_ reply: String, ear: MiniBoxListener = MiniBoxListener { _ in Ear() }) -> PromptSession {
        made(ear: ear) { _, _, _, _ in reply }
    }

    private func made(defaults: UserDefaults = UserDefaults(suiteName: "moments-" + UUID().uuidString)!, ear: MiniBoxListener = MiniBoxListener { _ in Ear() }, store: PromptStore? = nil, _ complete: @escaping PromptWriter.Complete) -> PromptSession {
        PromptSession(defaults: defaults, ear: ear, store: store, complete: complete)
    }

    private func until(_ what: () -> Bool) async {
        for _ in 0..<300 where !what() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(what())
    }

    private let place = PromptPlace(app: "T3 Code", project: "loja", conversation: "Tela de perfil", messages: [.init(role: "assistant", text: "A tela está pronta.")])

    private func draw(_ name: String, _ one: PromptSession) throws {
        for (w, h) in [(1512, 982), (1280, 720)] {
            for (scale, dark) in [(1.0, true), (1.0, false), (1.5, true)] {
                let test = VetoTestWindow(PromptSheet(session: one), screen: CGSize(width: w, height: h), form: .meia, scale: scale, dark: dark)
                try test.photo(name)
                test.window.contentView = nil
            }
        }
    }

    private var folder: URL { FileManager.default.temporaryDirectory.appending(path: "prompts-" + UUID().uuidString) }

    // MARK: Nothing is lost

    @Test func theWorkIsOnTheDiskAtEachStepAndComesBackAfterANewStart() async throws {
        let store = PromptStore(folder: folder), defaults = UserDefaults(suiteName: "moments-" + UUID().uuidString)!
        defer { try? FileManager.default.removeItem(at: store.folder) }
        func start() -> PromptSession { made(defaults: defaults, store: store) { _, _, _, _ in Self.longAnswer } }
        let first = start()
        first.look()
        first.begin("", at: place)
        first.say("arruma o botão de salvar")
        #expect(store.all().map(\.draft) == ["arruma o botão de salvar"] && store.all()[0].given == nil, "kept before the AI answers")
        await until { first.status == .ready }
        #expect(store.all().count == 1 && store.all()[0].prompt.hasPrefix("Arrume o botão Salvar") && store.all()[0].place == "loja · Tela de perfil")
        let mode = try FileManager.default.attributesOfItem(atPath: store.folder.appending(path: store.all()[0].id.uuidString + ".json").path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        // The app started again: only the disk knows it.
        let second = start()
        second.look()
        #expect(second.left?.draft == "arruma o botão de salvar")
        second.hear("continua")
        #expect(second.status == .ready && second.prompt == first.prompt)
        // The window behind is read later, and takes nothing away.
        second.begin("texto que está no campo", at: PromptPlace(app: "Notas"))
        #expect(second.draft == "arruma o botão de salvar" && second.place.app == "Notas" && second.status == .ready)
        second.close(isDelivered: true)
        #expect(store.all().count == 1 && store.all()[0].given != nil && store.unfinished() == nil)
        let third = start()
        third.look()
        #expect(third.left == nil)
    }

    /// The window has the password, and the disk never does.
    @Test func aPasswordIsNeverOnTheDisk() async throws {
        let store = PromptStore(folder: folder)
        defer { try? FileManager.default.removeItem(at: store.folder) }
        let one = made(store: store) { _, _, _, _ in #"{"pedido":"Entre no painel com password=abacate99 e veja os pedidos."}"# }
        one.look()
        one.begin("", at: place)
        one.say("entra no painel, senha: abacate77, e vê os pedidos")
        await until { one.status == .ready }
        one.say("a senha é abacate88 agora")
        await until { one.status == .ready }
        let file = try String(contentsOf: store.folder.appending(path: one.record.uuidString + ".json"), encoding: .utf8)
        #expect(!file.contains("abacate") && store.all()[0].draft == "entra no painel, [senha não guardada], e vê os pedidos")
        one.close(isDelivered: false)
        #expect(one.left?.draft.contains("abacate77") == true, "in this window nothing is lost")
        #expect(redactLikelySecrets("A senha é obrigatória. Esqueceu a senha?") == "A senha é obrigatória. Esqueceu a senha?")
    }

    @Test func theSwitchIsAskedAtEachWriteAndTheOldestLeaves() throws {
        let store = PromptStore(folder: folder)
        defer { try? FileManager.default.removeItem(at: store.folder) }
        var keeps = false
        let one = made(store: store) { _, _, _, _ in Self.longAnswer }
        one.canKeep = { keeps }
        one.look(); one.begin("", at: place)
        one.say("primeira frase")
        #expect(store.count == 0 && !one.isKept)
        keeps = true
        one.say("segunda frase")
        #expect(store.count == 1)
        keeps = false
        one.say("terceira frase")
        #expect(store.all()[0].draft == "primeira frase\nsegunda frase")
        let now = Date()
        for index in 1...(PromptStore.limit + 1) { try store.save(PromptRecord(id: UUID(), work: .init(draft: "\(index)"), given: nil, at: now.addingTimeInterval(-Double(index) * 60))) }
        #expect(store.count == PromptStore.limit && store.all().first?.draft.hasPrefix("primeira") == true && store.all().last?.draft == "\(PromptStore.limit - 1)")
    }

    /// Looking at an old prompt does not make it new, or not used.
    @Test func whatWasOnlyOpenedStaysAsItWas() async throws {
        let store = PromptStore(folder: folder)
        defer { try? FileManager.default.removeItem(at: store.folder) }
        var work = PromptWriter.Work(draft: "arruma", place: place)
        work.prompt = "Arrume o botão."
        let old = PromptRecord(id: UUID(), work: work, given: Date(timeIntervalSinceNow: -90_000), at: Date(timeIntervalSinceNow: -90_000))
        try store.save(old)
        let one = made(store: store) { _, _, _, _ in Self.longAnswer }
        one.look()
        one.resume(old)
        one.begin("", at: PromptPlace(app: "Notas"))
        #expect(one.isUsed && one.prompt == "Arrume o botão.")
        one.close(isDelivered: false)
        let kept = try #require(store.find(old.id))
        #expect(kept.given != nil && abs(kept.changed.timeIntervalSince(old.changed)) < 1 && one.left == nil)
        // A change makes it new work.
        one.look(); one.resume(kept); one.begin("", at: place)
        one.say("e o de sair")
        #expect(store.find(old.id)?.given == nil && !one.isUsed)
        // Sent to the Trash in the settings: it is not offered again.
        one.close(isDelivered: false)
        #expect(one.left != nil)
        try FileManager.default.removeItem(at: store.folder)
        one.look()
        #expect(one.left == nil)
    }

    /// ↩ brings back work of before. It says where it is from, and never erases a new draft.
    @Test func workOfBeforeInAnotherConversation() async {
        let one = session(Self.longAnswer), there = PromptWriter.Other(id: "t1", project: "loja", title: "Tela de perfil")
        one.look(); one.begin("arruma o botão de salvar", at: place)
        await until { one.status == .ready }
        one.close(isDelivered: false)
        one.look()
        one.goBack()
        one.begin("um recado novo para o Rui", at: PromptPlace(app: "T3 Code", project: "loja", conversation: "Avisos"), others: [there])
        #expect(one.other == there && one.place.conversation == "Avisos" && one.isBack)
        #expect(!PromptDesk.knows(one, "um recado novo para o Rui") && PromptDesk.knows(one, "Arruma o botão de salvar") && PromptDesk.knows(one, one.prompt))
        one.close(isDelivered: false)
        one.look()
        one.begin("", at: PromptPlace(app: "Notas"))
        one.goBack()
        #expect(one.place.app == "Notas" && one.place.conversation.isEmpty && one.other == nil && one.notice == "Feita para outra conversa")
        one.close(isDelivered: true)
    }

    @Test func aMicrophoneThatWasTurnedOffStaysOff() async {
        let one = session(Self.longAnswer)
        one.look()
        one.toggleListening()
        await until { one.ear.state == .listening }
        #expect(!one.isEarOff)
        one.toggleListening()
        #expect(one.isEarOff && !one.isListening)
        one.toggleListening()
        one.saidAll()
        #expect(one.isEarOff && !one.isListening, "Já falei tudo")
        one.toggleListening()
        one.close(isDelivered: false)
        #expect(!one.isListening && !one.isEarOff)
    }

    @Test func theSentenceBeingSaidIsKeptWhenTheWindowCloses() async {
        let ear = Ear(), session = session(Self.longAnswer, ear: MiniBoxListener { _ in ear })
        session.look(isTalk: true)
        session.toggleListening()
        await until { session.ear.state == .listening }
        ear.say.yield("queria um aviso de pedido novo")
        await until { !session.ear.words.isEmpty }
        session.close(isDelivered: false)
        #expect(session.left?.draft == "queria um aviso de pedido novo" && !session.isListening)
        session.look(isTalk: true)
        session.toggleListening()
        session.hear("continua de onde parou")
        #expect(session.draft == "queria um aviso de pedido novo" && session.isListening, "it goes on by voice")
        session.close(isDelivered: true)
    }

    @Test func oldAndForeignFilesDoNotStopTheStore() throws {
        let store = PromptStore(folder: folder)
        defer { try? FileManager.default.removeItem(at: store.folder) }
        #expect(store.all().isEmpty && store.unfinished() == nil)
        var work = PromptWriter.Work(draft: "um", isTalk: true)
        work.questions = [PromptQuestion(text: "Para quem?", answers: ["Mim", "Equipe"], why: "")]
        work.prompt = "Crie um aviso."
        let record = PromptRecord(id: UUID(), work: work, given: nil, at: Date(timeIntervalSinceNow: -13 * 3_600))
        try store.save(record)
        try Data("x".utf8).write(to: store.folder.appending(path: "x.json"))
        #expect(store.all().map(\.waits) == ["Parou na pergunta: Para quem?"] && store.find(record.id)?.work.questions == work.questions)
        #expect(store.unfinished() == nil, "yesterday's work is in the history, and does not get in the way")
    }

    @Test func aFailureStillGivesTheWords() async {
        let session = made { _, _, _, _ in throw MiniBoxAIRunnerError.emptyResponse }
        session.look()
        session.begin("", at: place)
        session.say("arruma o botão")
        await until { if case .failed = session.status { true } else { false } }
        session.useDraft()
        #expect(session.output == "arruma o botão" && session.status == .ready && !session.isFirst)
    }

    // MARK: What changed, and one touch

    @Test func theHeardWordAndTheMissingPartAreFound() async throws {
        let session = session(Self.longAnswer)
        session.look()
        session.begin(Self.long, at: place)
        await until { session.status == .ready }
        #expect(session.change.swaps == [.init(from: "clound", to: "Claude")])
        #expect(session.change.missing.count == 1 && session.change.missing[0].contains("15 horas"), "\(session.change.missing)")
        session.putBack(try #require(session.change.swaps.first))
        #expect(session.prompt.contains("clound") && session.change.swaps.isEmpty && session.changes.count == 1)
        session.undo()
        #expect(session.prompt.contains("Claude") && session.changes.isEmpty)
        session.hear("põe de volta")
        #expect(session.changes.first?.contains("15") == true && session.status == .writing)
    }

    @Test func aWordGoesBackOnlyWhereItIsTheWholeWord() async throws {
        let one = session(#"{"pedido":"Peça ao Git para guardar. O GitHub fica como está."}"#)
        one.look(); one.begin("pede pro Guit guardar e o GitHub fica como está", at: place)
        await until { one.status == .ready }
        one.putBack(try #require(one.change.swaps.first))
        #expect(one.prompt == "Peça ao Guit para guardar. O GitHub fica como está.")
    }

    /// The AI did not answer the change: taking it back must not take a good version with it, nor what was changed by hand.
    @Test func undoAfterAFailureKeepsTheVersionOfNow() async {
        let one = made { _, user, _, _ in
            if user.contains(PromptTouch.shorter.request) { throw MiniBoxAIRunnerError.emptyResponse }
            return user.contains("no iPad") ? #"{"pedido":"Com o iPad."}"# : Self.longAnswer
        }
        one.look(); one.begin("arruma", at: place)
        await until { one.status == .ready }
        one.say("no iPad também")
        await until { one.status == .ready }
        one.prompt = "Com o iPad da loja."
        for takeBack in [{ one.press(.shorter) }, { one.undo() }] {
            one.press(.shorter)
            await until { if case .failed = one.status { true } else { false } }
            takeBack()
            #expect(one.prompt == "Com o iPad da loja." && one.status == .ready && !one.isOn(.shorter) && one.past.count == 1)
        }
    }

    @Test func aChangeIsSaidOnlyWhenItIsSure() {
        let same = MiniBoxTextChange(from: "arruma o botão de salvar da tela", to: "Arrume o botão Salvar da tela.")
        #expect(same.swaps.isEmpty && same.missing.isEmpty)
        // Another language has nothing to compare.
        let english = MiniBoxTextChange(from: "arruma o botão de salvar da tela de perfil no celular", to: "Fix the save button on the profile screen on mobile.")
        #expect(english.swaps.isEmpty && english.missing.isEmpty)
        #expect(MiniBoxTextChange(from: "pede pro clound testar a tela com calma", to: "Peça ao Claude para testar a tela com calma.").swaps == [.init(from: "clound", to: "Claude")])
        let number = MiniBoxTextChange(from: "mostra os pedidos da loja e limita em 40 por página", to: "Mostre os pedidos da loja por página.")
        #expect(number.missing.count == 1 && number.missing[0].contains("40"))
        #expect(MiniBoxTextChange.likeness("clound", "claude") == 0.5 && MiniBoxTextChange.likeness("casa", "azul") < 0.4)
    }

    @Test func oneTouchChangesAndTheSameTouchGoesBack() async {
        let session = made { _, user, _, _ in
            user.contains(PromptTouch.shorter.request) ? #"{"pedido":"Arrume o Salvar."}"# : Self.longAnswer
        }
        session.look()
        session.begin(Self.long, at: place)
        await until { session.status == .ready }
        let long = session.prompt
        session.press(.shorter)
        #expect(session.isOn(.shorter) && session.status == .writing)
        await until { session.status == .ready }
        #expect(session.prompt == "Arrume o Salvar.")
        session.press(.shorter)
        #expect(session.prompt == long && !session.isOn(.shorter))
    }

    // MARK: The first seconds, and the end

    @Test func silenceIsSaidAndAPressDoesNotWaitForThePause() async {
        let ear = Ear(), session = session(Self.longAnswer, ear: MiniBoxListener { _ in ear })
        session.patience = .milliseconds(30)
        session.look(isTalk: true)
        session.toggleListening()
        await until { session.hearsNothing }
        session.begin("", at: place)
        ear.say.yield("queria um aviso")
        await until { !session.ear.words.isEmpty }
        session.saidAll()
        #expect(session.status == .writing && session.draft == "queria um aviso" && !session.hearsNothing && session.isListening, "a talk goes on listening")
        session.close(isDelivered: true)
    }

    @Test func aTalkEndsAsAPromptAsDecisionsOrAsAList() async {
        let session = made { system, _, _, _ in
            system == PromptWriter.tasksSystem ? #"{"tarefas":["Crie o aviso","Teste de manhã"]}"# : #"{"pergunta":{"texto":"Para quem é?","respostas":["Para mim","Para a equipe"],"porque":"x"},"pedido":"Crie um aviso."}"#
        }
        session.look(isTalk: true)
        session.begin("um aviso", at: place)
        await until { session.status == .ready }
        session.hear("quero as decisões")
        #expect(session.form == .prompt && session.questions[0].answer == "quero as decisões", "a question waits, so the words are its answer")
        session.answer(session.questions[0], "Para mim")
        await until { session.status == .ready }
        session.finish()
        session.show(.decisions)
        #expect(session.output == "Crie um aviso.\n\nDecidido:\n- Para quem é? Para mim")
        session.hear("quero a lista de tarefas")
        #expect(session.output.isEmpty && session.waitsToGive(), "given when the list is ready")
        await until { session.output == "- [ ] Crie o aviso\n- [ ] Teste de manhã" }
        session.hear("quero a prompt")
        #expect(session.output == "Crie um aviso.")
        session.close(isDelivered: true)
    }

    @Test func theWindowFits() async throws {
        let ear = Ear(), first = session(Self.longAnswer, ear: MiniBoxListener { _ in ear })
        first.look(isTalk: true)
        first.toggleListening()
        await until { first.ear.state == .listening }
        ear.set(0.75)
        await until { first.ear.level > 0.7 }
        try draw("momento-1-abre", first)
        first.close(isDelivered: true)
        let long = session(Self.longAnswer)
        long.look()
        long.begin(Self.long, at: place)
        await until { long.status == .ready }
        try draw("momento-2-longo", long)
        long.close(isDelivered: false)
        long.look(); long.begin("", at: place)
        try draw("momento-3-volta", long)
        long.close(isDelivered: true)
        let silent = session(Self.longAnswer)
        silent.patience = .milliseconds(10)
        silent.look(isTalk: true); silent.toggleListening()
        await until { silent.hearsNothing }
        try draw("momento-4-silencio", silent)
        silent.close(isDelivered: true)
        let over = made { system, _, _, _ in
            system == PromptWriter.tasksSystem ? #"{"tarefas":["Crie o aviso de pedido novo","Mostre o nome e o valor","Teste com três pedidos de manhã"]}"#
                : #"{"pergunta":{"texto":"Para quem é?","respostas":["Para a equipe","Só para mim"],"porque":"x"},"pedido":"Crie um aviso quando chega pedido novo."}"#
        }
        over.look(isTalk: true); over.begin("um aviso", at: place)
        await until { over.status == .ready }
        over.finish()
        over.show(.decisions)
        try draw("momento-5-decisoes", over)
        over.show(.tasks)
        try draw("momento-6-lista-espera", over)
        await until { !over.output.isEmpty }
        try draw("momento-7-lista", over)
        over.close(isDelivered: true)
    }
}
