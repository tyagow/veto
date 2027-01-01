import AVFoundation
import Foundation
import Testing
@testable import MiniBoxCore
@testable import PrismTool

@MainActor
struct SpokenTimesTests {
    private static let text = "The lease is fair. It renews by itself, 90 days before it ends. Ask for 30 days."
    private static let subtitles = """
    1
    00:00:00,050 --> 00:00:01,500
    The lease is fair.

    2
    00:00:01,500 --> 00:00:08,000
    It renews by itself, 90 days before it ends.

    3
    00:00:08,000 --> 00:00:10,000
    Ask for 30 days.

    """

    @Test func readsTheSubtitles() {
        let times = SpokenTimes(subtitles: Self.subtitles, text: Self.text)
        #expect(times.marks.map(\.offset) == [0, 19, 64])
        #expect(times.marks.map(\.second) == [0.05, 1.5, 8])
        let old = SpokenTimes(subtitles: "WEBVTT\r\n\r\n00:00:01.500 --> 00:00:02.000\r\nIt\r\n\r\n", text: Self.text)
        #expect(old.marks.map(\.offset) == [19] && old.marks.map(\.second) == [1.5])
        #expect(SpokenTimes(subtitles: "nothing", text: Self.text).marks.isEmpty)
    }

    @Test func goesBothWays() {
        let times = SpokenTimes(subtitles: Self.subtitles, text: Self.text), length = Self.text.utf16.count
        for mark in times.marks {
            #expect(times.second(at: mark.offset, length: length, duration: 10) == mark.second)
            #expect(times.offset(at: mark.second, length: length, duration: 10) == mark.offset)
        }
        #expect(times.offset(at: 0, length: length, duration: 10) == 0)
        #expect(times.offset(at: 10, length: length, duration: 10) == length)
        #expect(times.offset(at: 99, length: length, duration: 10) == length)
    }

    @Test func travelsInsideTheAudio() {
        let times = SpokenTimes(subtitles: Self.subtitles, text: Self.text), sound = Data([0xFF, 0xF3, 0x64, 0xC4, 1, 2, 3])
        let audio = times.written(into: sound)
        #expect(SpokenTimes(audio: audio) == times)
        #expect(audio.suffix(sound.count) == sound)
        #expect(audio.range(of: Data("lease".utf8)) == nil)
        #expect(times.written(into: audio) == audio)
        #expect(SpokenTimes(audio: sound) == nil && SpokenTimes(audio: Data()) == nil && SpokenTimes(audio: audio.prefix(30)) == nil)
        #expect(SpokenTimes(marks: []).written(into: sound) == sound)
    }

    /// The letters alone put the third sentence at 7.7 s and the second at 2.3 s.
    @Test func sentencesFollowTheVoice() async throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let sentences = VetoSentences(Self.text), engine = SpeechEngine()
        try #require(sentences.lines.count == 3)
        let audio = SpokenTimes(subtitles: Self.subtitles, text: Self.text).written(into: Data([1, 2, 3]))
        let voice = ExplainCardVoiceController(engine: engine, config: AudioBriefConfigStore(defaults: defaults),
                                               synthesizeAudio: { _, _, _ in .init(data: audio, fileURL: nil, durationSeconds: 10) })
        defer { voice.dismiss() }
        voice.generate(text: Self.text, turnID: nil, session: ChatCoordinator.blank(), direct: true, autoplay: true)
        await voice.generation?.value
        try #require(voice.script == Self.text && voice.ownsPlayback)
        voice.stepSentence(1)
        #expect(abs(engine.progress - 0.15) < 0.001)
        #expect(voice.playingSentence(in: sentences) == 1)
        voice.seek(0.78)
        #expect(voice.playingSentence(in: sentences) == 1)
        voice.stepSentence(1)
        #expect(abs(engine.progress - 0.8) < 0.001)
        #expect(voice.playingSentence(in: sentences) == 2)
    }

    /// Only by hand: asks the service of Microsoft. SPOKEN_TIMES=1
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SPOKEN_TIMES"] == "1")) func realVoice() async throws {
        let text = "Oi! A Helena quer renovar com a Orbe. A taxa cai de 2,9% para 2,3%, e não precisamos fazer nada do nosso lado. Falta a multa: R$ 3.700."
        let audio = try await NeuralVoiceSynthesizer.shared.synthesizeEdgeNeural(text: text, voiceID: "pt-BR-AntonioNeural")
        let times = try #require(SpokenTimes(audio: audio)), head = try #require(audio.range(of: Data([0xFF, 0xF3])))
        let length = try AVAudioPlayer(data: audio).duration, bare = try AVAudioPlayer(data: Data(audio[head.lowerBound...])).duration
        print("TIMES", times.marks, VetoSentences(text).lines.map(\.start), length, bare)
        #expect(abs(length - bare) < 0.05)
        #expect(times.marks.count >= 3)
    }
}
