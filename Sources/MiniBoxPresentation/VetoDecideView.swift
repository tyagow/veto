import MiniBoxCore
import SwiftUI

/// Decide on the left, watch the reply write itself on the right. Nothing leaves this page until the reader says so.
struct VetoDecideView: View {
    let model: PresentationStageModel
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme
    private var palette: VetoTrace.Palette { VetoTrace.palette(scheme) }

    var body: some View {
        let draft = model.replyDraft ?? VetoReplyDraft("")
        VetoSheet(.cheia, header: VetoContextHeader(L("Responder"), context: [(L("Para", use: "recipient"), model.answer.to.isEmpty ? model.readingOrigin : model.answer.to), (model.answer.deadline == nil ? " " : L("Prazo"), model.answer.deadline ?? "")],
                                                    back: true, close: model.leaveReading),
                  footer: footer(draft), singleColumn: true) { area in
            let width = min(area.left.width, 1560 * metrics.text), beside = width > 1120 * metrics.text
            Group {
                ScrollViewReader { proxy in
                if beside {
                    HStack(alignment: .top, spacing: 56) {
                        VetoScroll("decisions") { decisions(draft).padding(.bottom, 24) }
                            .onChange(of: model.decisionFocus) { _, id in show(id, proxy) }
                            .onChange(of: model.decisionAsks) { show(model.decisionFocus, proxy) }.frame(width: (width - 56) * 0.5)
                        VetoScroll("letter") { letter(draft) }.background { paper }
                    }
                } else {
                    VetoScroll("decisions") {
                        VStack(alignment: .leading, spacing: 36) { decisions(draft); letter(draft).background { paper }.id("letter") }.padding(.bottom, 24)
                    }.onChange(of: model.decisionFocus) { _, id in show(id, proxy) }
                            .onChange(of: model.decisionAsks) { show(model.decisionFocus, proxy) }
                        // With the last choice made, what is left is to read the reply.
                        .onChange(of: draft.open.isEmpty) { _, done in if done && !model.isTypingDecision { show("letter", proxy) } }
                }
                }
            }.frame(width: width).frame(maxWidth: .infinity)
        } place: { _ in EmptyView() }
        .environment(\.vetoViewport, "decisions")
    }

    /// A follow-up question can start below the fold. The one that has the keys is always in sight.
    private func show(_ id: String, _ proxy: ScrollViewProxy) {
        DispatchQueue.main.async { proxy.scrollTo(id) }
    }

    private func footer(_ draft: VetoReplyDraft) -> VetoFooter {
        let done = draft.open.isEmpty
        var secondary = [VetoAction(L("Copiar")) { model.take(draft.text, L("Resposta copiada", use: "reply")) }]
        if let improve = model.onReplyReading, let source = model.source {
            secondary.append(VetoAction(L("Melhorar em Escrever")) { improve(draft.text, source) })
        }
        return VetoFooter(VetoAction([L("Próxima escolha"), L("Usar esta resposta")], index: done ? 1 : 0, perform: model.finishDecisions),
                          secondary: secondary, note: L("Nada é enviado sem você"))
    }

    // MARK: Decisions

    private func title(_ open: Int, in draft: VetoReplyDraft) -> String {
        let total = draft.choices.count
        return open == 0 ? (total == 0 ? L("Sua resposta está escrita") : L("Pronto. A resposta é sua")) : (open == 1 ? L("Falta ") : L("Faltam ")) + draft.missing(open)
    }

