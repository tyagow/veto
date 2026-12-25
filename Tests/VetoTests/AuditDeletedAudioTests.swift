import Foundation
import Testing
@testable import PrismTool

/// Listening keeps the text and the script in the preferences. Deleting the conversation takes them from there too.
@MainActor @Suite struct AuditDeletedAudioTests {
    @Test func deletingAConversationForgetsWhatWasReadAloud() throws {
        let name = "audit.brief." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let config = AudioBriefConfigStore(defaults: defaults)
        func record(_ text: String, _ path: String?) -> AudioBriefRecord {
            AudioBriefRecord(sourceAppName: "Mail", originalText: text, script: "S", languageCode: "en-US", estimatedSeconds: 1,
                             usedFallback: false, modelLabel: nil, audioFilePath: path)
        }
        config.recordBriefing(record("first", nil))
        config.recordBriefing(record("second", "/tmp/second.mp3"))
        config.recordBriefing(record("third", nil))
        config.forget(text: " first\n", audioFilePath: nil)
        config.forget(text: "", audioFilePath: "/tmp/second.mp3")
        #expect(config.history.map(\.originalText) == ["third"])
        #expect(AudioBriefConfigStore(defaults: defaults).history.map(\.originalText) == ["third"])
    }
}
