import MiniBoxCore
import SwiftUI

/// The last slide. What to do on one side, the words to answer with on the other. Every frame comes from the layout, so
/// nothing moves while the words arrive.
struct PresentationClosing: View {
    @Environment(\.presentationStyle) private var style
    let model: PresentationStageModel
    let layout: PresentationLayout
    let frames: PresentationLayout.Closing

    static func writeTitle(_ model: PresentationStageModel) -> String? {
        guard let target = model.target, model.reply != nil else { return nil }
        return target.isEmpty || target.count > 18 ? L("Escrever no app") : L("Escrever no \(target)")
    }

    /// The places of the slide, with the widest words each button can have.
    static func frames(_ model: PresentationStageModel, _ layout: PresentationLayout, _ style: PresentationStyle) -> PresentationLayout.Closing {
        let letters = PresentationLetters(design: style.design), size = size(layout), pad = 56 * layout.u
        func width(_ text: String) -> CGFloat { letters.width(text, size, .semibold) + pad }
        return layout.closing(options: model.answer.replies.count > 1 ? model.answer.replies.count : 0,
                              copy: PresentationStageModel.copyTitles.map(width).max() ?? 0, write: writeTitle(model).map(width))
    }

    static func size(_ layout: PresentationLayout) -> CGFloat { max(15, 23 * layout.u * layout.control) }

