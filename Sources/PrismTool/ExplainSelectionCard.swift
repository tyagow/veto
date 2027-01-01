import AppKit
import AVFoundation
import Carbon.HIToolbox
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Layer 1 Placement Math (Cursor / Selection Anchored, Display Safe)

// The original borderless panel had no resize mask, limits or delegate. Its 440 × 392
// proposal and an unconstrained host never responded to an answer arriving in chunks.
// Keep AppKit in charge of the frame, with one proposal for initial placement and growth.
struct ExplainCardSizingEngine {
    static func size(sheetOn visible: CGRect, scale: CGFloat) -> CGSize {
        let size = VetoSheetForm.pequena.size(on: visible.size, text: scale)
        let margin = 2 * ExplainCardPlacement.screenMargin
        return CGSize(width: min(size.width, visible.width - margin), height: min(size.height, visible.height - margin))
    }

    static func size(sourceText: String, answerMarkdown: String, turnCount: Int, hasVoiceStrip: Bool,
                     isSourceExpanded: Bool, hasQuickActions: Bool, effectiveScale: CGFloat, visibleFrame: CGRect) -> CGSize {
        let source = sourceText.prefix(isSourceExpanded ? 10000 : 0)
        let answer = answerMarkdown.prefix(10000)
        let length = source.count + answer.count
        let structured = [source, answer].contains { $0.contains("~~~") || $0.contains("```") || $0.contains("|---") || $0.contains("| ---") }
        let large = structured || turnCount > 1 || length > 900
        let scale = max(0.8, effectiveScale)
        let width: CGFloat
        var height: CGFloat
        if large {
            width = min(700, 600 + CGFloat(length) / 18)
            height = 490 + CGFloat(max(0, length - 900)) / 5 + CGFloat(max(0, turnCount - 1)) * 86
        } else if length > 220 {
            width = 500 + CGFloat(length - 220) / 9
            height = 350 + CGFloat(length - 220) / 5
        } else {
            width = 444
            height = 240 + CGFloat(length) / 5
        }
        if hasQuickActions { height += 36 }
        if hasVoiceStrip { height += 52 }
        if isSourceExpanded { height += 80 }
        // On short answers most of the height belongs to controls that stay the same size.
        let heightScale = !large && length <= 220 ? 1 + (scale - 1) * 0.4 : scale
        let minimum = ExplainCardPlacement.minimumSize
        let margin = ExplainCardPlacement.screenMargin * 2
        return CGSize(
            width: min(visibleFrame.width - margin, max(minimum.width, min((width * scale).rounded(), floor(visibleFrame.width * 0.62)))),
            height: min(visibleFrame.height - margin, max(minimum.height, min((height * heightScale).rounded(), floor(visibleFrame.height * 0.74))))
        )
    }

    static func growth(from frame: CGRect, toward size: CGSize, visible: CGRect, hasUserResized: Bool,
                       minimum: CGSize = ExplainCardPlacement.minimumSize) -> CGRect {
        guard !hasUserResized, size.width - frame.width >= 36 || size.height - frame.height >= 36 else { return frame }
        return fit(topLeft: CGPoint(x: frame.minX, y: frame.maxY),
                   size: CGSize(width: max(frame.width, size.width), height: max(frame.height, size.height)), visible: visible, minimum: minimum)
    }

    /// The quick chat grown in place: room for a long conversation, still a card over the app that was in front.
    static func largeSize(effectiveScale: CGFloat, visibleFrame: CGRect) -> CGSize {
        let scale = max(0.8, effectiveScale), margin = ExplainCardPlacement.screenMargin * 2
        return CGSize(width: min(visibleFrame.width - margin, (780 * scale).rounded()),
                      height: min(visibleFrame.height - margin, floor(visibleFrame.height * 0.86)))
    }

    static func fit(topLeft: CGPoint, size: CGSize, visible: CGRect, minimum: CGSize = ExplainCardPlacement.minimumSize) -> CGRect {
        MiniBoxWindowPlacement.clamp(CGRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height),
                                     into: visible, minimum: minimum, margin: ExplainCardPlacement.screenMargin)
    }
}

struct ExplainCardGeometryStore {
    enum Context: String { case selection, clipboard, quick, player }
    struct Geometry: Codable {
        var manualSize: CGSize?
        var fontZoomStep = 0
        var lastOriginOffset: CGPoint?

        mutating func resetSize() {
            manualSize = nil
            lastOriginOffset = nil
        }

        func initialFrame(anchored: CGRect, visible: CGRect, selectionRect: CGRect?,
                          minimum: CGSize = ExplainCardPlacement.minimumSize) -> CGRect {
            guard let offset = lastOriginOffset else { return anchored }
            let remembered = ExplainCardSizingEngine.fit(
                topLeft: CGPoint(x: visible.minX + offset.x, y: visible.maxY + offset.y),
                size: anchored.size, visible: visible, minimum: minimum)
            if let selectionRect, selectionRect.intersects(remembered) { return anchored }
            return remembered
        }
    }

    var defaults: UserDefaults = .standard

    func key(_ context: Context, display: CGRect) -> String {
        "minibox.prism.explain.\(context.rawValue).\(Int(display.width))x\(Int(display.height))"
    }

    func load(_ key: String) -> Geometry {
        guard let data = defaults.data(forKey: key),
              var geometry = try? JSONDecoder().decode(Geometry.self, from: data) else { return Geometry() }
        geometry.fontZoomStep = min(4, max(-2, geometry.fontZoomStep))
        return geometry
    }

    func save(_ geometry: Geometry, key: String) {
        defaults.set(try? JSONEncoder().encode(geometry), forKey: key)
    }
}

public enum ExplainCardPlacement {
    public static let minimumSize = CGSize(width: 360, height: 240)
    public static let screenMargin: CGFloat = 14

    public static func cardSize(scale: Double, availableVisibleFrame: CGRect) -> CGSize {
        ExplainCardSizingEngine.size(sourceText: "", answerMarkdown: "", turnCount: 0, hasVoiceStrip: false,
                                     isSourceExpanded: false, hasQuickActions: true, effectiveScale: scale,
                                     visibleFrame: availableVisibleFrame)
    }

    public static func resolveFrame(
        scale: Double,
        pointer: CGPoint,
        selectionRect: CGRect?,
        screens: [(frame: CGRect, visible: CGRect)]
    ) -> (screenIndex: Int, frame: CGRect)? {
        guard !screens.isEmpty else { return nil }
        let fallbackIdx = MiniBoxWindowPlacement.screenIndex(for: pointer, frames: screens.map(\.frame)) ?? 0
        let chosenIdx: Int
        if let sel = selectionRect,
           sel.origin.x.isFinite, sel.origin.y.isFinite,
           sel.width.isFinite, sel.height.isFinite,
           sel.width >= 1, sel.height >= 1,
           let selIdx = MiniBoxWindowPlacement.screenIndex(for: CGPoint(x: sel.midX, y: sel.midY), frames: screens.map(\.frame)),
           screens[selIdx].frame.intersects(sel),
           sel.width < screens[selIdx].frame.width * 0.85,
           sel.height < screens[selIdx].frame.height * 0.70 {
            chosenIdx = selIdx
        } else {
            chosenIdx = fallbackIdx
        }
        let size = cardSize(scale: scale, availableVisibleFrame: screens[chosenIdx].visible)
        return MiniBoxWindowPlacement.nearSelectionOrCursor(
            size: size,
            pointer: pointer,
            selectionRect: selectionRect,
            screens: screens,
            minimum: minimumSize,
            margin: screenMargin
        )
    }
}

