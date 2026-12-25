import MiniBoxCore
import SwiftUI

extension PresentationStageModel {
    /// The revised reading can come without its own sentences. Then the first ones stay.
    var coreDeck: PresentationDeck { visibleDeck.core == nil ? deck : visibleDeck }
    var hasCore: Bool { deck.core != nil }
    /// The first page: the information itself, whole, before any press. A reading made before it existed opens on its list.
    var isAtCore: Bool {
        guard preferences.form == .folha, readLayer == .proof, !showsDetails, readSelection == nil, !shortReading, !compactReading else { return false }
        return hasCore || readingBusy && deck.themes.isEmpty
    }
    /// The only subject has no list before it. It goes back to the summary.
    var isOnlySubject: Bool { hasCore && showsDetails && readSelection != nil && readingCount == 1 }
    var coreText: String { ([readingTitle] + (coreDeck.core ?? []) + (coreDeck.ask.map { [$0] } ?? [])).joined(separator: "\n") }

    /// The subjects of the list that the summary says nothing about, so nobody has to open the list to find out.
    var untold: [Int] {
        guard hasCore, !readingBusy, readingError == nil else { return [] }
        let told = Set(PresentationSupport.stems(of: coreText))
        func isTold(_ text: String) -> Bool {
            let words = PresentationSupport.stems(of: text)
            return !words.isEmpty && Double(words.filter(told.contains).count) / Double(words.count) >= 0.5
        }
        return Array(deck.themes.indices.filter { !isTold(deck.themes[$0].title) && !isTold(deck.themes[$0].line) }.prefix(3))
    }

    /// What the page shows under the answer: every subject that has something inside, or that the summary does not say.
    var details: [Int] {
        guard hasCore, !readingBusy, readingError == nil else { return [] }
        let untold = untold
        return deck.themes.indices.filter { !deck.themes[$0].items.isEmpty || untold.contains($0) }
    }

    /// They are under the answer, so on a low screen nothing else would say that they are there.
    var detailsNote: String { details.isEmpty ? "" : L("Role para ver os detalhes") }

    func openDetails() {
        guard hasCore, readingError == nil || hasPartialReading else { return }
        showsDetails = true
        // A list of one line would only repeat the headline, so its subject opens.
        if readingCount == 1, !readingBusy { readSelection = 0; readLayer = .proof }
    }
}

