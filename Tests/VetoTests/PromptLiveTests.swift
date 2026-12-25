import Foundation
import os
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import MiniBoxPrompt

/// Real drafts of a real conversation, by the AI of this Mac only. VETO_PROMPT = a JSON file with the cases; VETO_PROMPT_MUDA = one sentence said after the first version.
struct PromptLiveTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VETO_PROMPT"] != nil)) func drafts() async throws {
        let env = ProcessInfo.processInfo.environment
        struct Case: Decodable { var project: String, title: String, messages: [[String]], draft: String, others: [String] }
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(filePath: env["VETO_PROMPT"]!)))
        let writer = PromptWriter(complete: PresentationPlanner().complete)
        for (index, item) in cases.enumerated() {
            let place = PromptPlace(app: "T3 Code", project: item.project, conversation: item.title, messages: item.messages.map { .init(role: $0[0], text: $0[1]) })
            let start = Date()
            let first = OSAllocatedUnfairLock<Double?>(initialState: nil)
            let reply = try? await writer.write(.init(draft: item.draft, place: place)) { partial in first.withLock { if $0 == nil, partial.prompt.count > 20 { $0 = -start.timeIntervalSinceNow } } }
            let time = -start.timeIntervalSinceNow, then = Date()
            let other = await writer.rightPlace(for: item.draft, here: place, others: item.others.map { .init(id: $0, project: "", title: $0) })
            print("""
            ##### \(index + 1) · contexto \(place.talk.count) letras · primeira palavra \(String(format: "%.1f", first.withLock { $0 } ?? -1)) s · tudo \(String(format: "%.1f", time)) s · conversa \(String(format: "%.1f", -then.timeIntervalSinceNow)) s
            RASCUNHO: \(item.draft)
            PEDIDO: \(reply?.prompt ?? "FALHOU")
            \((reply?.questions ?? []).map { "? \($0.text)\n   → \($0.answers.joined(separator: " | "))\n   porque \($0.why)" }.joined(separator: "\n"))
            OUTRA CONVERSA: \(other?.title ?? "não")
            """)
            // The other answer and one more sentence: the prompt changes only there.
            guard let change = env["VETO_PROMPT_MUDA"], var questions = reply?.questions, let prompt = reply?.prompt else { continue }
            if !questions.isEmpty { questions[0].chosen = questions[0].answers[1] }
            let again = Date(), next = try? await writer.write(.init(draft: item.draft, place: place, prompt: prompt, questions: questions, changes: [change]))
            print("MUDANÇA em \(String(format: "%.1f", -again.timeIntervalSinceNow)) s: \(questions.first?.answer ?? "") + \(change)\nVIROU: \(next?.prompt ?? "FALHOU")")
        }
    }

    /// A whole talk. VETO_CONVERSA = the same file of cases; VETO_CONVERSA_QUAIS = the numbers of the cases. The answers go first, second, first…
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["VETO_CONVERSA"] != nil)) func talks() async throws {
        let env = ProcessInfo.processInfo.environment
        struct Case: Decodable { var project: String, title: String, messages: [[String]], draft: String }
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(filePath: env["VETO_CONVERSA"]!)))
        for number in (env["VETO_CONVERSA_QUAIS"] ?? "1").split(separator: ",").compactMap({ Int($0) }) {
            let item = cases[number - 1], session = PromptSession(defaults: UserDefaults(suiteName: "live-" + UUID().uuidString)!)
            // VETO_CONVERSA_IA = server:model:effort, for one that is not the AI of this Mac.
            if let brain = env["VETO_CONVERSA_IA"]?.split(separator: ":").map(String.init), brain.count == 3 {
                session.choose(PromptBrain(id: "live", name: brain[1], group: "", profile: MiniBoxAIProfile(backend: try #require(MiniBoxAIBackend(rawValue: brain[0])), model: brain[1], effort: try #require(MiniBoxAIEffort(rawValue: brain[2])), timeoutSeconds: 120)))
            }
            session.look(isTalk: true)
            if let level = env["VETO_CONVERSA_NIVEL"].flatMap(PromptLevel.init) { session.go(to: level) }
            session.begin("", at: PromptPlace(app: "T3 Code", project: item.project, conversation: item.title, messages: item.messages.map { .init(role: $0[0], text: $0[1]) }))
            // The person speaks for a while, and the conversation is read meanwhile.
            try await Task.sleep(for: .seconds(7))
            print("##### \(number)\nFALA: \(item.draft)")
            var start = ContinuousClock.now, seen = 0
            session.say(item.draft)
            func wait() async -> (question: Double, all: Double) {
                var question = -1.0
                for _ in 0..<3_000 {
                    if question < 0, session.open != nil || session.isOver { question = (ContinuousClock.now - start) / .seconds(1) }
                    if session.status != .writing { break }
                    try? await Task.sleep(for: .milliseconds(20))
                }
                return (question, (ContinuousClock.now - start) / .seconds(1))
            }
            while seen < 13 {
                let time = await wait()
                print(String(format: "— pergunta em %.1f s, prompt em %.1f s", time.question, time.all))
                guard session.status == .ready, let open = session.open else { break }
                print("? \(open.text)\n   → \(open.answers.joined(separator: " | "))\n   porque \(open.why)")
                // The time to read a question.
                try await Task.sleep(for: .seconds(4))
                seen += 1
                start = .now
                print("   RESPONDO: \(open.answers[seen % 2 == 1 ? 0 : 1])")
                session.answer(open, open.answers[seen % 2 == 1 ? 0 : 1])
            }
            print("FIM (\(session.status)):\n\(session.prompt)\n")
            session.close(isDelivered: true)
        }
    }
}
