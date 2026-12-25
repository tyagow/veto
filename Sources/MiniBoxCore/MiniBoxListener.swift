import AppKit
import AVFoundation
import Foundation
import Observation
import os
import Speech

/// Finds the end of a sentence in the loudness of the sound: the words come about a second late, so waiting for them to
/// stop would cut a thought in the middle. Pure, with the time given from outside.
public struct MiniBoxPauseFinder: Equatable, Sendable {
    public enum Found: Equatable, Sendable {
        /// The voice stopped: ask for the words.
        case pause
        /// It stayed quiet long enough, also for a sentence that seemed unfinished.
        case end
    }

    /// Long enough to breathe, short enough that the answer does not feel late.
    public var pause: TimeInterval = 0.8
    /// For a sentence that stops at "e" or "mas".
    public var longPause: TimeInterval = 2
    /// With music in the room it is never quiet. Then the words say it: none came for this long.
    public var stall: TimeInterval = 3
    private var floor = 0.0, loudUntil: TimeInterval?, wordsUntil: TimeInterval = 0, last: TimeInterval?, isAsked = false, words = ""
    private static let open: Set<String> = ["e", "ou", "mas", "que", "de", "do", "da", "dos", "das", "com", "para", "pra", "porque", "então", "tipo", "se", "quando", "o", "a", "os", "as", "um", "uma", "em", "no", "na", "por", "and", "or", "but", "the", "to", "of", "with"]

    public init() {}

    public var isSpeaking: Bool { loudUntil != nil }

    public mutating func hear(level: Double, words: String, at time: TimeInterval) -> Found? {
        // The floor is the noise of the room: it falls at once and rises slowly.
        floor = last.map { level < floor ? level : min(level, floor + 0.03 * (time - $0)) } ?? level
        last = time
        if level > floor + 0.13 { loudUntil = time; isAsked = false }
        if words != self.words { self.words = words; wordsUntil = time; if loudUntil == nil { loudUntil = time } }
        guard let loudUntil else { return nil }
        if !words.isEmpty, time - wordsUntil >= stall { return .end }
        if time - loudUntil >= longPause { return .end }
        if !isAsked, time - loudUntil >= pause { isAsked = true; return .pause }
        return nil
    }

    /// The sentence was taken, or the sound was not a voice.
    public mutating func begin() { loudUntil = nil; isAsked = false; words = "" }

    public static func isOpen(_ text: String) -> Bool {
        let bare = text.lowercased().filter { $0.isLetter || $0 == " " || $0 == "," }
        return bare.hasSuffix(",") || bare.filter { $0 != "," }.split(separator: " ").last.map { open.contains(String($0)) } ?? false
    }
}

/// Listens until it is told to stop and gives one sentence at a time. The sound is turned into words on this Mac and is
/// never saved or sent.
@MainActor
@Observable
public final class MiniBoxListener {
    public enum Problem: Error, Equatable, Sendable {
        case microphoneDenied, speechDenied, noMicrophone, notOnThisMac, modelMissing, stopped

        public var message: String {
            switch self {
            case .microphoneDenied: L("Falta a permissão do Microfone.")
            case .speechDenied: L("Falta a permissão de Reconhecimento de Fala.")
            case .noMicrophone: L("Não encontrei um microfone ligado.")
            case .notOnThisMac: L("Este Mac não entende a fala sem mandar o áudio para fora. Escreva no campo.")
            case .modelMissing: L("Falta baixar o modelo de fala da Apple para este idioma.")
            case .stopped: L("A escuta parou.")
            }
        }

        /// The page of the macOS settings that fixes it.
        public var settings: URL? {
            let page: String? = switch self { case .microphoneDenied: "Privacy_Microphone"; case .speechDenied: "Privacy_SpeechRecognition"; default: nil }
            return page.flatMap { URL(string: "x-apple.systempreferences:com.apple.preference.security?\($0)") }
        }
    }

    public enum State: Equatable, Sendable { case off, starting, listening, failed(Problem) }

    public private(set) var state = State.off
    /// The sentence being said now.
    public private(set) var words = ""
    /// How loud it is, from 0 to 1.
    public private(set) var level = 0.0
    public var language: MiniBoxVoiceLanguage
    /// The app is speaking: without this it would hear itself and answer its own words.
    public var isHeld = false { didSet { if isHeld != oldValue { words = ""; level = 0; ear?.next(); finder.begin() } } }
    @ObservationIgnored public var onSentence: (String) -> Void = { _ in }

