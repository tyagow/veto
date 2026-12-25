import AppKit
import MiniBoxCore
import SwiftUI

extension PresentationStageModel {
    /// The words to send, when nothing in them waits for the reader.
    var readyReply: String? {
        guard let draft = replyDraft, draft.open.isEmpty, !draft.text.isEmpty else { return nil }
        return draft.text
    }

    /// One question with short answers is decided on the first page. More than that has a page of its own.
    var quickChoice: VetoReplyDraft.Choice? {
        guard answer.replies.count == 1, let choices = replyDraft?.choices, choices.count == 1, (2...3).contains(choices[0].options.count),
              choices[0].options.allSatisfy({ $0.count <= 60 && !$0.contains("[") }) else { return nil }
        return choices[0]
    }

    /// The first page has all it will have, even while the list behind it is still being written.
    var isCoreWhole: Bool { (isAtCore || compactReading && readLayer == .proof) && hasCore && (status == .ready || status == .thinking && deck.reply != nil) }
    var showsReply: Bool { isCoreWhole && replyDraft != nil }

    /// What the digits pick on the first page: a way to answer, or the answer to the only question.
    var replyPicks: [String] { answer.replies.count > 1 ? answer.wayNames : quickChoice?.options ?? [] }

    /// The words of every way the reader can pick here, and which of them is on. What only the reader knows is said in its
    /// place and underlined. When the buttons above fill it, it is only a pause in the sentence.
    var replyTexts: (all: [AttributedString], shown: Int) {
        let hasButtons = quickChoice != nil
        func text(_ way: Int, _ picks: [String: String]) -> AttributedString {
            let draft = VetoReplyDraft(answer.replies[way].text, picks: picks, path: "\(way):")
            var said = AttributedString()
            for piece in draft.pieces {
                switch piece {
                case .text(let text), .choice(_, let text, false):
                    // A pause followed by a full stop is one mark, not two.
                    let ends = hasButtons && said.characters.last == "…" && text.first.map { ".,;:".contains($0) } == true
                    said += AttributedString(ends ? String(text.dropFirst()) : text)
                case .choice(let id, _, true):
                    guard !hasButtons, let gap = draft.choices.first(where: { $0.id == id })?.label else { said += AttributedString("…"); continue }
                    var mark = AttributedString(gap)
                    mark.underlineStyle = .single
                    said += mark
                }
            }
            return said
        }
        guard let question = quickChoice else { return (answer.replies.indices.map { text($0, decisions) }, chosen) }
        return ([text(0, [:])] + question.options.map { text(0, [question.id: $0]) }, question.options.firstIndex { $0 == question.value }.map { $0 + 1 } ?? 0)
    }

    func pickReply(_ index: Int) {
        guard replyPicks.indices.contains(index) else { return }
        if answer.replies.count > 1 { choose(index); keepDecisions() }
        else if let question = quickChoice { decide(question.id, question.options[index]) }
    }

    /// What was copied can come from another conversation, so its answer goes to the message box only with a press.
    var leavesHere: Bool { preferences.leavesReply && source?.kind != .clipboard }

    /// The reply to leave in the message box when the reading closes. Nil when it was already used, copied or refused.
    var draftToLeave: String? {
        guard leavesHere, preferences.form == .folha, status == .ready || isCoreWhole, target != nil, !refusesReply, record?.replied == nil,
              let readyReply, copied != readyReply else { return nil }
        return readyReply
    }

    func markReplied() {
        keep { $0.decisions = decisions.isEmpty ? nil : decisions; $0.way = chosen == 0 ? nil : chosen; $0.replied = Date() }
    }
}

/// The answer, already written, under what it answers. One press takes it to the message box, and closing leaves it there.
struct VetoReplyCard: View {
    let model: PresentationStageModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    private var palette: VetoTrace.Palette { VetoTrace.palette(scheme) }