    var body: some View {
        let cover = style.palette.cover
        ZStack(alignment: .topLeading) {
            words.place(frames.words)
            ForEach(Array(model.answer.replies.enumerated()).prefix(frames.options.count), id: \.offset) { index, reply in
                option(index, reply).place(frames.options[index])
            }
            RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).fill(style.palette.paper.color)
                .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).strokeBorder(style.palette.hairline.color, lineWidth: 1.5))
                .place(frames.sheet).accessibilityHidden(true)
            sheet.place(frames.text)
            PresentationAction(title: model.copyTitle, symbol: model.copyTitle == L("Copiado") ? "checkmark" : nil, isMain: frames.write == nil, size: Self.size(layout)) { model.copy() }
                .disabled(model.copyText.isEmpty && !model.isWriting).place(frames.copy)
            if let write = frames.write, let title = Self.writeTitle(model) {
                PresentationAction(title: title, isMain: true, size: Self.size(layout)) { model.write() }.place(write)
                    .accessibilityHint(L("Coloca o texto no campo e não envia."))
            }
        }
        .foregroundStyle(cover.ink.color)
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
    }

    // MARK: What to do

    private var words: some View {
        let advice = model.advice, box = frames.words.size, letters = PresentationLetters(design: style.design), ink = style.palette.cover.ink.color
        let headline = letters.paragraph(advice.action, size: 84 * layout.u * layout.large, least: 20, weight: .heavy, box: CGSize(width: box.width, height: box.height * 0.6), leading: 1.08)
        return VStack(alignment: .leading, spacing: 26 * layout.u * style.spacing) {
            if advice.action.isEmpty {
                waiting(3, 46 * layout.u)
            } else {
                // Drawn as it was measured, so it takes exactly the room it was given.
                Canvas { context, _ in
                    PresentationPen(context: context, letters: letters, palette: style.palette, surface: style.palette.cover).paragraph(headline, at: .zero, color: ink)
                }
                // The tail of a "g" in the last line goes under its line.
                .frame(height: headline.height + box.height * 0.04).padding(.bottom, -box.height * 0.04)
                .accessibilityElement().accessibilityLabel(advice.action).accessibilityAddTraits(.isHeader)
                if !advice.why.isEmpty {
                    Text(advice.why).font(style.font(34 * layout.u * layout.large, .medium)).lineSpacing(6 * layout.u * style.spacing).minimumScaleFactor(0.55)
                }
            }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func option(_ index: Int, _ reply: PresentationAnswer.Reply) -> some View {
        let isOn = index == model.chosen, cover = style.palette.cover, size = layout.label * 0.96
        return Button { model.choose(index) } label: {
            HStack(spacing: 18 * layout.u) {
                Text("\(index + 1)").font(style.font(size, .bold)).monospacedDigit().opacity(0.9)
                VStack(alignment: .leading, spacing: 3 * layout.u) {
                    Text(reply.name).font(style.font(size, .bold)).lineLimit(1)
                    if !reply.when.isEmpty, frames.options[index].height > layout.label * 2.5 {
                        Text(reply.when).font(style.font(size * 0.76, .medium)).lineLimit(1)
                    }
                }
                .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
            }
            .foregroundStyle((isOn ? cover.onLite : cover.ink).color)
            .padding(.horizontal, 24 * layout.u)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                let shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card)
                if isOn { shape.fill(cover.lite.color) } else { shape.strokeBorder(cover.ink.color.opacity(0.28), lineWidth: 1.5) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .miniBoxFocusRing(cornerRadius: MiniBoxTheme.Radius.card)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: The words to copy

    private var sheet: some View {
        let palette = style.palette, size = 30 * layout.u * min(style.text, 1.9), isList = model.reply == nil
        let gaps = PresentationAnswer.gaps(in: model.copyText)
        return VStack(alignment: .leading, spacing: 18 * layout.u * style.spacing) {
            Text(title).font(style.font(size * 0.82, .semibold)).lineLimit(2)
            if model.copyText.isEmpty {
                waiting(5, size * 0.7)
                Spacer(minLength: 0)
            } else {
                ScrollView(.vertical) {
                    Text(marked(model.copyText)).font(style.font(size, isList ? .medium : .regular)).lineSpacing(size * 0.32 * style.spacing)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
                if !isList, !model.isWriting {
                    Text(gaps.isEmpty ? L("O \(PresentationHost.name) nunca envia. Você confere e envia.") : L("Complete o que está entre colchetes antes de enviar."))
                        .font(style.font(size * 0.66, gaps.isEmpty ? .medium : .bold)).fixedSize(horizontal: false, vertical: true)
                } else if isList, model.writing == .failed {
                    Text(L("O modelo privado não escreveu uma resposta agora.")).font(style.font(size * 0.66, .medium)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .foregroundStyle(palette.paperInk.color)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var title: String {
        if model.copyText.isEmpty { return L("Escrevendo…") }
        if model.reply != nil { return model.answer.forWhom.map { L("Resposta ") + $0 } ?? L("Resposta pronta") }
        return model.deck.list.isTasks ? L("O que fazer") : L("Resumo")
    }

    /// What is left to fill is marked with the one color of the page.
    private func marked(_ text: String) -> AttributedString {
        // An amount stays on one line. What is copied keeps its plain spaces.
        var out = AttributedString(text.replacingOccurrences(of: "R$ ", with: "R$\u{00A0}"))
        for gap in Set(PresentationAnswer.gaps(in: text)) {
            var from = out.startIndex
            while let range = out[from...].range(of: gap) {
                out[range].backgroundColor = style.palette.cover.lite.color
                out[range].foregroundColor = style.palette.cover.onLite.color
                from = range.upperBound
            }
        }
        return out
    }

    /// Lines in the place of words that are still being written.
    private func waiting(_ count: Int, _ height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: height * 0.75) {
            ForEach(0..<count, id: \.self) { index in
                GeometryReader { geometry in
                    RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.small).fill(style.palette.paperInk.color.opacity(0.13))
                        .frame(width: geometry.size.width * [0.92, 0.78, 0.86, 0.7, 0.4][index % 5])
                }
                .frame(height: height)
            }
        }
        .accessibilityElement().accessibilityLabel(L("Escrevendo"))
    }
}

private extension View {
    func place(_ frame: CGRect) -> some View { self.frame(width: max(0, frame.width), height: max(0, frame.height)).offset(x: frame.minX, y: frame.minY) }
}

/// The button that ends the reading.
private struct PresentationAction: View {
    @Environment(\.presentationStyle) private var style
    let title: String
    var symbol: String?
    let isMain: Bool, size: CGFloat
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let palette = style.palette, shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control)
        Button(action: action) {
            HStack(spacing: size * 0.4) {
                if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
                Text(title).lineLimit(1).minimumScaleFactor(0.6)
            }
            .font(style.font(size, .semibold)).padding(.horizontal, size * 0.5)
            .foregroundStyle((isMain ? palette.paper : palette.paperInk).color)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if isMain { shape.fill(palette.paperInk.color).opacity(hovering ? 0.88 : 1) } else {
                    shape.fill(hovering ? palette.raised.color : .clear)
                    shape.strokeBorder(palette.paperInk.color, lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .miniBoxFocusRing(cornerRadius: MiniBoxTheme.Radius.control)
        .onHover { hovering = $0 }
    }
}