// MARK: - The session carries the same player from the card into Chat.

public struct ExplainCardVoiceAsset: Equatable, Sendable {
    public let record: AudioBriefRecord
    public let audioData: Data?
    public let audioFileURL: URL?
    public let durationSeconds: Double
    public let sourceTurnID: UUID?
    public let sourceTextFingerprint: String
    /// When each sentence is said, for an audio that knows it.
    let times: SpokenTimes?

    init(record: AudioBriefRecord, audioData: Data?, audioFileURL: URL?, durationSeconds: Double, sourceTurnID: UUID?, sourceTextFingerprint: String) {
        self.record = record
        self.audioData = audioData
        self.audioFileURL = audioFileURL
        self.durationSeconds = durationSeconds
        self.sourceTurnID = sourceTurnID
        self.sourceTextFingerprint = sourceTextFingerprint
        times = (audioData ?? audioFileURL.flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }).flatMap(SpokenTimes.init(audio:))
    }
}

public enum ExplainCardVoiceState: Equatable, Sendable {
    case idle
    case generating(status: String)
    case ready(ExplainCardVoiceAsset)
    case playing(ExplainCardVoiceAsset, progress: Double, elapsedSeconds: Double)
    case paused(ExplainCardVoiceAsset, progress: Double, elapsedSeconds: Double)
    case error(message: String)
}

@MainActor @Observable
public final class ExplainCardVoiceController {
    typealias Generate = @MainActor (String, AudioBriefConfigStore) async throws -> AudioBriefGenerationResult
    typealias Synthesize = @MainActor (String, String, AudioBriefConfigStore) async throws -> SpeechEngine.PreparedAudioResult

    private let engine: SpeechEngine
    let config: AudioBriefConfigStore
    private let generateBrief: Generate
    private let synthesizeAudio: Synthesize
    let ownerID = "prism.explain.\(UUID().uuidString)"
    public var keepAudioOnDismiss = false
    private var phase: ExplainCardVoiceState = .idle
    /// The options row is open, in a card or a conversation that does not always show it.
    var showsOptions = false
    var showsScript = false
    /// Why the person hears the text itself and not a summary.
    private(set) var notice: String?
    private var hasPlayed = false
    private var isCondensing = false
    @ObservationIgnored private var request: (text: String, turnID: UUID?, autoplay: Bool)?
    @ObservationIgnored private weak var session: PrismCardSession?
    @ObservationIgnored private var previousAsset: ExplainCardVoiceAsset?
    @ObservationIgnored private(set) var generation: Task<Void, Never>?

    init(engine: SpeechEngine = .shared, config: AudioBriefConfigStore = .shared,
         generateBrief: Generate? = nil, synthesizeAudio: Synthesize? = nil) {
        self.engine = engine
        self.config = config
        self.generateBrief = generateBrief ?? { text, config in
            let generator = AudioBriefGenerator.shared
            do {
                return try await generator.generateBriefing(from: text, endpointURL: config.endpointURL,
                    targetSeconds: config.targetSeconds, rate: config.rate, languageMode: config.languageMode)
            } catch AudioBriefGeneratorError.serverUnreachable {
                try Task.checkCancellation()
                return generator.makeFallbackBriefing(from: text, targetSeconds: config.targetSeconds,
                                                       rate: config.rate, languageMode: config.languageMode)
            } catch AudioBriefGeneratorError.localFailed(let message) {
                try Task.checkCancellation()
                return Self.excerpt(text, config, because: message)
            }
        }
        self.synthesizeAudio = synthesizeAudio ?? { text, language, config in
            try await engine.prepareNeuralAudio(text: text, language: language, config: config)
        }
    }

    var asset: ExplainCardVoiceAsset? {
        if case .ready(let asset) = phase { return asset }
        return nil
    }

    var showsStrip: Bool { phase != .idle }
    var ownsPlayback: Bool { engine.activeOwnerID == ownerID }
    var isVoiceActive: Bool { generation != nil || ownsPlayback }
    /// The audio played and nothing plays now.
    var hasEnded: Bool { hasPlayed && asset != nil && !isVoiceActive }
    var script: String? { asset.map(\.record.script) }
    /// The private AI still works on the summary, and the text itself can already be read.
    var canReadNow: Bool { generation != nil && isCondensing }
    var languageCode: String { asset?.record.languageCode ?? config.languageMode.resolveLanguageCode(for: request?.text ?? "") }
    var canSeek: Bool {
        guard config.voiceProvider != .macOSNative, let asset else { return false }
        return asset.audioData != nil || asset.audioFileURL != nil
    }

    func stopPlayback() {
        if ownsPlayback { engine.stop() }
    }

    func cancelGeneration() {
        guard let generation else { return }
        generation.cancel()
        self.generation = nil
        phase = previousAsset.map(ExplainCardVoiceState.ready) ?? .idle
        previousAsset = nil
    }

    public var state: ExplainCardVoiceState {
        guard let asset, engine.activeOwnerID == ownerID else { return phase }
        let elapsed = engine.totalDurationSeconds > 0 ? engine.currentTimeSeconds : engine.progress * asset.durationSeconds
        switch engine.state {
        case .speaking: return .playing(asset, progress: engine.progress, elapsedSeconds: elapsed)
        case .paused: return .paused(asset, progress: engine.progress, elapsedSeconds: elapsed)
        default: return phase
        }
    }

    func needsUpdate(text: String, turnID: UUID?) -> Bool {
        guard let asset, !text.isEmpty else { return false }
        return asset.sourceTurnID != turnID || asset.sourceTextFingerprint != String(text.hashValue)
    }