    @ObservationIgnored private let hearing: @MainActor (MiniBoxVoiceLanguage) async throws -> any MiniBoxHearing
    @ObservationIgnored private var ear: (any MiniBoxHearing)?
    @ObservationIgnored private var finder = MiniBoxPauseFinder()
    @ObservationIgnored private var work: [Task<Void, Never>] = []
    @ObservationIgnored private var session = 0

    /// `hearing` makes the ear. Tests give one without a microphone.
    public init(language: MiniBoxVoiceLanguage = .ofInterface, hearing: (@MainActor (MiniBoxVoiceLanguage) async throws -> any MiniBoxHearing)? = nil) {
        self.language = language
        self.hearing = hearing ?? MiniBoxListener.microphone
    }

    public var isOn: Bool { state == .listening || state == .starting }

    public func start() {
        guard !isOn else { return }
        session += 1
        state = .starting
        let mine = session
        work.append(Task { [weak self, hearing, language] in
            do {
                let ear = try await hearing(language)
                guard let self, self.session == mine else { return await ear.close() }
                self.listen(to: ear, mine)
            } catch {
                guard let self, self.session == mine else { return }
                self.state = .failed(error as? Problem ?? .stopped)
            }
        })
    }

    /// Stops at once. What was not finished is dropped, or given as a sentence when `keepsWords`.
    public func stop(keepsWords: Bool = false) {
        let last = words
        session += 1
        close()
        state = .off
        if keepsWords, !last.isEmpty { onSentence(last) }
    }

    private func close() {
        work.forEach { $0.cancel() }
        work = []
        if let ear { Task { await ear.close() } }
        ear = nil
        finder = MiniBoxPauseFinder()
        words = ""
        level = 0
    }

    private func listen(to ear: any MiniBoxHearing, _ mine: Int) {
        self.ear = ear
        state = .listening
        work.append(Task { [weak self] in
            for await text in ear.words {
                guard let self, self.session == mine else { return }
                if !self.isHeld, self.words != text { self.words = text }
            }
            // The microphone went away, or the Mac slept.
            guard let self, self.session == mine else { return }
            self.session += 1
            self.close()
            self.state = .failed(.stopped)
        })
        work.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, self.session == mine, !Task.isCancelled else { return }
                if self.isHeld { continue }
                let now = ear.level, next = now * 0.6 + self.level * 0.4
                if abs(next - self.level) > 0.01 { self.level = next }
                guard let found = self.finder.hear(level: now, words: self.words, at: ProcessInfo.processInfo.systemUptime) else { continue }
                let sentence = await ear.settle()
                guard self.session == mine else { return }
                if self.isHeld { continue }
                if found == .pause, sentence.isEmpty || MiniBoxPauseFinder.isOpen(sentence) { continue }
                ear.next()
                self.finder.begin()
                self.words = ""
                if !sentence.isEmpty { self.onSentence(sentence) }
            }
        })
    }

    /// The microphone of this Mac with the engine that keeps the sound here.
    static func microphone(_ language: MiniBoxVoiceLanguage) async throws -> any MiniBoxHearing {
        guard await MiniBoxVoiceDictationController.requestMicrophoneAccess() else { throw Problem.microphoneDenied }
        let sound = try MiniBoxMicrophone.open()
        do {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *), SpeechTranscriber.isAvailable { return try await MiniBoxAnalyzerHearing(sound, language: language.rawValue) }
            #endif
            guard await MiniBoxVoiceDictationController.requestSpeechAuthorization() == .authorized else { throw Problem.speechDenied }
            return try MiniBoxRecognizerHearing(sound, language: language.rawValue)
        } catch {
            sound.close()
            throw error
        }
    }
}

/// Turns sound into the words of the sentence being said.
public protocol MiniBoxHearing: AnyObject, Sendable {
    /// The whole sentence again each time it grows. Ends when there is no more sound.
    var words: AsyncStream<String> { get }
    var level: Double { get }
    /// The voice stopped: the whole sentence, as sure as the engine can be.
    func settle() async -> String
    /// The sentence was taken: what comes now is a new one.
    func next()
    func close() async
}

/// Where the sound comes from: the microphone, or a file in a test.
public protocol MiniBoxSound: AnyObject, Sendable {
    var format: AVAudioFormat { get }
    var level: Double { get }
    func start(_ take: @escaping @Sendable (AVAudioPCMBuffer) -> Void, ended: @escaping @Sendable () -> Void) throws
    func close()
}

