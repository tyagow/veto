import MiniBoxCore
import SwiftUI

extension EnvironmentValues {
    /// The width of the list when something is beside it.
    @Entry var vetoListWidth: CGFloat? = nil
}

/// Where the original goes. It depends on the window and on the text, never on what is under the pointer, so nothing moves.
@MainActor
struct VetoProofPlan: Equatable {
    var list: CGFloat
    var beside: CGFloat?
    var below: CGFloat?
    let gap: CGFloat

    init(_ size: CGSize, text: CGFloat, for model: PresentationStageModel) {
        gap = 56 * text
        list = 1080 * text
        // Until the text is here, its place is the most likely one.
        guard model.wantsOriginalBeside, !model.isAtCore, model.source == nil || VetoProof.helps(model.source) else { return }
        guard Self.fits(size, text: text) else { return }
        if size.width >= 1300 * text {
            list = min(size.width * 0.64 - gap, 1400 * text)
            beside = min(size.width - list - gap, 1080 * text)
        } else {
            below = min(size.height * 0.34, 560 * text)
        }
    }

    static func fits(_ size: CGSize, text: CGFloat) -> Bool {
        size.width >= 1300 * text || size.height > size.width && size.height >= 1000 * text
    }

    /// What is left for the reading itself.
    func reading(_ size: CGSize, text: CGFloat) -> CGSize {
        CGSize(width: beside == nil ? size.width : list, height: size.height - (below.map { $0 + 20 * text } ?? 0))
    }
}

/// The list keeps its place and its size. The original has a place of its own from the start.
struct VetoProofBeside: ViewModifier {
    let model: PresentationStageModel
    let size: CGSize
    @Environment(\.miniboxScale) private var metrics

    func body(content: Content) -> some View {
        let plan = VetoProofPlan(size, text: metrics.text, for: model)
        // The wait already shows the text, with a light that reads it.
        let waits = model.readingTitle.isEmpty && model.readingBusy
        let shows = !waits && model.source != nil && (plan.beside ?? plan.below) != nil
        VStack(alignment: .leading, spacing: 20 * metrics.text) {
            HStack(alignment: .top, spacing: plan.gap) {
                content.environment(\.vetoListWidth, plan.beside == nil ? nil : plan.list)
                    .frame(maxWidth: waits ? .infinity : plan.list)
                    .frame(maxWidth: plan.beside == nil ? .infinity : nil)
                if shows, let width = plan.beside { VetoProofPane(model: model).frame(width: width) }
            }
            if shows, let height = plan.below {
                VetoProofPane(model: model).frame(height: height).frame(maxWidth: plan.list).frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: shows, initial: true) { _, shows in model.proofFocus.hasPlace = shows }
        .onChange(of: model.readSelection) { _, index in if let index { model.proofFocus.follow(index) } }
    }
}

/// Lights the line whose words are marked in the original.
struct VetoProofRow: ViewModifier {
    let model: PresentationStageModel
    let index: Int
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.vetoLayout) private var layout

    /// Between the number and the words, as wide as the number of the row.
    private var side: CGFloat {
        let points = VetoTextRole.title.points(form: .cheia, metrics: metrics, unit: layout?.unit ?? 1)
        return max(24 * metrics.text, points * 0.64 * CGFloat(String(index + 1).count)) + 6
    }

    func body(content: Content) -> some View {
        let lit = model.isLit(index)
        content
            // The same thread as in the original, so the two ends are seen as one.
            .overlay(alignment: .leading) {
                VetoProofThread(link: .now).frame(width: 3).padding(.vertical, 20).offset(x: side).opacity(lit ? 1 : 0).allowsHitTesting(false)
            }
            .accessibilityAddTraits(lit ? .isSelected : [])
            .onHover { if $0 { model.proofFocus.point(at: index) } }
    }
}

