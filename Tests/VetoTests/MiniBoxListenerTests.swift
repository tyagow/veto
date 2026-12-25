import Foundation
import os
import Testing
@testable import MiniBoxCore

@Suite("Escuta: fim da frase")
struct MiniBoxPauseFinderTests {
    /// Loudness each 50 ms, with the words at that moment.
    private func run(_ steps: [(seconds: Double, level: Double, words: String)], _ finder: inout MiniBoxPauseFinder) -> [(MiniBoxPauseFinder.Found, Double)] {
        var time = 0.0, found: [(MiniBoxPauseFinder.Found, Double)] = []
        for step in steps {
            let end = time + step.seconds
            while time < end - 0.001 {
                if let one = finder.hear(level: step.level, words: step.words, at: time) { found.append((one, time)) }
                time += 0.05
            }
        }
        return found
    }

    @Test("silence is not a sentence")
    func silence() { var finder = MiniBoxPauseFinder(); #expect(run([(10, 0.2, "")], &finder).isEmpty) }

    @Test("the pause comes 0.8 s after the voice")
    func pause() throws {
        var finder = MiniBoxPauseFinder()
        let first = try #require(run([(1, 0.2, ""), (2, 0.6, "oi"), (1.5, 0.2, "oi")], &finder).first)
        #expect(first.0 == .pause && abs(first.1 - 3.75) < 0.12, "\(first)")
    }

    @Test("a breath in the middle does not cut")
    func breath() { var finder = MiniBoxPauseFinder(); #expect(run([(1, 0.2, ""), (1, 0.6, "eu"), (0.5, 0.2, "eu"), (1, 0.6, "eu quero")], &finder).isEmpty) }

    @Test("with music the words say when it ended")
    func music() throws {
        var finder = MiniBoxPauseFinder()
        let found = run([(1, 0.2, ""), (1, 0.7, "oi"), (4, 0.7, "oi tudo bem")], &finder)
        #expect(found.first?.0 == .end)
    }

    @Test("a sentence that stops at a small word waits", arguments: [("eu quero um site e", true), ("quero vender,", true), ("quero vender bicicletas", false), ("", false)])
    func open(text: String, expected: Bool) { #expect(MiniBoxPauseFinder.isOpen(text) == expected) }
}

private final class FakeHearing: MiniBoxHearing {
    let words: AsyncStream<String>
    let say: AsyncStream<String>.Continuation
    private let state = OSAllocatedUnfairLock(initialState: (level: 0.2, final: "", taken: 0, closed: 0, isHeld: false))
    init() { (words, say) = AsyncStream.makeStream() }
    var level: Double { state.withLock { $0.level } }
    var taken: Int { state.withLock { $0.taken } }
    var closed: Int { state.withLock { $0.closed } }
    func set(level: Double, final: String? = nil) { state.withLock { $0.level = level; if let final { $0.final = final } } }
    /// While held, the sentence is not given, so a slow machine cannot give it before the test looks at the words.
    func hold(_ isHeld: Bool) { state.withLock { $0.isHeld = isHeld } }
    func settle() async -> String {
        while state.withLock({ $0.isHeld }), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        return state.withLock { $0.final }
    }
    func next() { state.withLock { $0.taken += 1; $0.final = "" } }
    func close() async { state.withLock { $0.closed += 1 } }
}

@MainActor
@Suite("Ditado: a voz fica neste Mac")
struct MiniBoxDictationPrivacyTests {
    @Test("The sound is turned into text on this Mac, or not at all")
    func onDeviceOnly() throws {
        let request = try #require(MiniBoxVoiceDictationController.request(isOnDevice: true))
        #expect(request.requiresOnDeviceRecognition && request.shouldReportPartialResults)
        #expect(MiniBoxVoiceDictationController.request(isOnDevice: false) == nil)
    }

    @Test("A Mac that cannot do it says how to turn it on", arguments: MiniBoxVoiceLanguage.allCases)
    func refusal(language: MiniBoxVoiceLanguage) {
        let message = MiniBoxVoiceDictationController.notOnThisMac(language)
        #expect(message.contains(language.displayName) && message.contains("Ajustes do Sistema → Teclado") && !message.contains("\u{2014}"))
    }
}

@MainActor
@Suite("Escuta: do começo ao fim", .serialized)
struct MiniBoxListenerTests {
    /// The time is only for a failure: with the whole suite on a busy Mac, 5 s passed before the first words.
    private func wait(_ seconds: Double = 60, until isDone: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end { if isDone() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
        return isDone()
    }

    @Test("a sentence is given once, and stop closes the microphone")
    func sentence() async {
        let ear = FakeHearing(), listener = MiniBoxListener { _ in ear }
        var given: [String] = []
        listener.onSentence = { given.append($0) }
        listener.start()
        #expect(listener.state == .starting)
        #expect(await wait { listener.state == .listening })
        ear.hold(true)
        ear.set(level: 0.7, final: "quero vender bicicletas")
        ear.say.yield("quero vender")
        #expect(await wait { listener.words == "quero vender" && listener.level > 0.5 })
        #expect(given.isEmpty)
        ear.set(level: 0.2)
        ear.hold(false)
        #expect(await wait { !given.isEmpty })
        #expect(given == ["quero vender bicicletas"] && ear.taken == 1 && listener.words.isEmpty)
        listener.stop()
        #expect(listener.state == .off)
        #expect(await wait { ear.closed == 1 })
    }

    @Test("stop while it starts leaves no open microphone")
    func early() async {
        let ear = FakeHearing(), listener = MiniBoxListener { _ in try? await Task.sleep(for: .milliseconds(60)); return ear }
        listener.start()
        listener.stop()
        #expect(await wait { ear.closed == 1 })
        #expect(listener.state == .off)
    }

    @Test("a problem says what it is, and the microphone that went away too")
    func problem() async {
        let denied = MiniBoxListener { _ in throw MiniBoxListener.Problem.microphoneDenied }
        denied.start()
        #expect(await wait { denied.state == .failed(.microphoneDenied) })
        #expect(MiniBoxListener.Problem.microphoneDenied.settings != nil)
        let ear = FakeHearing(), listener = MiniBoxListener { _ in ear }
        listener.start()
        #expect(await wait { listener.state == .listening })
        ear.say.finish()
        #expect(await wait { listener.state == .failed(.stopped) && ear.closed == 1 })
    }
}