extension MiniBoxSound {
    /// From 0 to 1: 60 decibels under the loudest sound is silence.
    public static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum = 0.0
        for index in 0..<Int(buffer.frameLength) { let value = Double(samples[index * buffer.stride]); sum += value * value }
        return min(1, max(0, (20 * log10(max(sqrt(sum / Double(buffer.frameLength)), 1e-5)) + 60) / 60))
    }
}

/// The default microphone. Ends when the device changes, so the listener can say so.
public final class MiniBoxMicrophone: MiniBoxSound, @unchecked Sendable {
    /// The microphone every dictation of MiniBox uses. It never switches a Bluetooth headset to call quality by itself:
    /// with one as the default, another microphone is read (`MiniBoxMicrophoneChoice`) and no engine is made.
    public static func open() throws -> any MiniBoxSound {
        if let direct = try MiniBoxDeviceMicrophone() { return direct }
        return try MiniBoxMicrophone()
    }

    public let format: AVAudioFormat
    private let engine = AVAudioEngine()
    private let loud = OSAllocatedUnfairLock(initialState: 0.0)
    private let observer = OSAllocatedUnfairLock<NSObjectProtocol?>(uncheckedState: nil)

    init() throws {
        format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw MiniBoxListener.Problem.noMicrophone }
    }

    public var level: Double { loud.withLock { $0 } }

    public func start(_ take: @escaping @Sendable (AVAudioPCMBuffer) -> Void, ended: @escaping @Sendable () -> Void) throws {
        let loud = loud
        // The audio thread calls this: nothing here may belong to the main actor.
        engine.inputNode.installTap(onBus: 0, bufferSize: 2_048, format: format) { @Sendable buffer, _ in
            let now = Self.level(of: buffer)
            loud.withLock { $0 = now }
            take(buffer)
        }
        engine.prepare()
        do { try engine.start() } catch { throw MiniBoxListener.Problem.noMicrophone }
        let token = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { _ in ended() }
        observer.withLockUnchecked { $0 = token }
    }

    public func close() {
        if let token = observer.withLockUnchecked({ value in defer { value = nil }; return value }) { NotificationCenter.default.removeObserver(token) }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

#if compiler(>=6.2)
/// The engine of macOS 26: it only works on the Mac itself, with no time limit.
@available(macOS 26.0, *)
public final class MiniBoxAnalyzerHearing: MiniBoxHearing, @unchecked Sendable {
    public let words: AsyncStream<String>
    private let sound: any MiniBoxSound
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let spoken: AsyncStream<String>.Continuation
    private let heard = OSAllocatedUnfairLock(initialState: Heard())
    private var reader: Task<Void, Never>?

    private let fed = OSAllocatedUnfairLock(initialState: 0.0)

    /// The pieces that will not change, and the one that still can.
    struct Heard: Sendable {
        struct Piece: Sendable, Equatable { var text: String, end: Double }
        var sure: [Piece] = [], maybe = ""
        /// What came before this is in a sentence that was already given.
        var taken = 0.0
        var text: String { (sure.map(\.text).joined() + maybe).trimmingCharacters(in: .whitespacesAndNewlines) }

        mutating func hear(_ text: String, until end: Double, isSure: Bool) {
            guard end > taken else { return }
            if isSure { sure.append(Piece(text: text, end: end)); maybe = "" } else { maybe = text }
        }

        mutating func take() {
            taken = max(taken, sure.last?.end ?? 0)
            sure = []
            maybe = ""
        }
    }

    public init(_ sound: any MiniBoxSound, language: String) async throws {
        self.sound = sound
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else { throw MiniBoxListener.Problem.notOnThisMac }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        let has = await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
        if !has, await AssetInventory.status(forModules: [transcriber]) != .installed { throw MiniBoxListener.Problem.modelMissing }
        analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .lingering))
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber], considering: sound.format),
              let converter = MiniBoxSoundConverter(from: sound.format, to: format) else { throw MiniBoxListener.Problem.notOnThisMac }
        let (sounds, input) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(400))
        self.input = input
        (words, spoken) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))
        try await analyzer.prepareToAnalyze(in: format)
        try await analyzer.start(inputSequence: sounds)
        reader = Task { [heard, spoken] in
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters), end = CMTimeRangeGetEnd(result.range).seconds, isSure = result.isFinal
                    spoken.yield(heard.withLock { $0.hear(text, until: end, isSure: isSure); return $0.text })
                }
            } catch {}
            spoken.finish()
        }
        try sound.start({ [fed] buffer in
            guard let ready = converter.convert(buffer) else { return }
            input.yield(AnalyzerInput(buffer: ready))
            let seconds = Double(ready.frameLength) / ready.format.sampleRate
            fed.withLock { $0 += seconds }
        }, ended: { [spoken] in spoken.finish() })
    }

    public var level: Double { sound.level }

    public func settle() async -> String {
        let end = fed.withLock { $0 }
        try? await analyzer.finalize(through: CMTime(seconds: end, preferredTimescale: 48_000))
        // The last words arrive a moment after.
        for _ in 0..<20 where heard.withLock({ !$0.maybe.isEmpty }) { try? await Task.sleep(for: .milliseconds(20)) }
        let text = heard.withLock { $0.text }
        return text.contains { $0.isLetter || $0.isNumber } ? text : ""
    }

    public func next() {
        // Also replaces what is still on its way to the screen.
        spoken.yield(heard.withLock { $0.take(); return $0.text })
    }

    public func close() async {
        sound.close()
        input.finish()
        reader?.cancel()
        spoken.finish()
        await analyzer.cancelAndFinishNow()
    }
}
#endif

