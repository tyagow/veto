import AppKit
import MiniBoxCore
import SwiftUI

extension PresentationStageModel {
    /// While the reader asks, the buttons below act on the question.
    func askingFooter(isSmall: Bool = false) -> VetoFooter {
        let titles = [L("Perguntar"), L("Parar"), L("Tentar de novo")]
        // What is written waits for its turn, so the button sends it even while another answer is coming.
        let stops = asking.isRunning && asking.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var secondary = [VetoAction(L("Continuar na conversa"), perform: askReading)]
        if !isSmall, let turn = asking.answered { secondary.append(VetoAction(L("Copiar resposta", use: "answer")) { self.take(self.copied(turn), L("Resposta copiada")) }) }
        return VetoFooter(VetoAction(isSmall ? Array(titles.prefix(2)) : titles, index: stops ? 1 : asking.canRetry && !isSmall ? 2 : 0) {
            if stops { self.asking.stop() } else { self.submitQuestion() }
        }, secondary: secondary)
    }
}

/// The questions and their answers, over the lower part of the reading. The list behind it does not move, and its size
/// does not follow the words, so nothing shifts while an answer arrives.
struct VetoAskingPanel: View {
    let model: PresentationStageModel
    /// The whole place of the reading.
    let area: CGSize
    /// The small sheet has no room for both.
    var isWhole = false

    init(model: PresentationStageModel, area: CGSize, isWhole: Bool = false) {
        self.model = model
        self.area = area
        self.isWhole = isWhole
    }

    /// With the original on the page the proof is there, so the panel holds only the words and leaves more of the list in sight.
    static func height(_ model: PresentationStageModel, _ area: CGSize, _ metrics: MiniBoxScaleMetrics) -> CGFloat {
        let most = model.showsProof ? 440 * metrics.text : .infinity
        return min(area.height, most, max(340 * metrics.text, area.height * 0.55)).rounded()
    }

    /// How much of the list is behind the panel, so its last line can still be scrolled into view.
    static func covered(_ model: PresentationStageModel, _ area: CGSize, _ metrics: MiniBoxScaleMetrics) -> CGFloat {
        model.asking.isOpen ? height(model, area, metrics) : 0
    }

    var body: some View {
        if model.asking.isOpen { VetoAskingPage(model: model, area: area, isWhole: isWhole) }
    }
}

