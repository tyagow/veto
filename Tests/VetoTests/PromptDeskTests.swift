import AppKit
import Foundation
@testable import MiniBoxCore
import MiniBoxPresentation
@testable import MiniBoxPrompt
import SQLite3
import SwiftUI
import Testing
import os

@MainActor
@Suite("Prompt desk", .serialized)
struct PromptDeskTests {
    nonisolated static let answer = #"""
    {"pedido":"Arrume o botão Salvar da tela de perfil.\n\n- Mantenha as cores.\n- Teste no celular.","perguntas":[{"pergunta":"Onde testar?","respostas":["No iPhone","No Android","Nos dois"],"porque":"O erro foi visto lá."},{"pergunta":"Publicar depois?","respostas":["Não","Sim"],"porque":"Você não falou em publicar."}]}
    """#

    /// Answers at once, and keeps what it was asked.
    final class Brain: Sendable {
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let replies: OSAllocatedUnfairLock<[String]>
        init(_ replies: [String]) { self.replies = .init(initialState: replies) }
        var complete: PromptWriter.Complete {
            { [self] _, user, _, onPartial in
                asked.withLock { $0.append(user) }
                let reply = replies.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }
                guard !reply.isEmpty else { throw MiniBoxAIRunnerError.emptyResponse }
                onPartial(String(reply.prefix(40)))
                return reply
            }
        }
    }

    private func session(_ replies: String...) -> (PromptSession, Brain, UserDefaults) {
        let brain = Brain(replies), defaults = UserDefaults(suiteName: "prompt-" + UUID().uuidString)!
        let session = PromptSession(defaults: defaults, complete: brain.complete)
        session.rest = .milliseconds(20)
        return (session, brain, defaults)
    }

    private func until(_ what: () -> Bool) async {
        for _ in 0..<300 where !what() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(what())
    }

    private var place: PromptPlace {
        PromptPlace(app: "T3 Code (Alpha)", project: "loja", conversation: "Tela de perfil", messages: [.init(role: "user", text: "Faça a tela"), .init(role: "assistant", text: "A tela está pronta. **Falta** o botão Salvar.")])
    }

    @Test func aReplyIsReadWhileItArrivesAndABadQuestionIsDropped() {
        #expect(PromptReply.parse(#"{"pedido":"Linha um\nLinha d"#).prompt == "Linha um\nLinha d")
        #expect(PromptReply.parse(#"{"pedido":"Um \"nome\" e \u00e"#).prompt == #"Um "nome" e"#)
        let reply = PromptReply.parse("```json\n" + Self.answer + "\n```")
        #expect(reply.questions.map(\.answer) == ["No iPhone", "Não"] && reply.questions.allSatisfy(\.isOpen))
        #expect(PromptReply.parse(#"{"pedido":"A","perguntas":[{"pergunta":"Só uma?","respostas":["Sim"]},{"pergunta":"","respostas":["a","b"]},"x"]}"#).questions.isEmpty)
        #expect(PromptReply.parse("Não sei").prompt.isEmpty)
    }

    @Test func theConversationIsCutToWhatCounts() {
        var place = PromptPlace()
        place.messages = [.init(role: "user", text: "o começo")] + (0..<200).flatMap { [.init(role: "assistant", text: "passo \($0)"), .init(role: "assistant", text: "fim \($0) " + String(repeating: "x", count: 900)), MiniBoxPlace.Message(role: "user", text: "pergunta \($0)")] }
        let talk = place.talk
        #expect(talk.count < PromptPlace.mostLetters + 1_200)
        #expect(talk.hasPrefix("PRIMEIRO PEDIDO: o começo") && talk.hasSuffix("PEDIDO ANTIGO DELA, já feito: pergunta 199") && talk.contains("fim 199") && !talk.contains("passo"))
        #expect(PromptPlace.plain("**Pronto.** Veja [o arquivo](/a/b.swift) `x`") == "Pronto. Veja o arquivo x")
    }

    @Test func theFirstVersionIsWholeAndAgreeingCostsNothing() async {
        let (session, brain, _) = session(Self.answer)
        session.look()
        session.begin("arruma o botao la", at: place)
        await until { session.status == .ready }
        #expect(session.prompt.hasPrefix("Arrume o botão Salvar") && session.questions.count == 2 && !session.isFirst)
        #expect(brain.asked.withLock { $0.count } == 1)
        // The recommendation is in the prompt already, and leaving a question changes nothing.
        session.answer(session.questions[0], "No iPhone")
        session.skip(session.questions[1])
        try? await Task.sleep(for: .milliseconds(550))
        #expect(brain.asked.withLock { $0.count } == 1 && session.open == nil && session.status == .ready)
    }

    @Test func anotherAnswerWritesAgainAndTheOldOneCanComeBack() async {
        let second = #"{"pedido":"Arrume o botão e teste nos dois.","perguntas":[{"pergunta":"Nova?","respostas":["a","b"],"porque":"c"}]}"#
        let (session, brain, _) = session(Self.answer, second)
        session.look()
        session.begin("arruma o botao la", at: place)
        await until { session.status == .ready }
        let first = session.prompt
        session.answer(session.questions[0], "Nos dois")
        await until { session.prompt == "Arrume o botão e teste nos dois." }
        #expect(session.questions[0].answer == "Nos dois" && session.past.map(\.prompt) == [first])
        let last = brain.asked.withLock { $0.last ?? "" }
        #expect(last.contains("Onde testar? → Nos dois") && last.contains("PEDIDO DE AGORA:\n" + first))
        session.undo()
        #expect(session.prompt == first && session.past.isEmpty && session.status == .ready)
    }

    @Test func speechWaitsForAPauseAndSmallOrdersAreObeyed() async {
        let (session, brain, _) = session(Self.answer)
        var delivered = 0
        session.onDeliver = { delivered += 1 }
        session.look()
        session.begin("", at: PromptPlace())
        #expect(session.status == .waiting)
        session.hear("então o botão")
        session.hear("não salva")
        await until { session.status == .ready }
        // The AI starts with the first sentence, and again with both. The cancelled one can be written down later.
        #expect(session.draft == "então o botão\nnão salva" && brain.asked.withLock { $0.contains { $0.contains("então o botão\nnão salva") } })
        let asked = brain.asked.withLock { $0.count }
        session.hear("a segunda")
        #expect(session.questions[0].answer == "No Android")
        await until { brain.asked.withLock { $0.count } == asked + 1 && session.status == .ready }
        session.hear("pula")
        #expect(session.open == nil)
        session.hear("pode trocar")
        #expect(delivered == 1)
        session.hear("e não esquece do iPad")
        #expect(session.changes == ["e não esquece do iPad"])
        #expect(PromptSession.order("a segunda tela está quebrada") == nil && PromptSession.order("troca a cor do botão") == nil)
        #expect(PromptSession.order("Opção 1.") == .answer(0) && PromptSession.order("Primeira ou segunda") == nil)
    }

    @Test func askedForDuringAChangeItGoesWhenTheChangeIsIn() async {
        let (session, _, _) = session(Self.answer, #"{"pedido":"Com o iPad."}"#)
        var given: [String] = []
        session.onDeliver = { if !session.waitsToGive() { given.append(session.prompt) } }
        session.look()
        session.begin("arruma", at: place)
        await until { session.status == .ready }
        session.say("no iPad também")
        session.onDeliver()
        #expect(given.isEmpty && session.isGivenWhenReady)
        await until { given == ["Com o iPad."] }
    }

    /// Something said while an answer is being applied is a change, never a new draft.
    @Test func whatIsSaidDuringAChangeDoesNotThrowThePromptAway() async {
        let (session, _, _) = session(Self.answer)
        session.look()
        session.begin("arruma", at: place)
        await until { session.status == .ready }
        session.say("no iPad também")
        #expect(session.status == .writing)
        session.say("e no relógio")
        #expect(session.draft == "arruma" && session.changes == ["no iPad também", "e no relógio"] && !session.prompt.isEmpty)
    }

    @Test func aFailureKeepsWhatWasSaid() async {
        let (session, _, _) = session("", Self.answer)
        session.look()
        session.begin("arruma o botao", at: place)
        await until { session.status == .failed("Nenhuma das suas IAs respondeu.") }
        #expect(session.draft == "arruma o botao" && session.prompt.isEmpty)
        session.retry()
        await until { session.status == .ready }
        // Closed without giving it: one press brings it back, without the AI.
        let made = session.prompt
        session.close(isDelivered: false)
        session.look()
        session.begin("", at: PromptPlace())
        session.goBack()
        #expect(session.prompt == made && session.status == .ready && session.place.name == "loja · Tela de perfil")
        session.close(isDelivered: true)
        #expect(session.left == nil)
    }

    @Test(arguments: [0, 1, 7]) func theWrongConversationIsSaidOnlyWhenTheListHasIt(number: Int) async {
        let others = [PromptWriter.Other(id: "t9", project: "som", title: "Som travado")], checked = OSAllocatedUnfairLock(initialState: false)
        let session = PromptSession(defaults: UserDefaults(suiteName: "prompt-" + UUID().uuidString)!, complete: { system, _, _, _ in
            guard system == PromptWriter.placeSystem else { return Self.answer }
            checked.withLock { $0 = true }
            return #"{"assunto":"som","numero":\#(number)}"#
        })
        session.look()
        session.begin("o som trava quando toca", at: place, others: others)
        await until { checked.withLock { $0 } && session.status == .ready }
        try? await Task.sleep(for: .milliseconds(80))
        #expect(session.other == (number == 1 ? others[0] : nil))
        session.stayHere()
        #expect(session.other == nil)
    }

    @Test func theChosenAIIsRememberedWithoutItsKey() throws {
        let name = "prompt-" + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(PromptBrain.remembered(in: defaults) == .here && PromptBrain.here.isPrivate)
        let paid = PromptBrain(id: "x", name: "Pago", group: "g", profile: MiniBoxAIProfile(backend: .openAI, model: "m", apiKey: "not-a-real-key"))
        #expect(!paid.isPrivate)
        paid.remember(in: defaults)
        let saved = try #require(defaults.data(forKey: "apresentacao.prompt.brain"))
        #expect(!String(decoding: saved, as: UTF8.self).contains("not-a-real-key"))
        #expect(PromptBrain.remembered(in: defaults).profile?.model == "m")
    }

    @Test func theTextIsSeenInTheFieldAndTheWindowIsTheSame() {
        #expect(MiniBoxReplyField.holds("Arrume o botão\n• Teste", "Arrume o botão\n\n- Teste"))
        #expect(!MiniBoxReplyField.holds("Outra coisa", "Arrume o botão") && !MiniBoxReplyField.holds("abc", "—"))
        #expect(!PromptDesk.isSame("loja / A 2", "loja / A 1", isExact: true) && PromptDesk.isSame("loja / A", "loja / A", isExact: true))
        #expect(PromptDesk.isSame("(3) ✳ Slack", "(1) Slack", isExact: false) && !PromptDesk.isSame("Mail", "Slack", isExact: false))
    }

    @Test func theOtherConversationsAreTheOnesAPersonSpeaksIn() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "prompt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data("env-1\n".utf8).write(to: home.appending(path: "environment-id"))
        var db: OpaquePointer?
        sqlite3_open(home.appending(path: "s.sqlite").path, &db)
        sqlite3_exec(db, """
            create table projection_projects (project_id, title, deleted_at);
            create table orchestration_v2_projection_threads (thread_id, project_id, title, payload_json, updated_at, archived_at, deleted_at);
            insert into projection_projects values ('p','Loja',null);
            insert into orchestration_v2_projection_threads values ('mcp:1','p','Velha','{}','1',null,null),('t2','p','Nova','{}','3',null,null),('t3','p','Aberta','{}','4',null,null),
              ('t4','p','Filha','{"lineage":{"parentThreadId":"t2"}}','5',null,null),('t5','p','Guardada','{}','6','x',null);
            """, nil, nil, nil)
        sqlite3_close(db)
        let finder = MiniBoxPlaceFinder(database: home.appending(path: "s.sqlite"), home: home)
        let found = finder.recentConversations(besides: "t3")
        #expect(found.map(\.title) == ["Nova", "Velha"] && found[0].windowTitle == "Loja / Nova")
        #expect(found[1].link(environment: finder.environment)?.absoluteString == "t3code://threads/env-1/mcp%3A1")
        #expect(found[1].link(environment: "") == nil)
    }

    /// Every face of the window, in both looks and at the largest letter. `VETO_FOTOS` keeps the pictures.
    @Test func theWindowFits() async throws {
        let (ready, _, _) = session(Self.answer), (waiting, _, _) = session(Self.answer), (failed, _, _) = session("")
        for one in [ready, waiting, failed] { one.look() }
        ready.begin("arruma o botao la que nao salva porra", at: place)
        failed.begin("arruma o botao la que nao salva", at: place)
        waiting.begin("", at: place)
        await until { ready.status == .ready && failed.status == .failed("Nenhuma das suas IAs respondeu.") }
        for (name, one) in [("prompt-pronta", ready), ("prompt-espera", waiting), ("prompt-falha", failed)] {
            for (w, h) in [(1512, 982), (1280, 720)] {
                for (scale, dark) in [(1.0, true), (1.0, false), (1.5, true)] {
                    let test = VetoTestWindow(PromptSheet(session: one), screen: CGSize(width: w, height: h), form: .meia, scale: scale, dark: dark)
                    try test.photo(name)
                    test.window.contentView = nil
                }
            }
        }
        ready.answer(ready.questions[0], "Nos dois")
        await until { ready.status == .ready && !ready.past.isEmpty || ready.questions[0].chosen != nil && ready.status == .ready }
        waiting.close(isDelivered: true)
    }
}