    var body: some View {
        // One copy for the whole card: it can be redrawn after the answer is gone.
        let picks = model.replyPicks, draft = model.replyDraft ?? VetoReplyDraft(""), question = model.quickChoice
        let (texts, shown) = model.replyTexts
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VetoText(title(draft), role: .secondary, id: "reply.title.\(draft.open.count)", weight: .semibold).foregroundStyle(palette.quiet.color)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: model.openDecisions) {
                    VetoText(L("Ver e mudar"), role: .secondary, id: "reply.open").frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(VetoPress()).foregroundStyle(palette.focus.color).miniBoxIconLabel(name: L("Ver a resposta inteira e mudar"))
            }.frame(height: 24 * metrics.text)
            if !picks.isEmpty {
                let chosen = question.map { q in q.options.firstIndex { $0 == q.value } } ?? model.chosen
                FlowWrapRow(spacing: 10, alignment: .leading) {
                    ForEach(Array(picks.enumerated()), id: \.offset) { index, name in pick(index, name, isOn: index == chosen) }
                }
            }
            // Every way keeps its room, so picking another one moves nothing.
            VetoReserved(texts.count, selected: shown) { index in
                let words = String(texts[index].characters)
                VetoText(Text(marked(texts[index])), role: .body, id: "reply.\(index).\(words.hashValue)", weight: .regular, source: words)
                    .foregroundStyle(palette.ink.color).lineSpacing(5 * metrics.text).lineLimit(6).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let target = model.target, model.leavesHere {
                let isReady = draft.open.isEmpty
                place(target).opacity(isReady ? 1 : 0).disabled(!isReady).accessibilityHidden(!isReady)
            }
        }
        .padding(24)
        .background(palette.place.color, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
    }

    private func marked(_ text: AttributedString) -> AttributedString {
        var text = text
        for run in text.runs where run.underlineStyle != nil { text[run.range].foregroundColor = palette.focus.color }
        return text
    }

    private func title(_ draft: VetoReplyDraft) -> String {
        let to = model.answer.toWhom.map { " " + $0 } ?? ""
        switch draft.open.count {
        case 0: return L("Resposta pronta") + (model.answer.forWhom.map { " " + $0 } ?? "")
        case 1: return L("Para responder") + to + L(", falta ") + draft.missing(1)
        default: return L("Para responder") + to + L(", faltam ") + draft.missing(draft.open.count)
        }
    }

    private func pick(_ index: Int, _ name: String, isOn: Bool) -> some View {
        Button { model.pickReply(index) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VetoText("\(index + 1)", role: .caption, id: "reply.key.\(index)", weight: .semibold).monospacedDigit()
                    .foregroundStyle(isOn ? palette.focus.color : palette.quiet.color)
                VetoText(name.prefix(1).uppercased() + name.dropFirst(), role: .item, id: "reply.pick.\(index)", weight: .medium).foregroundStyle(palette.ink.color)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 48 * metrics.text)
            .background(palette.background.color, in: RoundedRectangle(cornerRadius: VetoTrace.buttonRadius))
            .overlay { RoundedRectangle(cornerRadius: VetoTrace.buttonRadius).strokeBorder(isOn ? palette.focus.color : palette.rule.color, lineWidth: isOn ? 2 : 1) }
            .contentShape(Rectangle())
        }.buttonStyle(VetoPress()).miniBoxIconLabel(name: name, shortcut: "\(index + 1)").accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Where the words will be, before it happens. Refusing is one press, and only for this reading.
    private func place(_ target: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VetoReserved(2, selected: model.refusesReply ? 1 : 0) { index in
                VetoText(index == 0 ? L("Ao fechar, ela fica no \(target), sem enviar.") : L("Ela não vai para o \(target)."),
                         role: .secondary, id: "reply.place.\(index)").foregroundStyle(palette.quiet.color)
            }
            Button { model.refusesReply.toggle() } label: {
                VetoReserved(2, selected: model.refusesReply ? 1 : 0) { index in
                    VetoText(index == 0 ? L("Não deixar") : L("Deixar"), role: .secondary, id: "reply.refuse.\(index)")
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(VetoPress()).foregroundStyle(palette.focus.color)
        }.frame(height: 24 * metrics.text)
    }
}