private struct VetoAskingPage: View {
    let model: PresentationStageModel
    let area: CGSize
    let isWhole: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.vetoWait) private var wait
    private var motion = VetoMotion()
    @FocusState private var isFocused: Bool
    /// The page is solid from the first moment and only its words fade in, so they never cross the words of the list.
    @State private var hasEntered = false
    @State private var holder = VetoFieldWindow.Holder()

    init(model: PresentationStageModel, area: CGSize, isWhole: Bool) {
        self.model = model
        self.area = area
        self.isWhole = isWhole
    }

    private var asking: VetoAsking { model.asking }
    private var palette: VetoTrace.Palette { VetoTrace.palette(scheme) }
    private var inset: CGFloat { isWhole ? 0 : 28 }
    private var isWide: Bool { min(area.width, 1080 * metrics.text) > 860 * metrics.text }

    private var height: CGFloat { isWhole ? area.height : VetoAskingPanel.height(model, area, metrics) }
    /// What is left for the open question under one line of the stack. It is kept even when the answer is short, so the
    /// question stays where it is while its answer grows or shrinks.
    private var room: CGFloat { max(0, height - (isWhole ? 0 : 44) - 16 - 60 * metrics.text - 40 * metrics.text) }

    /// The question before the open one stays in sight, so the reader sees that there is more above.
    private var top: Int? {
        guard let index = asking.turns.firstIndex(where: { $0.id == asking.shown }) else { return nil }
        return asking.turns[max(0, index - 1)].id
    }

    private var placeholder: String {
        if let last = asking.current { return last.isRunning ? L("Escreva a próxima pergunta") : L("Pergunte mais") }
        return model.currentTopic == nil ? L("Pergunte sobre este texto") : L("Pergunte sobre este tema")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: isWhole ? 0 : VetoTrace.sheetRadius)
        VStack(alignment: .leading, spacing: 16) {
            ScrollViewReader { proxy in
                VetoScroll("asking") {
                    VStack(alignment: .leading, spacing: 0) {
                        if asking.turns.isEmpty { start } else {
                            ForEach(asking.turns) { turn in
                                Group {
                                    if turn.id == asking.shown { open(turn) } else { closed(turn) }
                                }.id(turn.id)
                            }
                        }
                    }.padding(.bottom, 8)
                }
                .onChange(of: asking.shown) { if let top { proxy.scrollTo(top, anchor: .top) } }
                .onAppear {
                    if let top { proxy.scrollTo(top, anchor: .top) }
                    withAnimation(motion.animation) { hasEntered = true }
                }
                .opacity(hasEntered || wait != .live || motion.animation == nil ? 1 : 0)
            }
            VetoField(placeholder, text: Binding(get: { asking.draft }, set: { asking.draft = $0 }), focus: $isFocused)
                .background(VetoFieldWindow(holder: holder))
        }
        .padding(.horizontal, inset).padding(.top, isWhole ? 0 : 24).padding(.bottom, isWhole ? 0 : 20)
        .frame(maxWidth: .infinity).frame(height: height)
        .background(isWhole ? palette.background.color : palette.place.color, in: shape)
        .background(palette.background.color)
        .overlay { if !isWhole { shape.strokeBorder(palette.rule.color).allowsHitTesting(false) } }
        .contentShape(Rectangle())
        // The list goes under the page softly, so no letter is cut in half at its edge.
        .overlay(alignment: .top) {
            if !isWhole {
                LinearGradient(colors: [palette.background.color.opacity(0), palette.background.color], startPoint: .top, endPoint: .bottom)
                    .frame(height: 28).offset(y: -28).allowsHitTesting(false)
            }
        }
        .onAppear(perform: takeKeyboard)
        .onChange(of: asking.focusAsks) { takeKeyboard() }
        .onChange(of: model.deck.themes.count) { model.suggestQuestions() }
        .onChange(of: model.readSelection) { model.suggestQuestions() }
    }

    /// The page may appear before its field can take the keyboard, and SwiftUI may take it back a moment later. So this asks until the
    /// field holds it, which on a busy Mac can take seconds. Until then the letters go to the draft.
    private func takeKeyboard() {
        isFocused = true
        Task { @MainActor in
            var held = 0
            for turn in 0..<200 {
                guard asking.isOpen, turn < 40 || holder.view?.window != nil else { return }
                if let field = holder.view?.window?.firstResponder as? NSTextView, field.isEditable, isFocused || turn > 4 {
                    asking.placeCaret(in: field)
                    held += 1
                    if held > 3 { return }
                } else {
                    if held > 0 { (held, asking.needsCaret) = (0, true) }
                    if turn > 2 { holder.focusField() }
                }
                try? await Task.sleep(for: .milliseconds(turn < 40 ? 10 : 50))
            }
        }
    }

    // MARK: Before the first question

    private var start: some View {
        VStack(alignment: .leading, spacing: 0) {
            VetoText(L("O que você quer saber?"), role: .title, id: "asking.title").accessibilityAddTraits(.isHeader)
            VetoText(L("A resposta vem só deste texto, com o trecho que a prova."), role: .item, id: "asking.promise")
                .foregroundStyle(palette.quiet.color).fixedSize(horizontal: false, vertical: true).padding(.top, 6).padding(.bottom, 20)
            ForEach(Array(asking.suggestions.enumerated()), id: \.offset) { index, question in
                let isPicked = asking.picked == index
                Button { model.ask(question) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        VetoText(question, role: .item, id: "suggestion.\(index)", weight: .medium).fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(isPicked ? palette.focus.color : palette.ink.color)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: isPicked ? "return" : "arrow.up.right").vetoIcon(16, weight: .semibold)
                            .foregroundStyle(isPicked ? palette.focus.color : palette.quiet.color).frame(width: 24 * metrics.text)
                    }
                    .padding(.vertical, 15).frame(minHeight: 44).contentShape(Rectangle())
                    .overlay(alignment: .top) { palette.rule.color.frame(height: 1) }
                }
                .buttonStyle(VetoPress()).miniBoxIconLabel(name: L("Perguntar: ") + question).accessibilityAddTraits(isPicked ? .isSelected : [])
            }
        }
    }

    // MARK: One question

    private func closed(_ turn: VetoTurn) -> some View {
        Button { asking.show(turn.id) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VetoText(turn.question, role: .item, id: "asked.\(turn.id)").foregroundStyle(palette.quiet.color)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down").vetoIcon(15, weight: .semibold).foregroundStyle(palette.quiet.color).frame(width: 24 * metrics.text)
            }
            .padding(.vertical, 12).frame(minHeight: 44).contentShape(Rectangle())
            .overlay(alignment: .bottom) { palette.rule.color.frame(height: 1) }
        }.buttonStyle(VetoPress()).miniBoxIconLabel(name: L("Abrir a resposta: ") + turn.question)
    }

    private func open(_ turn: VetoTurn) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VetoText(turn.question, role: .item, id: "question.\(turn.id)", weight: .semibold).foregroundStyle(palette.focus.color)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            if model.showsProof {
                // The original is on the page and shows the words itself.
                answer(turn)
            } else if isWide {
                HStack(alignment: .top, spacing: 40) {
                    answer(turn).frame(maxWidth: .infinity, alignment: .leading)
                    // Its place is kept from the first moment, so the answer never changes its width.
                    proof(turn).frame(width: min(area.width, 1080 * metrics.text) * 0.4, alignment: .leading)
                }
            } else {
                answer(turn)
                proof(turn)
            }
        }
        .padding(.top, turn.id == asking.turns.first?.id ? 0 : 16).padding(.bottom, 20)
        .frame(maxWidth: .infinity, minHeight: turn.id == asking.turns.first?.id ? nil : room, alignment: .topLeading)
    }

    @ViewBuilder private func answer(_ turn: VetoTurn) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if turn.state == .waiting {
                VetoBusy(model.readingBusy ? L("Terminando a leitura antes de responder") : L("Procurando a resposta no texto"), role: .item, id: "asking.wait", speed: VetoSpeedLabel())
                VStack(alignment: .leading, spacing: 16) {
                    VetoGhost(width: 520, order: 1)
                    VetoGhost(width: 460, order: 2)
                    VetoGhost(width: 260, order: 3)
                }.padding(.top, 8)
            } else if case .failed(let reason) = turn.state {
                VetoText(reason, role: .title, id: "asking.error").fixedSize(horizontal: false, vertical: true)
            } else if turn.answer.outcome == .said {
                words(turn.answer.text)
                if turn.state == .stopped { note(L("Você parou esta resposta.")) }
            } else {
                VetoText(turn.answer.outcome == .unproven ? VetoTurn.unproven : turn.isPartial ? L("Não achei isso no texto.") : VetoTurn.absent, role: .title, id: "asking.absent")
                    .fixedSize(horizontal: false, vertical: true)
                if !turn.answer.text.isEmpty { words(turn.answer.text) }
                if turn.answer.outcome == .unproven { note(L("Por isso ela não aparece aqui.")) }
            }
            if turn.isRunning, turn.state != .waiting { VetoSpeedLabel() }
            if turn.isPartial, turn.state == .done { note(L("O texto é muito longo. Li as partes mais próximas da pergunta.")) }
        }
    }

    @ViewBuilder private func words(_ text: String) -> some View {
        if !text.isEmpty {
            VetoText(Text(MiniBoxMarkdownParser.inline(Self.unbroken(text))), role: .body, id: "asking.answer", source: text)
                .fixedSize(horizontal: false, vertical: true).lineSpacing(5).textSelection(.enabled)
        }
    }

    private func note(_ text: String) -> some View {
        VetoText(text, role: .item, id: "asking.note").foregroundStyle(palette.quiet.color).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: What proves it

    private func proof(_ turn: VetoTurn) -> some View {
        let isFound = !turn.answer.lines.isEmpty, isOver = !turn.isRunning
        let numbers = isFound ? turn.answer.lines : isOver ? [] : turn.nearest
        let title = !isFound ? L("Trecho mais próximo da pergunta") : turn.answer.outcome == .said ? L("No original") : L("O mais perto que ele chega")
        return VStack(alignment: .leading, spacing: 12) {
            if !numbers.isEmpty {
                VetoText(title, role: .caption, id: "asking.proof.title", weight: .semibold).foregroundStyle(palette.quiet.color)
                quote(numbers, for: turn.answer.outcome == .said ? turn.answer.text : "", isFound: isFound)
            } else if turn.isRunning {
                VetoGhost(width: 180, order: 2)
                VetoGhost(width: 360, order: 3)
                VetoGhost(width: 300, order: 4)
            } else if turn.state == .done, model.source?.lines.isEmpty == true, let picture = model.picture {
                VetoText(L("Lido da imagem"), role: .caption, id: "asking.proof.title", weight: .semibold).foregroundStyle(palette.quiet.color)
                Image(nsImage: picture).resizable().scaledToFit()
            }
        }
        .padding(.leading, 20).padding(.vertical, 2)
        .overlay(alignment: .leading) {
            if !numbers.isEmpty || turn.isRunning { (isFound && turn.answer.outcome == .said ? palette.focus : palette.rule).color.frame(width: 2).accessibilityHidden(true) }
        }
    }

    /// The exact words, with the amounts and dates of the answer marked in them.
    @ViewBuilder private func quote(_ numbers: [Int], for answer: String, isFound: Bool) -> some View {
        let lines = numbers.compactMap { n in model.source.flatMap { $0.lines.indices.contains(n - 1) ? $0.lines[n - 1] : nil } }
        if lines.contains(where: { $0.contains("|") }), let source = model.source {
            MiniBoxMarkdownView(markdown: source.excerpt(numbers), accent: palette.focus.color, ink: palette.ink.color, muted: palette.quiet.color)
                .environment(\.miniboxScale, metrics.scaledText(by: 1.3))
        } else {
            let values = VetoReadingScript([answer], columns: 200).facts.map(\.value)
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                VetoText(Text(marked(line, values)), role: .item, id: "asking.proof.\(index)", source: line)
                    .foregroundStyle(isFound ? palette.ink.color : palette.quiet.color)
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(3).textSelection(.enabled)
            }
        }
    }

    /// An amount stays on one line. The number of letters is the same.
    private static func unbroken(_ text: String) -> String { text.replacingOccurrences(of: "$ ", with: "$\u{A0}") }

    private func marked(_ line: String, _ values: [String]) -> AttributedString {
        let marks = VetoMarkFinder.locate(values, in: line).map { line.distance(from: line.startIndex, to: $0.lowerBound)..<line.distance(from: line.startIndex, to: $0.upperBound) }
        let line = Self.unbroken(line)
        var text = AttributedString(line)
        for mark in marks {
            let from = line.index(line.startIndex, offsetBy: mark.lowerBound), to = line.index(line.startIndex, offsetBy: mark.upperBound)
            guard let range = Range(from..<to, in: text) else { continue }
            text[range].backgroundColor = palette.mark.color
            text[range].foregroundColor = VetoTrace.onMark.color
        }
        return text
    }
}

/// Sits behind the field, to know its window and its place there.
private struct VetoFieldWindow: NSViewRepresentable {
    @MainActor final class Holder {
        weak var view: NSView?

        func focusField() {
            guard let view, let window = view.window, let root = window.contentView else { return }
            let place = view.convert(view.bounds, to: nil)
            var queue = [root]
            while let next = queue.popLast() {
                if let field = next as? NSTextField, field.isEditable, place.intersects(field.convert(field.bounds, to: nil)) {
                    window.makeFirstResponder(field)
                    return
                }
                queue += next.subviews
            }
        }
    }
    let holder: Holder
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        holder.view = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { holder.view = view }
}
