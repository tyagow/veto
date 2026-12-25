import MiniBoxCore
import SwiftUI

extension PresentationSource {
    /// Preserve the headings of a Markdown table when the evidence is just one of its rows.
    func excerpt(_ numbers: [Int]) -> String {
        var selected = Set(numbers.map { $0 - 1 }.filter { lines.indices.contains($0) })
        for i in selected where lines[i].contains("|") {
            var top = i
            while top > 0 && lines[top - 1].contains("|") { top -= 1 }
            if top + 1 < lines.count, lines[top + 1].contains("-"),
               lines[top + 1].allSatisfy({ "|-: \t".contains($0) }) {
                selected.insert(top)
                selected.insert(top + 1)
            }
        }
        var result = "", previous: Int?
        for i in selected.sorted() {
            if let previous {
                let sameTable = lines[previous...i].allSatisfy { $0.contains("|") }
                result += previous + 1 == i || sameTable ? "\n" : "\n\n"
            }
            result += lines[i]
            previous = i
        }
        return result
    }
}

extension PresentationStageModel {
    var readingPage: String {
        if let readSelection { return "topic.\(readSelection).\(readingPoint ?? -1)" }
        return isAtCore ? "core" : "topics"
    }
}

/// The list answers what to do. A line opens its explanation and the original words, together on one page.
struct VetoReadingTopics: View {
    let model: PresentationStageModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.vetoLayout) private var layout
    @Environment(\.vetoListWidth) private var listWidth
    private var palette: VetoTrace.Palette { VetoTrace.palette(scheme) }

    var body: some View {
        if let topic = model.currentTopic {
            if let point = model.currentPoint {
                VetoText(topic.title, role: .item).foregroundStyle(palette.focus.color)
                heading(point.label.isEmpty ? point.value : point.label)
                if point.sentence.isEmpty, let index = model.readingPoint, !topic.rows.isEmpty {
                    VetoItems(topic.criteria(at: index)).frame(maxWidth: 720 * metrics.text)
                } else if !point.label.isEmpty && !point.value.isEmpty && point.value != point.label && !point.sentence.contains(point.value) {
                    VetoText(point.value, role: .title).foregroundStyle(palette.focus.color)
                }
                if !point.sentence.isEmpty && point.sentence != point.label { explanation(point.sentence) }
                if !point.context.isEmpty { explanation(point.context) }
                if !point.who.isEmpty { VetoText(point.who, role: .item) }
                if !point.note.isEmpty { explanation(point.note) }
            } else {
                heading(topic.title)
                if !topic.terms.isEmpty { terms(topic) }
                if !topic.line.isEmpty && topic.line != topic.title { explanation(topic.line) }
                if topic.nature == .imagem, let picture = model.picture {
                    Image(nsImage: picture).resizable().scaledToFit()
                }
                if !topic.items.isEmpty {
                    VetoReadingBlocks(theme: topic) { model.readingPoint = $0 }
                } else if !topic.rows.isEmpty {
                    VetoTable(topic.rows.map { [$0.label] + $0.values })
                }
                let why = topic.why == topic.line ? "" : topic.why, action = topic.action == topic.title ? "" : topic.action
                if !why.isEmpty || !action.isEmpty {
                    // Side by side and always in sight: the consequence and what to do close the subject.
                    HStack(alignment: .top, spacing: 44) {
                        if !why.isEmpty { closing(L("Por que importa"), why) }
                        if !action.isEmpty { closing(L("Próximo passo"), action) }
                    }.padding(.top, 20)
                }
            }
            original
        } else if model.readSelection != nil {
            heading(L("Sugestão do Veto"))
            explanation(model.answer.action)
            if !model.answer.why.isEmpty { explanation(model.answer.why) }
        } else if model.readingCount > 0 || (model.readingBusy && !model.readingTitle.isEmpty) {
            VStack(spacing: 0) {
                ForEach(0..<max(model.readingCount, model.readingBusy && !model.isGrowing ? max(4, model.readingCount + 1) : 0), id: \.self) { index in
                    if index < model.readingCount {
                    let theme = model.deck.themes.indices.contains(index) ? model.deck.themes[index] : nil
                    let line = model.readingLine(index)
                    Button { model.markReading(index) } label: { row(index, line, theme) }
                        .buttonStyle(VetoPress()).miniBoxIconLabel(name: L("Abrir ") + line.title)
                        .modifier(VetoProofRow(model: model, index: index))
                        .vetoArrive(index - model.enteredRows, isNew: index >= model.enteredRows)
                        .onAppear { model.enteredRows = max(model.enteredRows, index + 1) }
                    } else {
                        ghost(index)
                    }
                }
            }
        }
    }

    /// What to do, why, and what it takes. Nobody should have to open a line to know these.
    private func row(_ index: Int, _ line: (title: String, support: String, suggested: Bool), _ theme: PresentationTheme?) -> some View {
        let beside = (listWidth ?? layout?.header.width ?? 0) > 1250 * metrics.text
        return HStack(alignment: .firstTextBaseline, spacing: 18) {
            VetoText("\(index + 1)", role: .title, id: "index.\(index)")
                .foregroundStyle(palette.focus.color).monospacedDigit().frame(minWidth: 24 * metrics.text, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                VetoText(line.title, role: .title, id: "topic.\(index)").fixedSize(horizontal: false, vertical: true)
                if !line.support.isEmpty && line.support != line.title {
                    VetoText(line.support, role: .item, id: "why.\(index)").foregroundStyle(palette.quiet.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !beside, let theme, !theme.terms.isEmpty { terms(theme) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if beside, let theme, !theme.terms.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array((theme.conditions ?? []).prefix(3).enumerated()), id: \.offset) { i, term in
                        VetoText(Text(verbatim: VetoCoreView.settled(term)), role: .item, id: "term.\(index).\(i)", weight: .semibold, source: term)
                            .monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(width: 250 * metrics.text, alignment: .leading)
            }
            Image(systemName: "chevron.right").foregroundStyle(palette.quiet.color)
        }.padding(.vertical, 18).contentShape(Rectangle())
            .overlay(alignment: .top) { palette.rule.color.frame(height: 1).accessibilityHidden(true) }
    }

    /// The place of a line that is still on its way, with the shape of `row`.
    private func ghost(_ index: Int) -> some View {
        let wide: [CGFloat] = [520, 440, 580, 400], beside = (listWidth ?? layout?.header.width ?? 0) > 1250 * metrics.text
        return HStack(alignment: .top, spacing: 18) {
            VetoGhost(width: 24, height: 24, order: index * 2)
            VStack(alignment: .leading, spacing: 14) {
                VetoGhost(width: wide[index % 4], height: 24, order: index * 2)
                VetoGhost(width: wide[(index + 2) % 4] + 160, height: 14, order: index * 2 + 1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if beside {
                VStack(alignment: .leading, spacing: 14) {
                    VetoGhost(width: 170, order: index * 2 + 2)
                    VetoGhost(width: 120, order: index * 2 + 3)
                }.frame(width: 250 * metrics.text, alignment: .leading)
            }
        }
        .padding(.vertical, 24)
        .overlay(alignment: .top) { palette.rule.color.frame(height: 1).accessibilityHidden(true) }
        .opacity(1 - 0.2 * Double(min(3, index)))
    }

    private func terms(_ theme: PresentationTheme) -> some View {
        VetoText(theme.terms, role: .item, id: "terms.\(theme.id)", weight: .semibold).foregroundStyle(palette.focus.color)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The words behind the page, on the same page.
    @ViewBuilder private var original: some View {
        if !model.readingQuote.isEmpty && !model.showsProof {
            VStack(alignment: .leading, spacing: 10) {
                VetoText(model.currentPoint != nil && model.pointSourceLine == nil ? L("No original, sobre este tema") : L("No original"), role: .caption, id: "original.title", weight: .semibold)
                    .foregroundStyle(palette.quiet.color)
                MiniBoxMarkdownView(markdown: model.readingQuote, accent: palette.focus.color,
                                    ink: palette.ink.color, muted: palette.quiet.color)
                    .environment(\.miniboxScale, metrics.scaledText(by: 1.35))
                    .frame(maxWidth: 860 * metrics.text, alignment: .leading)
            }
            .padding(.leading, 20)
            .overlay(alignment: .leading) { palette.rule.color.frame(width: 2).accessibilityHidden(true) }
            .padding(.top, 24)
        }
    }

    private func heading(_ text: String) -> some View {
        VetoText(text, role: .phrase, id: "subject").fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func closing(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            VetoText(title, role: .caption, id: "closing." + title, weight: .semibold).foregroundStyle(palette.focus.color)
            VetoText(Text(MiniBoxMarkdownParser.inline(text)), role: .item, id: "closing.text." + title, source: text)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }.frame(maxWidth: 620 * metrics.text, alignment: .leading)
    }

    private func explanation(_ text: String) -> some View {
        VetoText(Text(MiniBoxMarkdownParser.inline(text)), role: .body, id: "explanation", source: text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 800 * metrics.text, alignment: .leading)
            .lineSpacing(5).textSelection(.enabled)
    }
}
