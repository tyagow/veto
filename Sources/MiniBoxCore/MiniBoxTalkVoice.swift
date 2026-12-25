import AVFoundation
import Foundation
import Observation

/// The voice of a talk: says one short sentence at a time and can be stopped at any moment. The person chooses the voice.
/// When it fails it says why and stays silent: it never changes to another voice by itself.
@MainActor
@Observable
public final class MiniBoxTalkVoice {
    public enum Choice: String, CaseIterable, Identifiable, Sendable {
        case off, thalita, antonio, francisca, mac
        /// These also hear the person, and cost money.
        case bossa, tempo, gemini

        public var id: String { rawValue }
        public var title: String {
            switch self { case .off: L("Sem voz"); case .thalita: "Thalita (Edge)"; case .antonio: "Antônio (Edge)"; case .francisca: "Francisca (Edge)"; case .mac: L("Voz do Mac")
            case .bossa: L("Bossa, ao vivo (GPT-Live-1.2)"); case .tempo: L("Tempo, ao vivo (GPT-Live-1.2)"); case .gemini: L("Gemini Live 1, ao vivo") }
        }
        public var live: MiniBoxLiveService? { MiniBoxLiveService(rawValue: rawValue) }
        /// The voice of Microsoft Edge. Nil for the ones that stay on this Mac.
        public var edge: String? {
            switch self { case .thalita: "pt-BR-ThalitaMultilingualNeural"; case .antonio: "pt-BR-AntonioNeural"; case .francisca: "pt-BR-FranciscaNeural"; default: nil }
        }
        public var note: String {
            switch self {
            case .off: L("As respostas ficam só escritas.")
            case .mac: L("Fala neste Mac, sem internet. É mais robótica.")
            case .bossa, .tempo: L("Conversa sem esperar a vez. A sua voz e a conversa vão para a OpenAI. Cerca de US$ 3 por hora aberta.")
            case .gemini: L("Conversa, e você pode interromper. A sua voz e a conversa vão para o Google. Cerca de US$ 1 por hora.")
            default: L("Voz natural, pela internet. Só a frase que ele fala vai para a Microsoft. A sua voz e a sua tela não vão.")
            }
        }
    }

    public enum State: Equatable, Sendable { case silent, preparing, speaking }

    public typealias Synthesize = @Sendable (_ text: String, _ voice: String) async throws -> Data

    public private(set) var state = State.silent
    public private(set) var problem: String?
    public var choice: Choice { didSet { guard choice != oldValue else { return }; defaults.set(choice.rawValue, forKey: Self.key); problem = nil; stop() } }
    public var isOn: Bool { choice != .off }
    public var isBusy: Bool { state != .silent }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let synthesize: Synthesize
    @ObservationIgnored private let player: any MiniBoxTalkPlayer
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var request = 0
    @ObservationIgnored private var done: (() -> Void)?
    private static let key = "minibox.talk.voice"

    public init(defaults: UserDefaults = .standard, player: (any MiniBoxTalkPlayer)? = nil,
                synthesize: @escaping Synthesize = { try await NeuralVoiceSynthesizer.shared.synthesizeEdgeNeural(text: $0, voiceID: $1) }) {
        self.defaults = defaults
        self.player = player ?? MiniBoxSpeakerPlayer()
        self.synthesize = synthesize
        choice = defaults.string(forKey: Self.key).flatMap(Choice.init) ?? .off
    }

    /// Runs `done` once: when it ended, was stopped or failed. False when it has nothing to say or no voice.
    @discardableResult
    public func say(_ text: String, done: @escaping () -> Void = {}) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        stop()
        guard isOn, choice.live == nil, !text.isEmpty else { return false }
        self.done = done
        state = .preparing
        problem = nil
        let mine = request, edge = choice.edge
        work = Task { [weak self, synthesize] in
            do {
                let sound = if let edge { try await synthesize(text, edge) } else { nil as Data? }
                guard let self, self.request == mine, !Task.isCancelled else { return }
                self.state = .speaking
                try await self.player.play(sound, text: text)
                guard self.request == mine else { return }
            } catch {
                guard let self, self.request == mine, !Task.isCancelled else { return }
                self.problem = switch error {
                case NeuralVoiceError.edgeTTSUnavailable: L("Falta o programa edge-tts neste Mac. Escolha a voz do Mac.")
                default: L("A voz da Microsoft não respondeu. Confira a internet ou escolha a voz do Mac.")
                }
            }
            self?.end()
        }
        return true
    }

    public func stop() {
        request += 1
        work?.cancel()
        work = nil
        player.stop()
        end()
    }

    private func end() {
        state = .silent
        let last = done
        done = nil
        last?()
    }
}

/// Where the sound goes: the speakers, or nowhere in a test.
@MainActor
public protocol MiniBoxTalkPlayer: AnyObject {
    /// Returns when it ended. Without sound data, the Mac says the text itself.
    func play(_ sound: Data?, text: String) async throws
    func stop()
}

@MainActor
final class MiniBoxSpeakerPlayer: NSObject, MiniBoxTalkPlayer, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    private var player: AVAudioPlayer?
    private lazy var mac: AVSpeechSynthesizer = { let made = AVSpeechSynthesizer(); made.delegate = self; return made }()
    private var isMacUsed = false
    private var waiting: CheckedContinuation<Void, Never>?

    func play(_ sound: Data?, text: String) async throws {
        stop()
        if let sound {
            let player = try AVAudioPlayer(data: sound)
            player.delegate = self
            guard player.play() else { throw NeuralVoiceError.emptyAudio }
            self.player = player
        } else {
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == InterfaceLanguage.current.speechCode && !(InterfaceLanguage.current == .english && $0.voiceTraits.contains(.isNoveltyVoice)) }.max { $0.quality.rawValue < $1.quality.rawValue }
            isMacUsed = true
            mac.speak(utterance)
        }
        await withCheckedContinuation { waiting = $0 }
    }

    func stop() {
        player?.stop()
        player = nil
        if isMacUsed, mac.isSpeaking { mac.stopSpeaking(at: .immediate) }
        resume()
    }

    private func resume() { let last = waiting; waiting = nil; last?.resume() }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let which = ObjectIdentifier(player)
        Task { @MainActor in if self.player.map(ObjectIdentifier.init) == which { self.resume() } }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { Task { @MainActor in self.resume() } }
}
