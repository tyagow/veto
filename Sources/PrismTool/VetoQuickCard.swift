import SwiftUI
import MiniBoxCore

/// Native speech reports UTF-16 offsets. Prepared audio only reports elapsed time.
struct VetoSentences {
    let text: String
    let lines: [(start: Int, text: String)]

    init(_ text: String) {
        self.text = text
        var lines: [(Int, String)] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, range, _, _ in
            guard let sentence, !sentence.isEmpty else { return }
            lines.append((range.lowerBound.utf16Offset(in: text), sentence))
        }
        self.lines = lines
    }

    func index(at offset: Int) -> Int {
        lines.lastIndex { $0.start <= offset } ?? 0
    }

    func fraction(for index: Int) -> Double {
        Double(lines[index].start) / Double(max(1, text.utf16.count))
    }
}

struct VetoQuickCard: View {
    @Bindable var model: ExplainSelectionCardModel
    var dismiss: () -> Void
    var ask: () -> Void
    var stop: () -> Void
    var read: () -> Void
    var chat: () -> Void
    @State private var dictation = MiniBoxVoiceDictationController()
    @State private var follower = VetoFollower()
    private var motion = VetoMotion()
    @Environment(\.colorScheme) private var scheme

    private var footer: VetoFooter {
        if model.isPlayer, let voice = model.voice {
            switch voice.state {
            case .idle, .generating, .error:
                return VetoFooter(VetoAction(L("Fechar"), perform: dismiss))
            default:
                let playing: Bool = if case .playing = voice.state { true } else { false }
                return VetoFooter(VetoAction([L("Pausar"), L("Continuar")], index: playing ? 0 : 1, perform: voice.togglePlayback),
                                  secondary: [VetoAction(L("Voltar uma frase")) { voice.stepSentence(-1) },
                                              VetoAction(L("Pular uma frase")) { voice.stepSentence(1) }])
            }
        }
        if model.isRunning { return VetoFooter(VetoAction(L("Parar"), perform: stop), isBusy: true, speed: VetoSpeedLabel(model.session?.turns.last?.speed)) }
        return VetoFooter(VetoAction(L("Entendi"), perform: dismiss), secondary: [
            VetoAction(L("Ler tudo"), perform: read), VetoAction(L("Ouvir")) {
                dictation.stopListening(commitFinal: false)
                model.open(asPlayer: true)
                model.prepareVoice()
            }, VetoAction(L("Conversar"), perform: chat)
        ])
    }

    @ViewBuilder private var audio: some View {
        if let voice = model.voice {
            switch voice.state {
            case .error(let message): VetoText(message, role: .body)
            case .generating(let status): VetoText(status, role: .body)
            default:
                let sentences = VetoSentences(voice.script ?? "")
                let current = voice.playingSentence(in: sentences)
                ScrollViewReader { reader in
                    VetoScroll("listen") {
                        VStack(alignment: .leading, spacing: 8) {
                            if let notice = voice.notice { VetoText(notice, role: .support, id: "listen.notice") }
                            ForEach(sentences.lines.indices, id: \.self) { i in
                                let active = current == i
                                VetoText(sentences.lines[i].text, role: .body, id: "sentence.\(i)")
                                    .foregroundStyle(active ? VetoTrace.onMark.color : VetoTrace.palette(scheme).ink.color)
                                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(active ? VetoTrace.palette(scheme).mark.color : .clear)
                                    .id(i)
                            }
                        }
                    }.onChange(of: current) { _, index in reader.scrollTo(index) }
                }
            }
        }
    }

    var body: some View {
        let source = model.session?.ingested.text ?? ""
        let badge = model.sourceBadge
        let label = badge.isEmpty ? L("Texto marcado") : badge.hasPrefix("No ") || badge.hasPrefix(L("No ")) ? badge : L("No ") + badge
        let context = if model.isPlayer, let voice = model.voice, let asset = voice.asset {
            L("\(VetoSentences(asset.record.script).lines.count) frases, \(Int(asset.durationSeconds.rounded())) segundos")
        } else { "“" + source + "”" }
        let header = VetoContextHeader(model.isPlayer ? L("Ouvir") : L("Explicar"), context: [(label, context)], close: dismiss)
        VetoSheet(.pequena, header: header, footer: footer) { _ in
            if model.isPlayer {
                audio
            } else {
                VStack(spacing: 10) {
                    VetoScroll("explain") {
                        if let error = dictation.state.errorMessage {
                            VetoText(error, role: .support, id: "microphone.error")
                        }
                        if let error = model.session?.turns.last?.error {
                            VetoText(error, role: .body)
                        } else if model.latestAnswerText.isEmpty {
                            VStack(alignment: .leading, spacing: 20) {
                                VetoBusy(L("Lendo…"), role: .body, id: "reading")
                                VetoGhostLines(3)
                            }
                        } else {
                            VetoWriting(model.latestAnswerText, isWriting: model.isRunning) { text, isFresh in
                                let markdown = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
                                VetoText(Text((markdown ?? AttributedString(text)).fresh(isFresh, VetoTrace.palette(scheme).focus.color)), role: .body, id: "answer")
                                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            }
                            .background(VetoFollowTail(follower))
                        }
                    }
                    .overlay(alignment: .bottomTrailing) { VetoFollowPill(follower, isWriting: model.isRunning) }
                    .onChange(of: model.session?.turns.last?.id, initial: true) { if model.isRunning { follower.goToEnd() } }
                    .onChange(of: model.isRunning, initial: true) {
                        follower.isStill = motion.animation == nil
                        follower.write(model.isRunning)
                    }
                    VetoField(dictation.state.isListening ? L("Escutando") : L("Perguntar"), text: $model.draft,
                              voice: dictation) {
                        if dictation.state.isListening { dictation.stopListening(commitFinal: false) }
                        ask()
                    }
                }
            }
        } place: { _ in EmptyView() }
        .onDisappear {
            follower.detach()
            if dictation.state.isListening { dictation.stopListening(commitFinal: false) }
        }
    }
}