    /// `direct` reads the words as they are, without the private AI. `reusing` reads the same script again, with another voice.
    func generate(text: String, turnID: UUID?, session: PrismCardSession, direct: Bool = false, autoplay: Bool = false,
                  reusing script: AudioBriefGenerationResult? = nil) {
        guard !session.isEphemeral else { return }
        cancelGeneration()
        stopPlayback()
        hasPlayed = false
        if script == nil { notice = nil }
        nativeStart = 0
        pausedStart = nil
        request = (text, turnID, autoplay)
        self.session = session
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else {
            phase = .error(message: L("Selecione um texto ou aguarde a resposta."))
            return
        }
        previousAsset = asset
        isCondensing = script == nil && !direct
        phase = .generating(status: isCondensing ? L("Preparando resumo…") : L("Preparando voz…"))
        generation = Task { @MainActor in
            defer {
                if !Task.isCancelled {
                    generation = nil
                    previousAsset = nil
                }
            }
            do {
                try Task.checkCancellation()
                let result = if let script { script } else if direct { Self.direct(source, config) } else { try await generateBrief(source, config) }
                try Task.checkCancellation()
                isCondensing = false
                guard !result.script.isEmpty else { throw AudioBriefGeneratorError.emptyResponse }
                if script == nil { notice = result.notice }
                var audio: SpeechEngine.PreparedAudioResult?
                if config.voiceProvider != .macOSNative {
                    phase = .generating(status: L("Preparando voz…"))
                    audio = try await synthesizeAudio(result.script, result.languageCode, config)
                    try Task.checkCancellation()
                    guard audio?.data.isEmpty == false else { throw NeuralVoiceError.emptyAudio }
                }
                let record = AudioBriefRecord(sourceAppName: session.ingested.sourceAppName, originalText: source,
                    script: result.script, languageCode: result.languageCode, estimatedSeconds: result.estimatedSeconds,
                    usedFallback: result.usedFallback, modelLabel: result.modelID, audioFilePath: audio?.fileURL?.path)
                let duration = audio?.durationSeconds ?? Double(record.estimatedSeconds)
                // An anonymous conversation leaves nothing in the history.
                if !session.isEphemeral { config.recordBriefing(record) }
                let replacingFile = session.audioFilePath != nil
                session.audioFilePath = record.audioFilePath
                session.audioSummaryScript = record.script
                session.audioSummaryDurationSeconds = duration
                if let url = audio?.fileURL {
                    PrismSessionStore.shared.attachAudioFile(url, toSessionID: session.sessionID)
                } else if replacingFile, PrismSessionStore.shared.index.contains(where: { $0.id == session.sessionID }) {
                    session.persistToStore()
                }
                phase = .ready(ExplainCardVoiceAsset(record: record, audioData: audio?.data,
                    audioFileURL: audio?.fileURL, durationSeconds: duration,
                    sourceTurnID: turnID, sourceTextFingerprint: String(source.hashValue)))
                if autoplay {
                    Self.keep(session, script: record.script)
                    togglePlayback()
                }
            } catch {
                guard !Task.isCancelled else { return }
                phase = .error(message: L("Não foi possível preparar o áudio. \(SpeechEngine.plainReason(error))"))
            }
        }
    }

    static func excerpt(_ text: String, _ config: AudioBriefConfigStore, because reason: String) -> AudioBriefGenerationResult {
        var excerpt = direct(text, config)
        excerpt.notice = reason + L(" Este é o começo do texto original.")
        return excerpt
    }

    private static func direct(_ text: String, _ config: AudioBriefConfigStore) -> AudioBriefGenerationResult {
        AudioBriefGenerator.shared.makeFallbackBriefing(from: text, targetSeconds: config.targetSeconds,
                                                        rate: config.rate, languageMode: config.languageMode)
    }

    /// A text that was only heard has no answer to save it, so it enters the history here.
    private static func keep(_ session: PrismCardSession, script: String) {
        guard session.turns.isEmpty, !PrismSessionStore.shared.index.contains(where: { $0.id == session.sessionID }) else { return }
        session.title = PrismSessionRecord.deriveTitle(sourceText: session.ingested.text, firstMarkdown: script,
                                                       sourceAppName: session.ingested.sourceAppName, hasImage: false)
        if session.memory.summary.isEmpty { session.memory.summary = script }
        session.persistToStore()
    }

    // MARK: Changes while it plays

    func cycleSpeed() {
        config.speedPreset = config.speedPreset.next
        if ownsPlayback { engine.updateRate(config.rate) }
    }

    /// Another language needs another summary.
    func select(_ language: AudioBriefLanguageMode) {
        guard language != config.languageMode else { return }
        config.languageMode = language
        guard let session, let request, showsStrip else { return }
        generate(text: request.text, turnID: request.turnID, session: session, autoplay: request.autoplay || hasPlayed)
    }

    /// Another voice reads the same words.
    func respeak() {
        guard let session, let asset else { return }
        let record = asset.record
        generate(text: record.originalText, turnID: asset.sourceTurnID, session: session, autoplay: request?.autoplay == true || hasPlayed,
                 reusing: .init(script: record.script, languageCode: record.languageCode, estimatedSeconds: record.estimatedSeconds,
                                modelID: record.modelLabel ?? "", latencyMs: 0, usedFallback: record.usedFallback))
    }

    /// Does not wait for the private AI: reads the first words of the text now.
    func readNow() {
        guard let session, let request else { return }
        generate(text: request.text, turnID: request.turnID, session: session, direct: true, autoplay: true)
    }

    func copyScript() {
        guard let script else { return }
        MiniBoxTextBridge.copyToClipboard(script)
        ToastHUD.shared.show(title: L("Roteiro copiado"), symbolName: "doc.on.clipboard.fill", accent: MiniBoxTheme.signalGreen)
    }

    func copyAudio() {
        guard let record = asset?.record else { return }
        func copied(_ url: URL) {
            guard AudioBriefStorage.copyAudioFileToClipboard(url) else { return }
            ToastHUD.shared.show(title: L("Áudio MP3 copiado"), subtitle: L("Cole com ⌘V no Slack, WhatsApp ou Finder"),
                                 symbolName: "waveform.badge.plus", accent: MiniBoxTheme.signalGreen)
        }
        if let url = record.audioFileURL { return copied(url) }
        ToastHUD.shared.show(title: L("Preparando o MP3…"), symbolName: "waveform", accent: AudioBriefTheme.accent)
        Task {
            if let url = await engine.exportMP3File(for: record.script, language: record.languageCode, config: config) {
                config.attachAudioFile(url, toRecordID: record.id)
                copied(url)
            } else {
                ToastHUD.shared.show(title: L("Não foi possível criar o MP3"), subtitle: config.voiceProvider == .macOSNative
                                        ? L("A voz do Mac não cria arquivo. Escolha outra em Ajustes › Voz") : L("Veja a voz em Ajustes › Voz"),
                                     symbolName: "exclamationmark.triangle.fill", accent: MiniBoxTheme.signalAmber)
            }
        }
    }

    func restore(_ url: URL, session: PrismCardSession) {
        guard !showsStrip, let player = try? AVAudioPlayer(contentsOf: url) else { return }
        let record = config.history.first { $0.audioFilePath == url.path } ??
            AudioBriefRecord(sourceAppName: session.ingested.sourceAppName, originalText: session.ingested.text,
                script: session.audioSummaryScript ?? "", languageCode: config.languageMode.resolveLanguageCode(for: session.ingested.text),
                estimatedSeconds: Int(player.duration.rounded()), audioFilePath: url.path)
        session.audioSummaryScript = record.script
        session.audioSummaryDurationSeconds = player.duration
        self.session = session
        let sourceTurn = session.turns.last { $0.markdown.trimmingCharacters(in: .whitespacesAndNewlines) == record.originalText }
        phase = .ready(ExplainCardVoiceAsset(record: record, audioData: nil, audioFileURL: url,
            durationSeconds: player.duration, sourceTurnID: sourceTurn?.id, sourceTextFingerprint: String(record.originalText.hashValue)))
    }

    private var nativeStart = 0
    private var pausedStart: Int?

