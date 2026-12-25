import Foundation
import MiniBoxCore
import Testing
@testable import PrismTool

/// A missing key is said as it is. The settings have no field for most of them, so nothing sends the person there to look for it.
@MainActor @Suite(.serialized) struct MissingKeyTests {
    @Test func theChatSaysOnlyWhatIsMissing() {
        let model = MiniBoxModelOption(id: "any")
        for backend in MiniBoxAIBackend.allCases where backend.requiresAPIKey {
            let row = PrismModelSwitcherSearch.Row(backend: backend, model: model, missingKey: true)
            #expect(row.keyHint == "Falta a chave de \(backend.shortName)")
        }
        #expect(PrismModelSwitcherSearch.Row(backend: .ollama, model: model).keyHint == nil)
    }

    @Test func aPaidVoiceWithoutKeyPointsToTheFreeOne() {
        let engine = SpeechEngine { _ in
            Issue.record("Nothing can be asked without a key")
            return Data()
        }
        engine.speak(text: "Oi.", language: "pt-BR", provider: .openAI, voiceID: "alloy", openAIAPIKey: "")
        #expect(engine.lastError == "Falta a chave da OpenAI. Nada foi lido. Escolha a voz natural em Ajustes › Voz.")
        #expect(engine.state == .idle)
    }
}
