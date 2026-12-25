import Foundation
import Testing
import os
@testable import PrismTool

/// "Copy the audio" makes the file with the voice that the person chose. The offline voice sends the text to nobody.
@MainActor @Suite struct AuditAudioExportTests {
    @Test func theOfflineVoiceSendsNothingToMakeAFile() async throws {
        let name = "audit.audio." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let config = AudioBriefConfigStore(defaults: defaults)
        config.voiceProvider = .macOSNative
        let sent = OSAllocatedUnfairLock(initialState: 0)
        let engine = SpeechEngine(synthesize: { _ in sent.withLock { $0 += 1 }; return Data() }, retryDelay: .zero)
        #expect(await engine.exportMP3File(for: "A private text.", language: "en-US", config: config) == nil)
        #expect(sent.withLock { $0 } == 0)
    }

    @Test func theFileHasTheChosenVoiceOrNone() {
        #expect(SpeechEngine.exportProvider(chosen: .macOSNative, hasOpenAIKey: true) == nil)
        #expect(SpeechEngine.exportProvider(chosen: .openAI, hasOpenAIKey: false) == nil)
        #expect(SpeechEngine.exportProvider(chosen: .openAI, hasOpenAIKey: true) == .openAI)
        #expect(SpeechEngine.exportProvider(chosen: .edgeNeural, hasOpenAIKey: true) == .edgeNeural)
    }
}