    func playingSentence(in sentences: VetoSentences) -> Int {
        if canSeek {
            let progress = ownsPlayback ? engine.progress : hasEnded ? 1.0 : 0
            let length = sentences.text.utf16.count
            if let asset, let times = asset.times {
                // A player lands a little before the second it is asked for.
                return sentences.index(at: times.offset(at: progress * asset.durationSeconds + 0.03, length: length, duration: asset.durationSeconds))
            }
            return sentences.index(at: Int((Double(length) * progress).rounded()))
        }
        let word = ownsPlayback ? engine.activeCharacterRange?.location ?? 0 : 0
        return sentences.index(at: pausedStart ?? (nativeStart + word))
    }

    func stepSentence(_ direction: Int) {
        guard let script else { return }
        let sentences = VetoSentences(script)
        let next = playingSentence(in: sentences) + direction
        guard sentences.lines.indices.contains(next) else { return }
        if canSeek {
            guard let asset, let times = asset.times, asset.durationSeconds > 0 else { return seek(sentences.fraction(for: next)) }
            return seek(times.second(at: sentences.lines[next].start, length: sentences.text.utf16.count, duration: asset.durationSeconds) / asset.durationSeconds)
        }
        let offset = sentences.lines[next].start
        if case .paused = state { pausedStart = offset } else { speakFrom(offset) }
    }

    private func speakFrom(_ offset: Int) {
        guard let record = asset?.record else { return }
        nativeStart = offset
        pausedStart = nil
        hasPlayed = true
        let text = (record.script as NSString).substring(from: offset)
        engine.speak(text: text, language: record.languageCode, provider: .macOSNative,
                     voiceID: config.resolvedVoiceID(for: record.languageCode, provider: .macOSNative),
                     rate: config.rate, ownerID: ownerID)
    }

    func togglePlayback() {
        guard let asset else { return }
        if let pausedStart { return speakFrom(pausedStart) }
        if engine.activeOwnerID == ownerID {
            engine.togglePlayPause()
            return
        }
        let record = asset.record
        hasPlayed = true
        if let data = asset.audioData ?? asset.audioFileURL.flatMap({ try? Data(contentsOf: $0, options: .mappedIfSafe) }) {
            engine.playPreparedAudio(data: data, text: record.script, language: record.languageCode,
                                     config: config, ownerID: ownerID)
        } else if asset.audioFileURL == nil {
            speakFrom(0)
        } else {
            phase = .error(message: L("O arquivo de áudio não está disponível."))
            return
        }
        if let error = engine.lastError { phase = .error(message: error) }
    }

    func seek(_ fraction: Double) {
        guard canSeek else { return }
        if engine.activeOwnerID != ownerID { togglePlayback() }
        if engine.activeOwnerID == ownerID { engine.seek(toFraction: fraction) }
    }

    func dismiss() {
        guard !keepAudioOnDismiss else { return }
        cancelGeneration()
        stopPlayback()
        phase = .idle
        hasPlayed = false
        showsOptions = false
        showsScript = false
    }
}

/// The bar of the spoken summary, with its options and script under it when they are open.
struct ExplainVoicePanel: View {
    @Environment(\.miniboxScale) private var metrics
    let voice: ExplainCardVoiceController
    var retry: (() -> Void)?
    var hasNewAnswer = false

    var body: some View {
        VStack(spacing: metrics.space(6)) {
            ExplainVoiceBar(voice: voice, retry: retry, hasNewAnswer: hasNewAnswer)
            if voice.asset != nil, let notice = voice.notice {
                Text(notice).font(metrics.font(.caption)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            if voice.showsOptions { ExplainVoiceOptions(voice: voice) }
            if voice.showsScript, let script = voice.script {
                ExplainVoiceScript(script: script).frame(height: metrics.controlHeight(ExplainCardSizingEngine.scriptHeight(script) - 10))
            }
        }
    }
}

struct ExplainVoiceBar: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme
    let voice: ExplainCardVoiceController
    var retry: (() -> Void)?
    var hasNewAnswer = false
    var isPlayer = false
    private var palette: MiniBoxTheme.ExplainCardPalette { .init(scheme) }

    var body: some View {
        HStack(spacing: metrics.space(8)) {
            switch voice.state {
            case .idle:
                if isPlayer, let retry {
                    playButton(L("Ouvir resumo"), symbol: "play.fill", action: retry)
                    Text(L("Ouvir resumo")).foregroundStyle(palette.accent.color)
                    Spacer()
                }
            case .generating(let status):
                Image(systemName: "waveform").foregroundStyle(palette.accent.color)
                Text(status).lineLimit(1)
                Spacer()
                ProgressView().controlSize(.small)
                if isPlayer, voice.canReadNow {
                    Button(L("Ler agora"), action: voice.readNow)
                        .buttonStyle(.plain).fixedSize().foregroundStyle(palette.accent.color)
                        .frame(minHeight: metrics.controlHeight(28))
                        .miniBoxTooltip(L("Não espera o resumo: lê o começo do texto"))
                }
                Button(L("Cancelar"), action: voice.cancelGeneration)
                    .buttonStyle(.plain).fixedSize()
                    .frame(minHeight: metrics.controlHeight(28))
            case .error(let message):
                Text(message).lineLimit(2).help(message)
                Spacer()
                if let retry {
                    Button(L("Tentar de novo"), action: retry).buttonStyle(.plain).fixedSize()
                        .frame(minHeight: metrics.controlHeight(28))
                }
            case .ready(let asset):
                controls(asset, playing: false, progress: 0, elapsed: 0)
            case .playing(let asset, let progress, let elapsed):
                controls(asset, playing: true, progress: progress, elapsed: elapsed)
            case .paused(let asset, let progress, let elapsed):
                controls(asset, playing: false, progress: progress, elapsed: elapsed)
            }
            if !isPlayer, voice.asset != nil {
                Button { voice.showsOptions.toggle() } label: {
                    Image(systemName: "slider.horizontal.3")
                        .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                        .background(voice.showsOptions ? palette.accent.color.opacity(0.15) : .clear, in: Circle())
                }
                .buttonStyle(.plain)
                .miniBoxIconLabel(name: voice.showsOptions ? L("Esconder opções do áudio") : L("Velocidade, voz e cópias"), side: .top)
            }
            if retry != nil, !isPlayer {
                Button { voice.keepAudioOnDismiss.toggle() } label: {
                    Image(systemName: voice.keepAudioOnDismiss ? "pin.fill" : "pin")
                        .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                        .background(voice.keepAudioOnDismiss ? palette.accent.color.opacity(0.15) : .clear, in: Circle())
                }
                .buttonStyle(.plain)
                .miniBoxIconLabel(name: voice.keepAudioOnDismiss ? L("Parar ao fechar") : L("Manter ao fechar"))
                .accessibilityValue(voice.keepAudioOnDismiss ? L("Ativado") : L("Desativado"))
            }
        }
        .font(metrics.font(11.5, weight: .medium))
        .foregroundStyle(palette.primary.color)
        .padding(.horizontal, metrics.space(9))
        .padding(.vertical, metrics.space(5))
        .background(palette.accent.color.opacity(0.10), in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control)))
    }

    @ViewBuilder private func controls(_ asset: ExplainCardVoiceAsset, playing: Bool, progress: Double, elapsed: Double) -> some View {
        playButton(playing ? L("Pausar") : L("Ouvir resumo"), symbol: playing ? "pause.fill" : "play.fill", action: voice.togglePlayback)
        if voice.ownsPlayback {
            Button(action: voice.stopPlayback) {
                Image(systemName: "stop.fill")
                    .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .miniBoxIconLabel(name: L("Parar áudio"), side: .top)
        }
        if hasNewAnswer, let retry {
            Button(action: retry) {
                Text(L("Ouvir nova resposta")).lineLimit(2).minimumScaleFactor(0.8)
                    .foregroundStyle(palette.accent.color)
            }
            .buttonStyle(.plain)
        } else {
            ViewThatFits(in: .horizontal) {
                Text(asset.record.usedFallback ? L("Trecho original") : L("Resumo em voz")).fixedSize()
                Image(systemName: "waveform")
            }
            .foregroundStyle(palette.accent.color)
        }
        GeometryReader { proxy in
            let bar = Capsule().fill(palette.rule)
                .overlay(alignment: .leading) {
                    Capsule().fill(palette.accent.color).frame(width: proxy.size.width * progress)
                }
                .frame(height: metrics.space(5))
                .frame(maxHeight: .infinity)
                .accessibilityLabel(L("Progresso"))
                .accessibilityValue("\(Int(progress * 100))%")
            if voice.canSeek {
                bar.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { gesture in
                        voice.seek(gesture.location.x / max(1, proxy.size.width))
                    })
                    .accessibilityAdjustableAction { direction in
                        voice.seek(progress + (direction == .increment ? 0.05 : -0.05))
                    }
            } else {
                bar.allowsHitTesting(false)
            }
        }
        .frame(minWidth: 32).frame(height: metrics.controlHeight(24))
        Text("\(clock(elapsed)) / \(clock(asset.durationSeconds))")
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1).foregroundStyle(palette.secondary.color)
    }

    private func playButton(_ name: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(metrics.iconFont(12, weight: .bold))
                .foregroundStyle(palette.surface.color)
                .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                .background(palette.accent.color, in: Circle())
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: name)
    }

    private func clock(_ seconds: Double) -> String {
        String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}

