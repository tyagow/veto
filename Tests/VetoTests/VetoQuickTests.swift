import SwiftUI
import Testing
@testable import MiniBoxPresentation
@testable import MiniBoxCore
@testable import MiniBoxRefine
@testable import PrismTool

extension VetoScreen {
    @MainActor func quickReading(_ defaults: UserDefaults, long: Bool = false) async -> ExplainSelectionCardModel {
        let model = ExplainSelectionCardModel()
        let session = ChatCoordinator.blank()
        let phrase = "Trocar para o Pátio dá prejuízo por 7 meses. Sair custa R$ 18.000."
        session.ingested = IngestedText(text: "A troca só compensa no 8º mês.", sourceAppName: "Mail", method: "Accessibility")
        session.turns = [.init(prompt: nil, markdown: long ? String(repeating: "**Orbe**\n\n" + phrase + "\n\n", count: 18) : phrase,
                               isRunning: false, tier: .quickSummary)]
        model.session = session
        model.sourceBadge = "No e-mail da Helena"
        model.open(asPlayer: self != .explicar)
        if model.isPlayer {
            let voice = VetoQuickTests.voice(defaults, engine: SpeechEngine())
            session.summaryVoice = voice
            voice.generate(text: VetoQuickTests.script, turnID: nil, session: session, direct: true, autoplay: true)
            await voice.generation?.value
            if self == .ouvirPausado { voice.togglePlayback() }
        }
        return model
    }

    @MainActor func light(_ defaults: UserDefaults) -> RefinePanelController {
        let controller = RefinePanelController(store: RefineStore(defaults: defaults))
        let state = controller.state
        state.prepare(with: MiniBoxCapturedSelection(text: "oi helena vou ver e falo", source: .selection, sourceAppName: "Mail",
                                                   sourceAppPID: 321, canPasteBack: true), defaultEngine: nil)
        state.activeTemplate = controller.store.template(forSlot: self == .slop ? 5 : 1)
        state.stage = .result
        state.outputText = self == .slop ? "Helena, respondo até sexta." : "Oi, Helena. Vou ver e te falo."
        if self == .trocado { state.delivery = .placed(321) }
        return controller
    }
}

@MainActor
struct VetoQuickTests {
    static let script = "Oi! A Helena quer renovar com a Orbe. A taxa cai de dois vírgula nove para dois vírgula três por cento e não precisamos fazer nada do nosso lado. Falta a multa."

    static func voice(_ defaults: UserDefaults, engine: SpeechEngine) -> ExplainCardVoiceController {
        let config = AudioBriefConfigStore(defaults: defaults)
        config.voiceProvider = .macOSNative
        return ExplainCardVoiceController(engine: engine, config: config)
    }

    private final class Microphone: VetoDictation {
        var state = MiniBoxVoiceDictationState.idle
        var onTranscript: (@MainActor (String, Bool) -> Void)?
        func startListening() { state = .listening }
        func stopListening(commitFinal: Bool) { state = .idle }
    }

    @Test func oneClickAndUndo() async {
        let mic = Microphone()
        let field = VetoField("Perguntar", text: .constant(""), voice: mic)
        field.toggleVoice()
        #expect(mic.state == .listening)
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let controller = VetoScreen.trocado.light(defaults)
        var target: pid_t?
        await controller.undoDelivery { pid in target = pid; return true }?.value
        #expect(target == controller.state.captured.sourceAppPID && target == 321)
        #expect(controller.state.delivery == nil)
    }

    @Test func sentenceNavigation() async throws {
        let script = Self.script, parts = VetoSentences(script)
        try #require(parts.lines.count == 4)
        // Prepared audio with different pauses and speaking speeds in each sentence.
        for (index, time) in [0.2, 1.6, 5.5, 9.5].enumerated() {
            let estimated = parts.index(at: Int(Double(script.utf16.count) * time / 10))
            #expect(abs(estimated - index) <= 1)
        }
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let engine = SpeechEngine(), session = ChatCoordinator.blank()
        let voice = Self.voice(defaults, engine: engine)
        defer { voice.dismiss() }
        voice.generate(text: script, turnID: nil, session: session, direct: true, autoplay: true)
        await voice.generation?.value
        try #require(voice.ownsPlayback && !voice.canSeek)
        voice.stepSentence(1)
        #expect(engine.currentText.hasPrefix(parts.lines[1].text))
        #expect(voice.playingSentence(in: parts) == 1)
        voice.togglePlayback()
        voice.stepSentence(-1)
        #expect(voice.playingSentence(in: parts) == 0 && engine.state == .paused)
        voice.togglePlayback()
        #expect(engine.currentText == script && engine.state == .speaking)
    }
}

extension VetoShiftTests {
    @Test func quickSheets() async throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var comparisons = 0, largest: CGFloat = 0
        for screen: VetoScreen in [.explicar, .ouvir, .ouvirPausado, .leve, .slop, .trocado] {
            let quick = [.explicar, .ouvir, .ouvirPausado].contains(screen)
            for long in screen == .explicar ? [false, true] : [false] {
                let model = quick ? await screen.quickReading(defaults, long: long) : nil
                defer { model?.voice?.dismiss() }
                for (w, h) in VetoSheetLayoutTests.screens {
                    for scale in VetoSheetLayoutTests.scales {
                        for dark in [false, true] {
                            try autoreleasepool {
                                let size = CGSize(width: w, height: h)
                                let controller = screen.light(defaults)
                                let window: VetoTestWindow
                                if let model {
                                    window = VetoTestWindow(ExplainSelectionCardView(model: model, onSubmitFollowUp: {}, onStop: {},
                                                                                   onOpenInChat: {}, onDismiss: {}),
                                                            screen: size, form: .pequena, scale: scale, dark: dark,
                                                            size: model.idealSize(scale: scale, visible: CGRect(origin: .zero, size: size)))
                                } else {
                                    window = VetoTestWindow(VetoLightSheet(controller: controller), screen: size, form: .pequena,
                                                            scale: scale, dark: dark)
                                }
                                defer { window.window.contentView = nil }
                                try window.transition { _ in }
                                try window.photo(screen.rawValue + (long ? "-longa" : ""))
                                if let voice = model?.voice {
                                    try window.transition { if $0 == 1 { voice.togglePlayback() } }
                                    try window.transition { if $0 == 1 { voice.togglePlayback() } }
                                } else if model == nil {
                                    try window.transition { if $0 == 1 { controller.state.delivery = screen == .trocado ? nil : .placed(321) } }
                                }
                                largest = max(largest, window.shift)
                                comparisons += window.comparisons
                            }
                            await Task.yield()
                        }
                    }
                }
            }
        }
        #expect(comparisons > 0)
        print("Rápido · trocar de estado: \(largest) pt · \(comparisons) comparações")
    }
}