/// What a person who read everything would say: the conclusion, at most three facts, and what is needed from the reader.
/// No numbers of rows, arrows or labels to go through, and nothing to press to know it.
struct VetoCoreView: View {
    let model: PresentationStageModel
    var isSmall = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.vetoLayout) private var layout

    var body: some View {
        let palette = VetoTrace.palette(scheme), deck = model.coreDeck, points = deck.core ?? []
        let unit = max(1, layout?.unit ?? 1)
        VStack(alignment: .leading, spacing: (isSmall ? 18 : 30 * unit) * metrics.text) {
            VetoText(Text(verbatim: Self.settled(model.readingTitle)), role: isSmall || model.readingTitle.count <= 90 ? .phrase : .title, id: "core.headline", source: model.readingTitle)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            if !isSmall, metrics.text <= 1.3, points.first.map({ PresentationDeck.highlight($0) != nil }) ?? model.readingBusy {
                columns(points, isWaiting: model.readingBusy && deck.themes.isEmpty && deck.ask == nil, palette)
            } else {
                VStack(alignment: .leading, spacing: (isSmall ? 12 : 20 * unit) * metrics.text) {
                    ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                        VetoText(Text(line(point)), role: isSmall ? .body : .title, id: "core.\(index)", weight: .regular, source: point)
                            .fixedSize(horizontal: false, vertical: true).vetoArrive(isNew: model.readingBusy)
                    }
                    if model.readingBusy, deck.themes.isEmpty, points.count < 3, deck.ask == nil {
                        ForEach(points.count..<3, id: \.self) { VetoGhost(width: [620, 700, 540][$0], height: 24, order: $0 * 2) }
                    }
                }
            }
            if let ask = deck.ask {
                VetoText(Text(verbatim: Self.settled(ask)), role: isSmall ? .body : .title, id: "core.ask", weight: .semibold, source: ask)
                    .foregroundStyle(palette.focus.color).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
                    .overlay(alignment: .leading) { palette.focus.color.frame(width: 3).accessibilityHidden(true) }
                    .vetoArrive(isNew: model.readingBusy)
            }
            // It comes last and under everything else, so nothing that is being read moves.
            if model.showsReply { VetoReplyCard(model: model).vetoArrive(isNew: true) }
            if !isSmall, !model.details.isEmpty { rest(palette).vetoArrive(isNew: true) }
        }
        .textSelection(.enabled)
        .frame(maxWidth: isSmall ? .infinity : 1000 * unit * metrics.text, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, isSmall ? 0 : 36 * metrics.text)
    }

    /// Side by side, so one look takes the three. Each keeps its place from the first word to the last.
    private func columns(_ points: [String], isWaiting: Bool, _ palette: VetoTrace.Palette) -> some View {
        HStack(alignment: .top, spacing: 36 * metrics.text) {
            ForEach(0..<3, id: \.self) { index in
                VStack(alignment: .leading, spacing: 8 * metrics.text) {
                    if points.indices.contains(index) {
                        let point = points[index], parts = PresentationDeck.highlight(point)
                        if let parts {
                            VetoText(Text(verbatim: Self.settled(parts.head)), role: .title, id: "core.\(index)", weight: .bold, source: point)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        VetoText(parts.map { Text(verbatim: Self.settled($0.rest)) } ?? Text(Self.marked(point)), role: .item, id: "core.\(index).rest", weight: .regular, source: parts?.rest ?? point)
                            .foregroundStyle(parts == nil ? palette.ink.color : palette.quiet.color).fixedSize(horizontal: false, vertical: true)
                    } else if isWaiting {
                        VetoGhost(width: [180, 210, 160][index], height: 26, order: index * 2)
                        VetoGhost(width: [250, 230, 260][index], height: 16, order: index * 2 + 1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .vetoArrive(isNew: model.readingBusy)
            }
        }
    }

    /// In the small window the same two parts share one line, with the sign between them.
    private func line(_ point: String) -> AttributedString {
        guard let head = PresentationDeck.highlight(point)?.head else { return Self.marked(point) }
        var words = AttributedString(Self.settled(point))
        if let range = words.range(of: Self.settled(head)) ?? words.range(of: head) { words[range].inlinePresentationIntent = .stronglyEmphasized }
        return words
    }

    /// To go deeper is to scroll: each subject is already open, with its table, steps or amounts, and nothing to press. It stays
    /// under everything else because it comes last. A press on the title opens the subject beside its proof.
    private func rest(_ palette: VetoTrace.Palette) -> some View {
        // One copy of the subjects: another reading empties the list before SwiftUI is done with these rows.
        let shown = model.details.map { (index: $0, theme: model.deck.themes[$0]) }
        return VStack(alignment: .leading, spacing: 36 * metrics.text) {
            ForEach(shown, id: \.index) { index, theme in
                VStack(alignment: .leading, spacing: 10 * metrics.text) {
                    palette.rule.color.frame(height: 1).padding(.bottom, 18 * metrics.text).accessibilityHidden(true)
                    Button { model.markReading(index) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            VetoText(theme.title, role: .title, id: "rest.\(index)").fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                            Image(systemName: "chevron.right").foregroundStyle(palette.quiet.color).accessibilityHidden(true)
                        }.frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(VetoPress()).accessibilityHint(L("Abre este assunto"))
                    if !theme.line.isEmpty, theme.line != theme.title {
                        VetoText(theme.line, role: .item, id: "rest.\(index).line").foregroundStyle(palette.quiet.color).fixedSize(horizontal: false, vertical: true)
                    }
                    if !theme.terms.isEmpty {
                        VetoText(theme.terms, role: .item, id: "rest.\(index).terms", weight: .semibold).foregroundStyle(palette.focus.color).fixedSize(horizontal: false, vertical: true)
                    }
                    if !theme.items.isEmpty { VetoReadingBlocks(theme: theme, isWhole: true).padding(.top, 8 * metrics.text) }
                }
            }
        }.padding(.top, 24 * metrics.text)
    }

    /// The amounts and dates are what the eye looks for, so they weigh more than the words around them.
    static func marked(_ text: String) -> AttributedString {
        let facts = VetoReadingScript([text], columns: .max).facts.map(\.value)
        var words = AttributedString(Self.settled(text, whole: facts))
        for fact in facts {
            if let range = words.range(of: Self.joined(fact)) { words[range].inlinePresentationIntent = .stronglyEmphasized }
        }
        return words
    }

    private static func joined(_ text: String) -> String { text.replacingOccurrences(of: " ", with: "\u{A0}") }

    /// Amounts stay in one piece, and the last line never holds a lonely word.
    static func settled(_ text: String, whole facts: [String] = []) -> String {
        var text = facts.reduce(text.replacingOccurrences(of: "$ ", with: "$\u{A0}")) { all, fact in
            all.replacingOccurrences(of: fact.replacingOccurrences(of: "$ ", with: "$\u{A0}"), with: joined(fact))
        }
        text = text.replacing(/(\d{1,2}) de (janeiro|fevereiro|março|abril|maio|junho|julho|agosto|setembro|outubro|novembro|dezembro)\b/) { "\($0.output.1)\u{A0}de\u{A0}\($0.output.2)" }
        guard text.count > 40 else { return text }
        while let space = text.lastIndex(of: " "), text.distance(from: space, to: text.endIndex) <= 12 {
            text.replaceSubrange(space...space, with: "\u{A0}")
        }
        return text
    }
}
