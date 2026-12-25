import Foundation
import os
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation

@Suite("A text with a password stays on the machines of the person")
struct PresentationSecretTests {
    private static let here = MiniBoxAIReader(id: "here", name: "Este Mac", profile: MiniBoxAIProfile(backend: .splashLocal, model: "b"))
    private static let cloud = MiniBoxAIReader(id: "cloud", name: "Nuvem", profile: MiniBoxAIProfile(backend: .codexCLI, model: "d"))
    private static let answer = #"{"titulo":"T","temas":[{"titulo":"A","frase":"Um fato.","linhas":[1]}]}"#

    /// Who could answer each question of a whole reading, with the cloud first in the list.
    private func readers(of text: String, _ list: [MiniBoxAIReader]) async throws -> [[String]] {
        let suite = "minibox.test.secret.\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        MiniBoxAIOrder.save(list, in: defaults)
        let asked = OSAllocatedUnfairLock(initialState: [[String]]())
        let complete: PresentationPlanner.Complete = { _, _, _, _ in
            let own = try PresentationOnline.readers(in: UserDefaults(suiteName: suite)!)
            asked.withLock { $0.append(own.map(\.id)) }
            return Self.answer
        }
        let source = PresentationSource(kind: .screen, name: "x", text: text)
        _ = try? await PresentationPlanner(complete: complete).plan(source) { _ in }
        _ = try await PresentationWriter(complete: complete).write(source, deck: PresentationDeck()) { _ in }
        _ = try await VetoAsker(complete: complete).ask("Qual é o prazo?", about: source) { _ in }
        return asked.withLock { $0 }
    }

    @Test("The reading, the reply and the questions leave the cloud out")
    func privateOnly() async throws {
        let secret = try await readers(of: "O prazo é sexta.\npassword=abc12345xyz", [Self.cloud, Self.here])
        #expect(secret.count >= 3 && secret.allSatisfy { $0 == ["here"] }, "\(secret)")
        let plain = try await readers(of: "O prazo é sexta.\nO valor é R$ 10.", [Self.cloud, Self.here])
        #expect(plain.count >= 3 && plain.allSatisfy { $0 == ["cloud", "here"] }, "\(plain)")
    }

    @Test("With only online AIs in the list, nothing is sent and the person learns why")
    @MainActor func nobodyLeft() async throws {
        do {
            _ = try await readers(of: "password=abc12345xyz", [Self.cloud])
            Issue.record("somebody answered")
        } catch { #expect(PresentationStageModel.reason(error) == PresentationOnline.onlyOnline) }
        #expect(!PresentationOnline.secret.contains("só neste Mac"))
    }
}
