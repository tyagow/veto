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

    private func store() throws -> (AudioBriefConfigStore, (String, String?) -> AudioBriefRecord, () -> Void) {
        let name = "audit.brief." + UUID().uuidString, defaults = try #require(UserDefaults(suiteName: name))
        return (AudioBriefConfigStore(defaults: defaults), { text, path in
            AudioBriefRecord(sourceAppName: "Mail", originalText: text, script: "S", languageCode: "en-US", estimatedSeconds: 1, audioFilePath: path)
        }, { defaults.removePersistentDomain(forName: name) })
    }

    /// With the voice of the Mac there is no file, and what was heard is an answer and not the text it speaks of.
    @Test func anAnswerThatWasHeardIsForgottenToo() throws {
        let (config, record, clean) = try store()
        defer { clean() }
        config.recordBriefing(record("The answer", nil))
        config.forget(text: "The question is about this", answers: ["Other", "The answer\n"], audioFilePath: nil)
        #expect(config.history.isEmpty)
    }

    /// The same words in two conversations have one file, and only the history has its script.
    @Test func whatAnotherConversationPlaysStays() throws {
        let (config, record, clean) = try store()
        defer { clean() }
        config.recordBriefing(record("same", "/tmp/same.mp3"))
        config.forget(text: "same", audioFilePath: "/tmp/same.mp3", usedElsewhere: ["/tmp/same.mp3"])
        #expect(config.history.count == 1)
    }

    @Test func undoBringsTheScriptBackToItsPlace() throws {
        let (config, record, clean) = try store()
        defer { clean() }
        for text in ["first", "second", "third"] { config.recordBriefing(record(text, nil)) }
        let all = config.history
        let taken = config.forget(text: "second", audioFilePath: nil)
        #expect(config.history.count == 2)
        config.putBack(taken)
        #expect(config.history == all)
    }
}