// MARK: - Observable State (Layer 1 Card)

@MainActor
@Observable
public final class ExplainSelectionCardModel {
    public var session: PrismCardSession?
    public var sourceBadge: String = ""
    public var draft: String = ""
    public var isSourceExpanded: Bool = false
    public var copiedAnswer: Bool = false
    public var focusFieldToken: Int = 0
    public var isPresented: Bool = false
    /// `⌥⇧L`: only the player, with the conversation one click away.
    private(set) var isPlayer = false
    private(set) var isTalking = false
    /// "Aumentar": the same conversation in a big card, in the same place.
    private(set) var isLarge = false
    /// The person moved or resized this card, so it stays until they close it.
    var wasPlaced = false
    /// Veto: only the person closes the card, never a click in another app.
    var staysOpen = false
    var autoClose = ExplainCardAutoClose()
    var context: ExplainCardGeometryStore.Context = .selection
    var sourceAppPID: pid_t?
    var canInsertAtCursor = false
    var capturedFromSelection = false
    var hasUserResized = false
    @ObservationIgnored var resizeStart: CGSize?

    func finishResize(at size: CGSize) -> Bool {
        defer { resizeStart = nil }
        guard let resizeStart,
              abs(size.width - resizeStart.width) >= 2 || abs(size.height - resizeStart.height) >= 2 else { return false }
        hasUserResized = true
        return true
    }
    private(set) var fontZoomStep = 0
    var zoomFactor: CGFloat { 1 + CGFloat(fontZoomStep) * 0.1 }
    func setZoom(_ step: Int) { fontZoomStep = max(-2, min(4, step)) }

    func open(asPlayer: Bool) {
        isPlayer = asPlayer
        isTalking = false
        isLarge = false
        wasPlaced = false
        autoClose = ExplainCardAutoClose()
    }

    /// The question field and the script use the same place, under the player.
    func talk(_ on: Bool) {
        isTalking = on
        if on {
            voice?.showsScript = false
            autoClose.stop()
        }
    }

    /// A big card is a conversation that the person works in, so a click outside no longer closes it.
    func enlarge(_ on: Bool) {
        isLarge = on
        hasUserResized = false
        if on { wasPlaced = true; autoClose.stop() }
    }

    func scriptChanged(isOpen: Bool) {
        guard isPlayer, isOpen else { return }
        isTalking = false
        autoClose.stop()
    }

    var minimumSize: CGSize { isPlayer ? ExplainCardSizingEngine.playerMinimum : ExplainCardPlacement.minimumSize }

    func closes(clickOnCardDisplay: Bool) -> Bool {
        !staysOpen && ExplainCardOutsideClick(isOnCardDisplay: clickOnCardDisplay, isPlayer: isPlayer, wasPlaced: wasPlaced,
                                hasAudio: voice?.isVoiceActive == true || voice?.showsOptions == true,
                                isTalking: !draft.isEmpty || (session?.turns.count ?? 0) > 1).closes
    }