    private func decisions(_ draft: VetoReplyDraft) -> some View {
        let total = draft.choices.count
        return VStack(alignment: .leading, spacing: 0) {
            // Every count has its place from the start, so choosing never moves the page.
            VetoReserved(total + 1, selected: draft.open.count) { VetoText(title($0, in: draft), role: .phrase, id: "decide.title.\($0)") }
                .accessibilityAddTraits(.isHeader)
            if model.answer.replies.count > 1 { ways.padding(.top, 20) }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(draft.choices) { choice in
                    row(choice, isHere: choice.id == model.decisionFocus).id(choice.id)
                }
            }.padding(.top, 20)
        }
    }

    /// More than one way to answer: each has a name and says when it fits.
    private var ways: some View {
        // One copy for the whole page: when it closes, the answer empties before SwiftUI is done with these rows.
        let replies = model.answer.replies, names = model.answer.wayNames
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                    let isOn = index == model.chosen
                    Button { model.choose(index); model.openDecisions() } label: { option(name, mark: nil, isOn: isOn) }
                        .buttonStyle(VetoPress()).miniBoxIconLabel(name: name).accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }.fixedSize(horizontal: false, vertical: true)
            VetoReserved(replies.count, selected: model.chosen) { index in
                VetoText(names[index].lowercased() == replies[index].when.lowercased() ? "" : replies[index].when, role: .item, id: "way.\(index)").foregroundStyle(palette.quiet.color)
            }
        }
    }

    private func row(_ choice: VetoReplyDraft.Choice, isHere: Bool) -> some View {
        let fact = VetoReplyDraft.fact(for: choice, in: model.deck)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                VetoText(VetoReplyDraft.title(of: choice, in: model.deck), role: .title, id: "decide.\(choice.id)").fixedSize(horizontal: false, vertical: true)
                if !fact.isEmpty {
                    VetoText(fact, role: .item, id: "decide.fact.\(choice.id)").foregroundStyle(palette.quiet.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if choice.options.isEmpty { VetoBlank(model: model, choice: choice) } else {
                let short = choice.options.count <= 3 && choice.options.allSatisfy { $0.count <= 26 }
                let layout = short ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
                layout {
                    ForEach(Array(choice.options.enumerated()), id: \.offset) { index, value in
                        let isOn = choice.value == value
                        Button { model.isTypingDecision = false; model.decide(choice.id, isOn ? nil : value, moves: !isOn) } label: {
                            option(value.replacing(/\[[^\[\]]*\]/, with: "…"), mark: isHere ? "\(index + 1)" : "", isOn: isOn)
                        }
                        .buttonStyle(VetoPress()).miniBoxIconLabel(name: value).accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 22).padding(.leading, 22)
        .overlay(alignment: .leading) { (isHere ? palette.focus.color : .clear).frame(width: 3).padding(.vertical, 22).accessibilityHidden(true) }
        .overlay(alignment: .top) { palette.rule.color.frame(height: 1).accessibilityHidden(true) }
        .contentShape(Rectangle())
    }

    /// `mark` is the key that picks it. Its place is kept when another question has the keys.
    private func option(_ text: String, mark: String?, isOn: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let mark {
                ZStack {
                    VetoText(mark.isEmpty ? "1" : mark, role: .caption, id: "key." + text, weight: .semibold).monospacedDigit()
                        .opacity(isOn || mark.isEmpty ? 0 : 1)
                    Image(systemName: "circle").vetoIcon(15).opacity(!isOn && mark.isEmpty ? 1 : 0)
                    Image(systemName: "checkmark").vetoIcon(16, weight: .bold).opacity(isOn ? 1 : 0)
                }.frame(width: 20 * metrics.text).foregroundStyle(isOn ? palette.focus.color : palette.quiet.color).accessibilityHidden(true)
            }
            VetoText(text, role: .item, id: "option." + text, weight: .medium).fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(palette.ink.color)
        .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 56 * metrics.text, maxHeight: .infinity)
        .background(palette.place.color, in: RoundedRectangle(cornerRadius: VetoTrace.buttonRadius))
        .overlay { RoundedRectangle(cornerRadius: VetoTrace.buttonRadius).strokeBorder(isOn ? palette.focus.color : palette.rule.color, lineWidth: isOn ? 2 : 1) }
        .contentShape(Rectangle())
    }

    // MARK: Reply

    private func letter(_ draft: VetoReplyDraft) -> some View {
        VetoText(Text(written(draft)), role: .body, id: "letter.\(draft.text.hashValue)", source: draft.text)
            .lineSpacing(8).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(32)
    }

    private var paper: some View { RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).fill(palette.place.color) }

    /// What was chosen is in the color of the app. What is open says what is missing, and the current one is marked.
    private func written(_ draft: VetoReplyDraft) -> AttributedString {
        draft.pieces.reduce(into: AttributedString()) { result, piece in
            switch piece {
            case .text(let text):
                var part = AttributedString(text)
                part.foregroundColor = palette.ink.color
                result += part
            case .choice(let id, let text, let isOpen):
                var part = AttributedString(isOpen ? " \(draft.choices.first { $0.id == id }?.gap ?? text) " : text)
                part.foregroundColor = isOpen ? palette.quiet.color : palette.focus.color
                if isOpen {
                    part.underlineStyle = .single
                    if id == model.decisionFocus { part.backgroundColor = palette.mark.color; part.foregroundColor = VetoTrace.onMark.color; part.underlineStyle = nil }
                }
                result += part
            }
        }
    }
}

/// A blank of the reply. The words go into the reply while they are typed.
private struct VetoBlank: View {
    let model: PresentationStageModel
    let choice: VetoReplyDraft.Choice
    @FocusState private var focused: Bool

    var body: some View {
        VetoField(choice.hint == "conferir" ? L("Escreva o que falta") : choice.hint.prefix(1).uppercased() + choice.hint.dropFirst(),
                  text: Binding(get: { choice.value ?? "" }, set: { model.decide(choice.id, $0.isEmpty ? nil : $0, moves: false) }), focus: $focused, sendTitle: L("Pronto ↩")) {
            model.decide(choice.id, choice.value)
            focused = false
        }
        .onChange(of: focused) { _, now in
            model.isTypingDecision = now
            if now { model.decisionFocus = choice.id }
        }
        .onChange(of: model.isTypingDecision) { _, now in if !now { focused = false } }
        .onChange(of: model.decisionAsks) { if model.decisionFocus == choice.id { focused = true } }
        // The keys arrive at a blank ready to write.
        .onChange(of: model.decisionFocus, initial: true) { _, id in
            if id == choice.id { focused = true } else if focused { focused = false }
        }
    }
}