/// The original, quiet, with the words behind the line that the reader is on.
struct VetoProofPane: View {
    let model: PresentationStageModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.vetoWait) private var wait
    private var motion = VetoMotion()
    /// Where each passage is now. Only the next scroll reads it, so it draws nothing again.
    private final class Frames { var places: [Int: CGRect] = [:]; var height: CGFloat = 0 }
    @State private var frames = Frames()

    init(model: PresentationStageModel) { self.model = model }

    private struct Aim: Equatable { let line: Int; let near: ClosedRange<Int> }

    var body: some View {
        let palette = VetoTrace.palette(scheme), focus = model.proofFocus
        if let proof = model.proof {
            let unused: Int? = if model.readSelection == nil, model.askedProof == nil, case .unused(let turn) = focus.target, !proof.unused.isEmpty { proof.unused[turn % proof.unused.count] } else { nil }
            let evidence = unused == nil ? model.proofEvidence : nil
            let line = unused ?? evidence?.best
            let aim = line.map { Aim(line: $0, near: evidence?.near ?? $0...$0) }
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    VetoText(title(evidence),
                             role: .caption, id: "proof.title", weight: .semibold).lineLimit(1)
                    Spacer(minLength: 0)
                    if !proof.unused.isEmpty && !model.readingBusy && model.readSelection == nil && !model.asking.isOpen { left(proof.unused.count, isOn: unused != nil) }
                }.foregroundStyle(palette.quiet.color).frame(height: 44)
                ScrollViewReader { proxy in
                    VetoScroll("proof") {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(proof.passages) { passage in
                                VetoProofLine(passage: passage, marks: marks(passage.id, proof, evidence),
                                              state: state(passage.id, proof, evidence, unused), link: link(passage, proof, evidence))
                                    .onHover { inside in
                                        if inside { focus.line = passage.id } else if focus.line == passage.id { focus.line = nil }
                                    }
                                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("veto.proof")) } action: { frames.places[passage.id] = $0 }
                                    .onDisappear { frames.places[passage.id] = nil }
                            }
                        }.padding(.vertical, 6)
                    }
                    .coordinateSpace(name: "veto.proof")
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { frames.height = $0 }
                    .overlay(alignment: .top) { edge(palette, .top) }
                    .overlay(alignment: .bottom) { edge(palette, .bottom) }
                    .task(id: aim) {
                        await go(to: aim, proxy)
                    }
                }
            }
        }
    }

    private func title(_ evidence: VetoProof.Evidence?) -> String {
        guard let evidence else { return L("O seu texto") }
        if evidence.kind != .none, model.askedProof?.answer.outcome == .absent { return L("O mais perto que ele chega") }
        if evidence.kind == .none, let turn = model.askedProof {
            if turn.isRunning { return L("O mais perto da sua pergunta") }
            return turn.answer.outcome == .absent ? L("Não está no seu texto") : turn.answer.outcome == .unproven ? L("Sem prova no seu texto") : L("O seu texto")
        }
        return evidence.kind == .none ? L("Não está no seu texto") : evidence.kind == .cited ? L("Citado, sem palavras iguais") : L("O seu texto")
    }

    /// The marks change at once. The text only moves when they are out of sight, and only after the pointer rests.
    private func go(to aim: Aim?, _ proxy: ScrollViewProxy) async {
        guard let aim else { return }
        if wait == .live {
            try? await Task.sleep(for: .milliseconds(70))
            guard !Task.isCancelled else { return }
        }
        func sees(_ line: Int) -> Bool { frames.places[line].map { $0.minY >= 4 && $0.maxY <= frames.height - 4 } == true }
        if sees(aim.near.lowerBound) && sees(aim.near.upperBound) { return }
        withAnimation(wait == .live ? motion.animation : nil) { proxy.scrollTo(aim.line, anchor: UnitPoint(x: 0, y: 0.35)) }
    }

    private func marks(_ line: Int, _ proof: VetoProof, _ evidence: VetoProof.Evidence?) -> [Range<String.Index>] {
        if let marks = evidence?.marks[line] { return marks }
        // Pointing at a passage shows the words the reading took from it.
        return model.proofFocus.line == line && model.readSelection == nil ? proof.readers(of: line).flatMap { proof.themes[$0].marks[line] ?? [] } : []
    }

    private func state(_ line: Int, _ proof: VetoProof, _ evidence: VetoProof.Evidence?, _ unused: Int?) -> VetoProofLine.State {
        if model.proofFocus.line == line { return .on }
        if unused != nil { return proof.unused.contains(line) ? .on : .away }
        guard let evidence, evidence.kind != .none else { return .rest }
        return evidence.marks[line] == nil ? .away : .on
    }

    private func link(_ passage: VetoProof.Passage, _ proof: VetoProof, _ evidence: VetoProof.Evidence?) -> VetoProofLine.Link {
        if evidence?.marks[passage.id] != nil { return .now }
        if !proof.readers(of: passage.id).isEmpty { return .used }
        return passage.counts && !proof.themes.isEmpty && !model.readingBusy ? .unused : .none
    }

    /// How much the list does not say. A press goes through these passages, one by one.
    private func left(_ count: Int, isOn: Bool) -> some View {
        let title = count.formatted(.number.locale(InterfaceLanguage.current.locale)) + " " + (count == 1 ? L("trecho fora da lista") : L("trechos fora da lista"))
        return Button { next() } label: {
            HStack(spacing: 10) {
                VetoProofThread(link: .unused).frame(width: 3, height: 20 * metrics.text)
                VetoText(title, role: .caption, id: "proof.left").lineLimit(1)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(VetoPress()).foregroundStyle(isOn ? VetoTrace.palette(scheme).ink.color : VetoTrace.palette(scheme).quiet.color)
        .miniBoxIconLabel(name: L("Ver o que ficou fora da lista"))
    }

    private func next() {
        if case .unused(let turn) = model.proofFocus.target { model.proofFocus.target = .unused(turn + 1) } else { model.proofFocus.target = .unused(0) }
    }

    /// The text goes on above and below, so its edge is soft.
    private func edge(_ palette: VetoTrace.Palette, _ side: UnitPoint) -> some View {
        LinearGradient(colors: [palette.background.color, palette.background.color.opacity(0)], startPoint: side, endPoint: side == .top ? .bottom : .top)
            .frame(height: side == .top ? 10 : 36).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The thread at the left of a passage: whole when the list uses it, dotted when it was left out.
struct VetoProofThread: View {
    let link: VetoProofLine.Link
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = VetoTrace.palette(scheme)
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: size.width / 2, y: 1.5))
            path.addLine(to: CGPoint(x: size.width / 2, y: size.height - 1.5))
            switch link {
            case .none: break
            case .now: context.stroke(path, with: .color(palette.focus.color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            case .used: context.stroke(path, with: .color(palette.focus.color.opacity(0.4)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            case .unused: context.stroke(path, with: .color(palette.bars.color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [0.1, 7]))
            }
        }.accessibilityHidden(true)
    }
}

/// One passage of the original. Only colors change, so the words never wrap in another way.
struct VetoProofLine: View {
    enum State { case rest, on, away }
    enum Link { case now, used, unused, none }
    let passage: VetoProof.Passage
    let marks: [Range<String.Index>]
    let state: State
    let link: Link
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.vetoLayout) private var layout

    private var words: AttributedString {
        var words = AttributedString(passage.text)
        let color = VetoTrace.palette(scheme).focus.color
        for mark in marks {
            guard let range = Range(mark, in: words) else { continue }
            words[range].foregroundColor = color
            words[range].backgroundColor = color.opacity(scheme == .dark ? 0.18 : 0.13)
        }
        return words
    }

    var body: some View {
        let palette = VetoTrace.palette(scheme)
        // Quieter than the list, and larger on a large display, as the list is.
        Text(words).vetoDrawn(max(20, 17 * (layout?.unit ?? 1)) * metrics.text, weight: passage.isHeading ? .semibold : .regular)
            .foregroundStyle(state == .on ? palette.ink.color : palette.quiet.color.opacity(state == .rest ? 1 : scheme == .dark ? 0.68 : 0.86))
            .lineSpacing(5 * metrics.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 20)
            .overlay(alignment: .leading) { VetoProofThread(link: link).frame(width: 3) }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityValue(link == .unused ? L("Fora da lista") : "")
    }
}