    var voice: ExplainCardVoiceController? { session?.summaryVoice }
    var latestTurnID: UUID? { session?.turns.last?.id }
    var canUseAnswer: Bool {
        !isRunning && session?.turns.last?.error == nil && session?.turns.last?.isInterrupted != true && !latestAnswerText.isEmpty
    }
    var voiceSource: String {
        canUseAnswer ? latestAnswerText : session?.ingested.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    private var voiceTurnID: UUID? { canUseAnswer ? latestTurnID : nil }
    var hasNewAnswer: Bool {
        // While an answer is written the source is the captured text again, and nothing new can be heard.
        !isRunning && voice?.needsUpdate(text: voiceSource, turnID: voiceTurnID) == true
    }
    func prepareVoice() {
        guard let session, let voice else { return }
        if case .generating = voice.state { return }
        if voice.asset != nil && !hasNewAnswer {
            voice.togglePlayback()
        } else {
            voice.generate(text: voiceSource, turnID: voiceTurnID, session: session, autoplay: isPlayer)
        }
    }

    func idealSize(scale: CGFloat, visible: CGRect) -> CGSize {
        if isLarge, !isPlayer || isTalking {
            return ExplainCardSizingEngine.largeSize(effectiveScale: scale * zoomFactor, visibleFrame: visible)
        }
        return ExplainCardSizingEngine.size(sheetOn: visible, scale: scale * zoomFactor)
    }

    public init() {}

    public var isRunning: Bool {
        session?.isRunning == true
    }

    public var latestAnswerText: String {
        session?.turns.last?.markdown.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// What the card shows. The JSON of a brief never does: its sentence comes out as it arrives.
    var shownAnswerText: String {
        guard isRunning, let turn = session?.turns.last, PrismCalmBriefParser.isArriving(in: turn) else { return latestAnswerText }
        return PrismCalmBriefParser.arriving(turn.markdown)
    }

    /// The card draws one text, and not blocks: the signs of a list, of a title and of a quote would show as they are.
    static func withoutSigns(_ text: String) -> String {
        text.replacing(/(?m)^[ \t]*[-*][ \t]+/, with: "• ").replacing(/(?m)^[ \t]*(?:>|#{1,6})[ \t]+/, with: "")
    }

    public var sourceWordCount: Int {
        guard let text = session?.ingested.text else { return 0 }
        return text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    public var activeModelLabel: String? {
        guard let session else { return nil }
        for turn in session.turns.reversed() {
            if let metrics = turn.metrics, !metrics.isEmpty {
                return metrics
            }
        }
        return session.effectiveProfile.badgeLabel
    }
}

// MARK: - Layer 1 SwiftUI View (Calm/Glass Tokens Only)

enum ExplainCardPrompt: String {
    case shorten = "Encurtar"
    case translate = "Traduzir"

    var title: String {
        switch self { case .shorten: L("Encurtar"); case .translate: L("Traduzir") }
    }

    var instruction: String {
        switch self {
        case .shorten: return "Encurte a última resposta mantendo os pontos essenciais. Responda apenas com a versão curta."
        case .translate: return "Traduza a última resposta de forma natural. Se estiver em português, use inglês. Caso contrário, use português brasileiro. Retorne apenas a tradução."
        }
    }
}

struct ExplainSelectionCardView: View {
    @Environment(\.miniboxScale) private var metrics
    let model: ExplainSelectionCardModel
    let onSubmitFollowUp: () -> Void
    let onStop: () -> Void
    let onOpenInChat: () -> Void
    let onDismiss: () -> Void
    var onRead: () -> Void = {}

    var body: some View {
        VetoQuickCard(model: model, dismiss: onDismiss, ask: onSubmitFollowUp, stop: onStop, read: onRead, chat: onOpenInChat)
            .environment(\.miniboxScale, metrics.scaledText(by: model.zoomFactor))
    }
}

private final class ExplainSelectionPanel: NSPanel {
    var onOpenInMain: (() -> Void)?
    var onZoom: ((Int) -> Void)?
    var onCopy: (() -> Void)?
    var onInsert: (() -> Void)?
    var onVoice: (() -> Void)?

    init(contentRect: CGRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        hasShadow = true
        isMovableByWindowBackground = false
        becomesKeyOnlyIfNeeded = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        MiniBoxWindowPlacement.constrain(frameRect, in: self) { super.constrainFrameRect(frameRect, to: screen) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if mods == .command,
               event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter) {
                onOpenInMain?()
                return true
            }
            if mods == .command || mods == [.command, .shift] {
                switch event.charactersIgnoringModifiers {
                case "+", "=": onZoom?(1); return true
                case "-": onZoom?(-1); return true
                case "0": onZoom?(0); return true
                default: break
                }
                switch Int(event.keyCode) {
                case kVK_ANSI_Equal, kVK_ANSI_KeypadPlus: onZoom?(1)
                case kVK_ANSI_Minus, kVK_ANSI_KeypadMinus: onZoom?(-1)
                case kVK_ANSI_0, kVK_ANSI_Keypad0: onZoom?(0)
                case kVK_ANSI_C where mods.contains(.shift): onCopy?()
                case kVK_ANSI_V where mods.contains(.shift): onInsert?()
                case kVK_ANSI_L where mods.contains(.shift): onVoice?()
                default: return MiniBoxNonActivatingKeyHelper.handleStandardEditShortcut(event, from: self)
                    || super.performKeyEquivalent(with: event)
                }
                return true
            }
            if MiniBoxNonActivatingKeyHelper.handleStandardEditShortcut(event, from: self) {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
public final class ExplainSelectionCardController: NSObject, NSWindowDelegate {
    private let geometry = ExplainCardGeometryStore()
    private let engine: SpeechEngine
    private let config: AudioBriefConfigStore
    private var growthTask: Task<Void, Never>?
    public let model = ExplainSelectionCardModel()
    let chat: ChatCoordinator
    var onOpenMainWindow: ((CGPoint) -> Void)?
    var onRead: (() -> Void)?

    private var panel: ExplainSelectionPanel?
    private var keyMonitor: Any?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var closeTask: Task<Void, Never>?
    private weak var observedSession: PrismCardSession?

    private static var isRunningUnderTests: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil
            || env["SWIFT_TESTING_ENABLED"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    init(chat: ChatCoordinator, engine: SpeechEngine = .shared, config: AudioBriefConfigStore = .shared) {
        self.engine = engine
        self.config = config
        self.chat = chat
        super.init()
    }

    public var isVisible: Bool {
        model.isPresented
    }

    var isKeyCardActive: Bool { isVisible && panel?.isKeyWindow == true }

    func triggerVoiceSummary() { model.prepareVoice() }

    /// `⌥⇧L` and every "Ouvir" of the suite: the card as a small player that already plays. It never takes the keyboard,
    /// so the person can go on typing in the other app. `besideOrb` is for audio that did not start from a selection.
    func listen(
        to session: PrismCardSession,
        sourceBadge: String,
        near pointer: CGPoint,
        selectionRect: CGRect? = nil,
        capture: MiniBoxCapturedSelection? = nil,
        direct: Bool = false,
        besideOrb: Bool = false
    ) {
        present(session: session, sourceBadge: sourceBadge, near: pointer, selectionRect: selectionRect,
                context: .player, capture: capture, besideOrb: besideOrb)
        guard let voice = model.voice else { return }
        if voice.asset != nil { voice.togglePlayback() }
        else { voice.generate(text: model.voiceSource, turnID: nil, session: session, direct: direct, autoplay: true) }
    }

    /// The same text again: pause, or go on.
    func isListening(to text: String) -> Bool {
        model.isPresented && model.isPlayer && model.session?.ingested.text == text
    }

    func present(
        session: PrismCardSession,
        sourceBadge: String,
        near pointer: CGPoint,
        selectionRect: CGRect?,
        context: ExplainCardGeometryStore.Context = .selection,
        capture: MiniBoxCapturedSelection? = nil,
        besideOrb: Bool = false
    ) {
        let isPlayer = context == .player
        if let previous = observedSession {
            if previous !== session { previous.summaryVoice?.dismiss() }
            chat.panelClosed(previous)
        }
        if session.summaryVoice == nil {
            session.summaryVoice = ExplainCardVoiceController(engine: engine, config: config)
        }
        if let url = session.audioFileURL { session.summaryVoice?.restore(url, session: session) }
        model.context = context
        model.sourceAppPID = capture?.sourceAppPID
        model.capturedFromSelection = capture?.source == .selection
        model.canInsertAtCursor = capture?.canPasteBack == true && capture?.sourceAppPID != nil
        observedSession = session
        chat.panelOpened(session)

        model.open(asPlayer: isPlayer)
        model.session = session
        model.sourceBadge = sourceBadge
        model.draft = ""
        model.isSourceExpanded = false
        model.copiedAnswer = false
        model.isPresented = true
        model.focusFieldToken &+= 1

        guard !Self.isRunningUnderTests, NSApp != nil else { return }

        let screens = NSScreen.screens
        let frames = screens.map { (frame: $0.frame, visible: $0.visibleFrame) }
        let scale = MiniBoxDisplayScale.shared.metrics.text
        guard let placement = ExplainCardPlacement.resolveFrame(scale: scale, pointer: pointer,
                                                                selectionRect: selectionRect, screens: frames) else { return }
        let screen = screens[placement.screenIndex]
        let visible = screen.visibleFrame
        let saved = geometry.load(geometry.key(context, display: screen.frame))
        model.setZoom(saved.fontZoomStep)
        let manualSize = isPlayer ? nil : saved.manualSize
        model.hasUserResized = manualSize != nil
        let size = manualSize ?? model.idealSize(scale: scale, visible: visible)
        let anchored = MiniBoxWindowPlacement.nearSelectionOrCursor(size: size, pointer: pointer,
            selectionRect: selectionRect, screens: frames, minimum: model.minimumSize,
            margin: ExplainCardPlacement.screenMargin)?.frame ?? placement.frame
        let targetFrame = besideOrb
            ? AudioBriefOrbPlacement.frame(size: size, orbFrame: MiniBoxCenterActivity.shared.orbFrame,
                                           orbVisibleFrame: MiniBoxCenterActivity.shared.orbScreenVisibleFrame,
                                           pointer: pointer, screens: frames).frame
            : saved.initialFrame(anchored: anchored, visible: visible, selectionRect: selectionRect, minimum: model.minimumSize)

        let panel = panel ?? makePanel(frame: targetFrame)
        self.panel = panel
        setLimits(panel, screen: screen)
        panel.becomesKeyOnlyIfNeeded = isPlayer
        panel.setFrame(targetFrame, display: false)
        installMonitors()
        // Each monitor has its own Spaces. A card tied to one of them is lost when that monitor changes Space.
        panel.showInActiveSpaceWithoutSwitching(
            level: .statusBar,
            keepEverySpace: true,
            ignoresCycle: true,
            claimKey: !isPlayer
        )
        if isPlayer { watchEnd() }
    }

    /// Counts down after the audio, only while the player is open.
    private func watchEnd() {
        closeTask?.cancel()
        closeTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, let panel = self.panel, let voice = self.model.voice, self.model.isPlayer else { return }
                let isHeld = self.model.staysOpen && self.model.wasPlaced || panel.frame.contains(NSEvent.mouseLocation) || MiniBoxWindowDrag.shared.isMoving(panel)
                    || NSWorkspace.shared.isVoiceOverEnabled
                var countdown = self.model.autoClose
                let closes = countdown.step(0.25, delay: voice.config.closeAfterSeconds, hasEnded: voice.hasEnded, isHeld: isHeld)
                if countdown != self.model.autoClose { self.model.autoClose = countdown }
                if closes { return self.dismiss() }
            }
        }
    }

    private func toggleTalk() {
        model.talk(!model.isTalking)
        guard model.isTalking, let panel, !Self.isRunningUnderTests else { return }
        panel.makeKey()
        model.focusFieldToken &+= 1
    }

    private func toggleLarge() {
        model.enlarge(!model.isLarge)
        resizeToFit(force: true)
    }

    private func setLimits(_ window: NSWindow, screen: NSScreen) {
        let inset = ExplainCardPlacement.screenMargin
        window.minSize = model.minimumSize
        window.maxSize = screen.visibleFrame.insetBy(dx: inset, dy: inset).size
    }

    public func windowDidChangeScreen(_ notification: Notification) {
        guard let panel, let screen = panel.screen, model.isPresented else { return }
        setLimits(panel, screen: screen)
    }

    public func windowWillStartLiveResize(_ notification: Notification) {
        beginResize()
    }

    public func windowDidEndLiveResize(_ notification: Notification) {
        endResize()
    }

    private func beginResize() {
        model.resizeStart = panel?.frame.size
    }

    private func endResize() {
        guard let panel else { return }
        if model.finishResize(at: panel.frame.size) {
            remember(panel, moved: true, resized: true)
        } else {
            scheduleGrowth()
        }
    }

    private func remember(_ window: NSWindow, moved: Bool, resized: Bool = false) {
        if moved { model.wasPlaced = true }
        guard let screen = window.screen else { return }
        let key = geometry.key(model.context, display: screen.frame)
        var saved = geometry.load(key)
        if resized, !model.isPlayer { saved.manualSize = window.frame.size }
        saved.fontZoomStep = model.fontZoomStep
        if moved {
            saved.lastOriginOffset = CGPoint(x: window.frame.minX - screen.visibleFrame.minX,
                                             y: window.frame.maxY - screen.visibleFrame.maxY)
        }
        geometry.save(saved, key: key)
    }

    private func zoom(_ delta: Int) {
        model.setZoom(delta == 0 ? 0 : model.fontZoomStep + delta)
        if let panel { remember(panel, moved: false) }
        resizeToFit(force: !model.isRunning)
    }

    private func resetSize() {
        model.hasUserResized = false
        model.resizeStart = nil
        if let screen = panel?.screen {
            let key = geometry.key(model.context, display: screen.frame)
            var saved = geometry.load(key)
            saved.resetSize()
            geometry.save(saved, key: key)
        }
        resizeToFit(force: true)
    }

    // Coalesce the stream in short windows. A constantly arriving stream must still grow.
    private func scheduleGrowth() {
        guard model.isPresented, !model.hasUserResized, growthTask == nil else { return }
        growthTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(260)) } catch { return }
            self?.growthTask = nil
            self?.resizeToFit(force: false)
        }
    }

    private func drawerChanged() {
        if model.isPlayer { model.hasUserResized = false }
        resizeToFit(force: true)
    }

    private func resizeToFit(force: Bool) {
        guard model.isPresented, !model.hasUserResized, model.resizeStart == nil, let panel, let visible = panel.screen?.visibleFrame else { return }
        guard !MiniBoxWindowDrag.shared.isMoving(panel) else { scheduleGrowth(); return }
        let size = model.idealSize(scale: MiniBoxDisplayScale.shared.metrics.text, visible: visible)
        let frame = panel.frame
        let target = force
            ? ExplainCardSizingEngine.fit(topLeft: CGPoint(x: frame.minX, y: frame.maxY), size: size, visible: visible, minimum: model.minimumSize)
            : ExplainCardSizingEngine.growth(from: frame, toward: size, visible: visible, hasUserResized: model.hasUserResized,
                                             minimum: model.minimumSize)
        guard frame != target else { return }
        panel.setFrame(target, display: true)
    }

    private func copyAnswer() {
        guard model.canUseAnswer else { return }
        MiniBoxTextBridge.copyToClipboard(model.latestAnswerText)
        model.copiedAnswer = true
    }

    static func insertionText(_ turn: PrismConversationTurn) -> String {
        func plain(_ text: String) -> String {
            let content = text.replacingOccurrences(of: #"(?m)^#{1,6}[ \t]+"#, with: "", options: .regularExpression)
            guard let parsed = try? AttributedString(markdown: content,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return content }
            return String(parsed.characters)
        }
        return turn.segments.map { segment in
            switch segment {
            case .prose(let text): return plain(text)
            case .codeBlock(_, let code): return code
            case .table(let headers, let rows):
                return ([headers] + rows).map { $0.map(plain).joined(separator: "\t") }.joined(separator: "\n")
            case .visual(let artifact): return artifact.rawSource
            case .pendingMermaid: return ""
            }
        }.joined(separator: "\n\n")
    }

    private func insertAnswer() {
        guard model.canUseAnswer, model.canInsertAtCursor, let pid = model.sourceAppPID,
              let turn = model.session?.turns.last else { return }
        let text = Self.insertionText(turn)
        guard !text.isEmpty else { return }
        let collapse = model.capturedFromSelection
        Task {
            let inserted = await MiniBoxTextBridge.pasteIntoPreviousApp(text, targetPID: pid,
                collapseSelectionBeforePaste: collapse) { self.dismiss() }
            if !inserted { ToastHUD.shared.show(title: L("Não foi possível inserir. Resposta copiada."), symbolName: "doc.on.doc") }
        }
    }

    private func refineAnswer() {
        guard model.canUseAnswer else { return }
        if MiniBoxHandoff.shared.refineText(model.latestAnswerText, sourcePID: model.sourceAppPID, canPasteBack: model.canInsertAtCursor) {
            dismiss()
        }
    }

    func submitFollowUp(_ prompt: ExplainCardPrompt) {
        guard model.canUseAnswer else { return }
        submitFollowUp(prompt.instruction, displayPrompt: prompt.title)
    }

    public func submitFollowUp(_ rawText: String? = nil, displayPrompt: String? = nil) {
        let text = (rawText ?? model.draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let session = model.session else { return }
        if rawText == nil { model.draft = "" }
        model.copiedAnswer = false
        session.run(
            tier: session.chatMode.routingTier,
            instruction: text,
            displayPrompt: displayPrompt,
            useWebSearch: session.chatMode.usesLiveWebSearch,
            queueIfBusy: true
        )
    }

    public func stopGeneration() {
        model.session?.cancel()
    }

    public func openInMainChat() {
        guard let session = model.session else { return }
        let anchor = panel.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? NSEvent.mouseLocation
        // Transfer the live session, including any in-flight preparation and its playback owner.
        chat.show(session, in: chat.main)
        closePanel()
        chat.main.commandFocusTrigger += 1
        MiniBoxWindowPolicy.shared.recordInvocationPointer(anchor)
        onOpenMainWindow?(anchor)
    }

    public func dismiss() {
        model.voice?.dismiss()
        closePanel()
    }

    private func closePanel() {
        growthTask?.cancel()
        growthTask = nil
        closeTask?.cancel()
        closeTask = nil
        removeMonitors()
        model.isPresented = false
        model.resizeStart = nil
        if let observed = observedSession {
            chat.panelClosed(observed)
            observedSession = nil
        }
        panel?.orderOut(nil)
        model.session = nil
    }

    private func makePanel(frame: CGRect) -> ExplainSelectionPanel {
        let window = ExplainSelectionPanel(contentRect: frame)
        window.hidesOnDeactivate = false
        MiniBoxWindowShellHost.prepare(window, followSystemAppearance: true)
        window.delegate = self
        window.onOpenInMain = { [weak self] in self?.openInMainChat() }
        window.onCopy = { [weak self] in self?.copyAnswer() }
        window.onInsert = { [weak self] in self?.insertAnswer() }
        window.onVoice = { [weak self] in self?.triggerVoiceSummary() }
        window.onZoom = { [weak self] in self?.zoom($0) }
        let limit = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let begin: () -> Void = { [weak self] in self?.beginResize() }
        let resize: (CGRect) -> Void = { [weak window] frame in window?.setFrame(frame, display: true) }
        let end: (CGRect) -> Void = { [weak self] _ in self?.endResize() }
        func handle(_ edge: FluidResizeEdge) -> FluidResizeHandle {
            FluidResizeHandle(edge: edge, minSize: ExplainCardPlacement.minimumSize, maxSize: limit,
                              onBegin: begin, onResize: resize, onEnd: end)
        }
        let view = ExplainSelectionCardView(
            model: model,
            onSubmitFollowUp: { [weak self] in self?.submitFollowUp() },
            onStop: { [weak self] in self?.stopGeneration() },
            onOpenInChat: { [weak self] in self?.openInMainChat() },
            onDismiss: { [weak self] in self?.dismiss() },
            onRead: { [weak self] in self?.dismiss(); self?.onRead?() }
        )
        .fluidResizeHandles(edges: [.leading, .top, .bottom, .topLeading, .bottomLeading, .bottomTrailing],
            minSize: ExplainCardPlacement.minimumSize, maxSize: limit, showCornerGrip: false,
            onBegin: begin, onResize: resize, onEnd: end,
            onDoubleClickReset: { [weak self] in self?.resetSize() })
        .overlay(alignment: .topTrailing) { handle(.topTrailing).frame(width: 10, height: 10) }
        .overlay(alignment: .trailing) { handle(.trailing).frame(width: 4).padding(.top, 10).padding(.bottom, 22) }
        let host = NSHostingView(rootView: MiniBoxScaledRoot(view))
        host.sizingOptions = []
        window.contentView = host
        MiniBoxWindowDragInstaller.install(on: window, policy: MiniBoxWindowDragPolicy(onEnd: { [weak self] window in
            self?.remember(window, moved: true)
        }))
        return window
    }

    private func installMonitors() {
        removeMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.model.isPresented, self.panel?.isKeyWindow == true else { return event }
            if event.keyCode == UInt16(kVK_Escape) {
                self.dismiss()
                return nil
            }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if mods == .command,
               event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter) {
                self.openInMainChat()
                return nil
            }
            return event
        }

        let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: presses) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.model.isPresented, let panel = self.panel else { return }
                if !panel.frame.contains(NSEvent.mouseLocation) { self.clickedOutside(panel) }
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: presses) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.model.isPresented, let panel = self.panel else { return }
                if event.window !== panel { self.clickedOutside(panel) }
            }
            return event
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.returnToAMonitor() }
        }
    }

    private func clickedOutside(_ panel: NSPanel) {
        let frames = NSScreen.screens.map(\.frame)
        func display(_ point: CGPoint) -> Int? { MiniBoxWindowPlacement.screenIndex(for: point, frames: frames) }
        let isSame = display(NSEvent.mouseLocation) == display(CGPoint(x: panel.frame.midX, y: panel.frame.midY))
        if model.closes(clickOnCardDisplay: isSame) { dismiss() }
    }

    /// A monitor was turned off or moved: the card comes back whole to one that exists.
    private func returnToAMonitor() {
        guard let panel, model.isPresented else { return }
        let frame = MiniBoxWindowPlacement.fitOnScreens(panel.frame, minimum: model.minimumSize, margin: ExplainCardPlacement.screenMargin)
        if frame != panel.frame { panel.setFrame(frame, display: true) }
        if let screen = panel.screen { setLimits(panel, screen: screen) }
    }

    private func removeMonitors() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }
}