/// The older engine, only for a language that really runs on this Mac.
final class MiniBoxRecognizerHearing: MiniBoxHearing, @unchecked Sendable {
    let words: AsyncStream<String>
    private let sound: any MiniBoxSound
    private let recognizer: SFSpeechRecognizer
    private let spoken: AsyncStream<String>.Continuation
    private struct Run { var request: SFSpeechAudioBufferRecognitionRequest, task: SFSpeechRecognitionTask?, number: Int }
    private let run = OSAllocatedUnfairLock<Run?>(uncheckedState: nil)

    init(_ sound: any MiniBoxSound, language: String) throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.supportsOnDeviceRecognition else { throw MiniBoxListener.Problem.notOnThisMac }
        self.sound = sound
        self.recognizer = recognizer
        (words, spoken) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))
        begin()
        try sound.start({ [run] buffer in run.withLockUnchecked { $0?.request }?.append(buffer) }, ended: { [spoken] in spoken.finish() })
    }

    private let last = OSAllocatedUnfairLock(initialState: "")
    var level: Double { sound.level }

    func settle() async -> String {
        // Its words are about half a second late.
        try? await Task.sleep(for: .milliseconds(400))
        return last.withLock { $0 }
    }

    func next() { begin() }

    private func begin() {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        let (old, number) = run.withLockUnchecked { now in
            let old = now, number = (now?.number ?? 0) + 1
            now = Run(request: request, task: nil, number: number)
            return (old, number)
        }
        old?.request.endAudio()
        old?.task?.cancel()
        last.withLock { $0 = "" }
        let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self, self.run.withLockUnchecked({ $0?.number }) == number else { return }
            if let result {
                let text = result.bestTranscription.formattedString
                self.last.withLock { $0 = text }
                self.spoken.yield(text)
            }
            // It ends by itself after a silence. The listener goes on.
            if error != nil || result?.isFinal == true { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.again(after: number) } }
        }
        run.withLockUnchecked { if $0?.number == number { $0?.task = task } }
    }

    private func again(after number: Int) {
        if run.withLockUnchecked({ $0?.number }) == number { begin() }
    }

    func close() async {
        sound.close()
        let old = run.withLockUnchecked { value in defer { value = nil }; return value }
        old?.request.endAudio()
        old?.task?.cancel()
        spoken.finish()
    }
}

/// Only the thread of the sound uses it.
final class MiniBoxSoundConverter: @unchecked Sendable {
    private let converter: AVAudioConverter?, format: AVAudioFormat

    init?(from source: AVAudioFormat, to format: AVAudioFormat) {
        self.format = format
        if source == format { converter = nil; return }
        guard let made = AVAudioConverter(from: source, to: format) else { return nil }
        made.primeMethod = .none
        converter = made
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        // The buffer of the tap is used again by the system, so it is always copied.
        guard let converter else { return buffer.copy() as? AVAudioPCMBuffer }
        let room = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)) + 16
        guard let ready = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return nil }
        nonisolated(unsafe) var isGiven = false
        nonisolated(unsafe) let buffer = buffer
        var problem: NSError?
        converter.convert(to: ready, error: &problem) { _, status in
            if isGiven { status.pointee = .noDataNow; return nil }
            isGiven = true
            status.pointee = .haveData
            return buffer
        }
        return problem == nil && ready.frameLength > 0 ? ready : nil
    }
}
