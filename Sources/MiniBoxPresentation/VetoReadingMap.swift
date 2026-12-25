import MiniBoxCore
import SwiftUI

extension PresentationDeck {
    var headline: String { essence.isEmpty ? themes.first?.title ?? "" : essence }

    /// The first sentence, and what comes after it. A period inside "5.6" or "R$ 1.200" ends nothing.
    static func opening(_ text: String) -> (lead: String, rest: String) {
        guard text.count > 90, let end = text.firstMatch(of: /[.!?:;]\s+/), text.distance(from: text.startIndex, to: end.range.lowerBound) >= 12 else { return (text, "") }
        let lead = text[..<end.range.lowerBound], stop = text[end.range.lowerBound]
        return (String(lead) + (stop == ":" || stop == ";" ? "" : String(stop)), String(text[end.range.upperBound...]))
    }

    /// Copy and the reviewer get the same information as the visual reading, in reading order.
    var summary: String {
        ([headline] + (core ?? []) + (ask.map { [$0] } ?? []) + themes.flatMap { theme in
            let rows = theme.blocks.flatMap { block in
                [block.title].filter { !$0.isEmpty } + block.range.map { i in
                    let item = theme.items[i]
                    let criteria = theme.criteria(at: i).map { "\($0.0) \($0.1)" }
                    let link = block.form == .fluxo && i > block.id ? item.fromPrevious : nil
                    return ([link ?? "", item.label, item.value, item.note, item.sentence] + criteria)
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                }
            }
            return rows + [theme.line, theme.terms].filter { !$0.isEmpty && $0 != headline }
        }).joined(separator: "\n\n")
    }
}

/// A headline and the relationships behind it. Keep supporting prose out of the scan path.
struct VetoReadingMap: View {
    @Environment(\.colorScheme) private var scheme
    let deck: PresentationDeck
    private var palette: VetoTrace.Palette { VetoTrace.palette(scheme) }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VetoText(deck.headline, role: .phrase, id: "reading.lead")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            ForEach(deck.themes) { theme in
                if !theme.items.isEmpty || !theme.line.isEmpty && theme.line != deck.headline {
                    if theme.supporting == true || theme.items.isEmpty {
                        DisclosureGroup {
                            content(theme)
                        } label: {
                            VetoText(theme.title, role: .item, weight: .semibold).foregroundStyle(palette.focus.color)
                        }.id(theme.title)
                    } else {
                        if deck.themes.count > 1 && !theme.title.isEmpty && theme.title != deck.headline {
                            VetoText(theme.title, role: .item, weight: .semibold)
                                .foregroundStyle(palette.quiet.color).accessibilityAddTraits(.isHeader)
                        }
                        content(theme)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func content(_ theme: PresentationTheme) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VetoReadingBlocks(theme: theme)
            if !theme.line.isEmpty && theme.line != deck.headline {
                if theme.items.isEmpty {
                    VetoText(theme.line, role: .body)
                } else {
                    DisclosureGroup {
                        VetoText(theme.line, role: .body).textSelection(.enabled)
                    } label: {
                        VetoText(L("Entender o porquê"), role: .secondary, weight: .semibold).foregroundStyle(palette.focus.color)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PresentationTheme {
    var terms: String { (conditions ?? []).joined(separator: " · ") }

    /// The heads of the columns already have the names of the options, so a row that says them again goes away. A price that
    /// is under a name and in a row is the same price: the row takes the fuller one, and then it is shown once.
    mutating func tidyTable() {
        guard !rows.isEmpty, items.count > 1 else { return }
        let labels = items.map { $0.label.lowercased() }
        rows.removeAll { row in row.values.count == labels.count && zip(row.values, labels).allSatisfy { $1.hasPrefix($0.lowercased()) } }
        for i in rows.indices where rows[i].values.count == items.count && zip(items, rows[i].values).allSatisfy({ $0.value.hasPrefix($1) }) {
            rows[i].values = items.map(\.value)
        }
    }

    func criteria(at index: Int) -> [(String, String)] {
        rows.compactMap { row in
            row.values.indices.contains(index) && row.values[index] != items[index].label ? (row.label, row.values[index]) : nil
        }
    }

    /// The lines of the table for these options, without the one that only repeats their names.
    func criteria(in range: Range<Int>) -> [PresentationRow] {
        rows.filter { row in range.contains { row.values.indices.contains($0) && row.values[$0] != items[$0].label } }
    }

    /// Each measure as a part of the largest one. Nil when they cannot share a chart.
    func shares(in range: Range<Int>) -> [Double]? {
        let measures = items[range].compactMap { PresentationNumber.measure($0.value) }
        guard measures.count > 1, measures.count == range.count, Set(measures.map(\.unit)).count == 1,
              measures.allSatisfy({ $0.value >= 0 && $0.value.isFinite }),
              let largest = measures.map(\.value).max(), largest > 0 else { return nil }
        return measures.map { $0.value / largest }
    }
}

/// Both the quick reading and the full sheet use the same composition, and each kind of relation has its own drawing:
/// options share one aligned table, steps hang from one line, measures share one chart. Nothing sits in a box.
/// Opening a point always uses its original index, even when a theme contains several visual groups.
struct VetoReadingBlocks: View {
    let theme: PresentationTheme
    /// Nil in the quick reading, where a point opens in place.
    var open: ((Int) -> Void)? = nil
    /// Under the first page every point is already explained where it stands, and nothing asks for a press.
    var isWhole = false
    @State private var opened: Set<Int> = []
    @State private var hovered: Int?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    private var palette: VetoTrace.Palette { VetoTrace.palette(scheme) }
    private var small: Bool { open == nil }

    var body: some View {
        let blocks = theme.blocks
        ForEach(blocks) { block in
            VStack(alignment: .leading, spacing: 8) {
                if blocks.count > 1 && !block.title.isEmpty && block.title != theme.title && block.title != theme.line {
                    VetoText(block.title, role: .item, id: "group.\(block.id)", weight: .semibold)
                        .foregroundStyle(palette.quiet.color).accessibilityAddTraits(.isHeader)
                }
                group(block)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, small ? 0 : 12)
        }
    }

    @ViewBuilder private func group(_ block: ReadingBlock) -> some View {
        let criteria = theme.criteria(in: block.range)
        if !criteria.isEmpty { comparison(block, criteria) }
        else if block.form == .fluxo { flow(block) }
        else if block.form == .destaque { spotlight(block) }
        else if block.form == .barras, let shares = theme.shares(in: block.range) { chart(block, shares) }
        else { ledger(block) }
    }

    // MARK: - Opening a point

    private func hasMore(_ i: Int) -> Bool {
        let item = theme.items[i]
        return open != nil || !isWhole && (!item.sentence.isEmpty && item.sentence != item.label && item.sentence != item.value)
    }

    private func tap(_ i: Int) {
        if let open { open(i) }
        else if hasMore(i) { opened.formSymmetricDifference([i]) }
    }

    /// One target for the whole row, with its explanation under it in the quick reading.
    @ViewBuilder private func opening(_ i: Int, @ViewBuilder _ row: () -> some View) -> some View {
        let item = theme.items[i]
        VStack(alignment: .leading, spacing: 0) {
            if hasMore(i) {
                Button { tap(i) } label: { row().contentShape(Rectangle()) }.buttonStyle(VetoPress())
                    .miniBoxIconLabel(name: (opened.contains(i) ? L("Fechar ") : L("Abrir ")) + (item.label.isEmpty ? item.value : item.label))
                    .onHover { inside in hovered = inside ? i : hovered == i ? nil : hovered }
            } else {
                row().accessibilityElement(children: .combine)
            }
            if opened.contains(i) {
                VetoText(item.sentence, role: .body, id: "sentence.\(i)").textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
            }
        }
    }

    private func arrowSymbol(_ i: Int) -> String {
        open != nil ? "chevron.right" : opened.contains(i) ? "chevron.up" : "chevron.down"
    }

    @ViewBuilder private func chevron(_ i: Int) -> some View {
        if hasMore(i) {
            Image(systemName: arrowSymbol(i))
                .foregroundStyle(hovered == i ? palette.focus.color : palette.quiet.color)
        }
    }

    // MARK: - Pieces

    private var rule: some View { palette.rule.color.frame(height: 1).accessibilityHidden(true) }

    @ViewBuilder private func note(_ i: Int) -> some View {
        if !theme.items[i].note.isEmpty {
            VetoText(theme.items[i].note, role: .caption, id: "note.\(i)", weight: .semibold).foregroundStyle(palette.focus.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// In a table the arrow follows the last word, so it stays with the name when the name takes two lines.
    @ViewBuilder private func name(_ i: Int, arrow: Bool = false) -> some View {
        let label = theme.items[i].label
        let text = Text(MiniBoxMarkdownParser.inline(label))
        let mark = Text(Image(systemName: arrowSymbol(i))).vetoInlineIcon(16, metrics: metrics)
            .foregroundColor((hovered == i ? palette.focus : palette.quiet).color)
        if !label.isEmpty {
            VetoText(arrow ? text + Text(verbatim: "\u{00A0}\u{00A0}") + mark : text, role: small ? .item : .title, id: "point.\(i)", weight: .semibold, source: label)
                .foregroundStyle(hovered == i ? palette.focus.color : palette.ink.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func amount(_ i: Int) -> String { theme.items[i].value == theme.items[i].label ? "" : theme.items[i].value }

    private func value(_ i: Int, role: VetoTextRole = .item, weight: Font.Weight = .regular) -> some View {
        VetoText(amount(i), role: role, id: "metric.\(i)", weight: weight)
            .monospacedDigit().fixedSize(horizontal: false, vertical: true)
    }

    /// The full sheet has room to explain each point where it stands. The quick reading opens it in place.
    @ViewBuilder private func said(_ i: Int) -> some View {
        let item = theme.items[i], text = item.sentence.isEmpty ? item.context : item.sentence
        if (!small || isWhole) && !text.isEmpty && text != item.label && text != item.value {
            VetoText(text, role: .item, id: "said.\(i)").foregroundStyle(palette.quiet.color)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 760 * metrics.text, alignment: .leading)
        }
    }

    private func isShort(_ range: Range<Int>) -> Bool { range.allSatisfy { amount($0).count <= 12 } && range.contains { !amount($0).isEmpty } }

    // MARK: - Options against the same criteria

    /// The options side by side while they fit. With many options each one becomes a line, and in a narrow place
    /// each option is a short list. The value of a criterion always starts at the same edge.
    private func comparison(_ block: ReadingBlock, _ criteria: [PresentationRow]) -> some View {
        let options = block.range.count
        return ViewThatFits(in: .horizontal) {
            if options <= 4 { columns(block.range, criteria).least((170 + 210 * CGFloat(options)) * metrics.text) }
            if criteria.count <= 4 { lines(block.range, criteria).least((220 + 190 * CGFloat(criteria.count)) * metrics.text) }
            stacked(block.range, criteria)
        }
    }

    private func option(_ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            note(i)
            name(i, arrow: hasMore(i))
            if !amount(i).isEmpty && !theme.criteria(at: i).contains(where: { $0.1 == amount(i) }) { value(i) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cell(_ row: PresentationRow, _ i: Int, _ id: String, first: Bool) -> some View {
        VetoText(row.values.indices.contains(i) ? row.values[i] : "", role: .item, id: id, weight: first ? .semibold : .regular)
            .monospacedDigit().fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle()).onTapGesture { tap(i) }
    }

    private func criterion(_ row: PresentationRow, _ id: String) -> some View {
        VetoText(row.label, role: .caption, id: id).foregroundStyle(palette.quiet.color)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Rows instead of a Grid: a Grid shares the width with the narrow first column and leaves the right edge short.
    private func columns(_ range: Range<Int>, _ criteria: [PresentationRow]) -> some View {
        let side = 160 * metrics.text
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom, spacing: 28) {
                Color.clear.frame(width: side, height: 1)
                ForEach(range, id: \.self) { i in opening(i) { option(i) } }
            }
            ForEach(criteria.indices, id: \.self) { r in
                if r == 0 {
                    // The line under an option that answers the goal is the lit one.
                    HStack(spacing: 28) {
                        Color.clear.frame(width: side, height: 2)
                        ForEach(range, id: \.self) { i in
                            (theme.items[i].note.isEmpty ? palette.bars : palette.focus).color.frame(height: 2)
                        }
                    }.accessibilityHidden(true)
                } else { rule }
                HStack(alignment: .firstTextBaseline, spacing: 28) {
                    criterion(criteria[r], "criterion.\(r)").frame(width: side, alignment: .leading)
                    ForEach(range, id: \.self) { i in cell(criteria[r], i, "cell.\(r).\(i)", first: r == 0) }
                }
            }
        }
    }

    private func lines(_ range: Range<Int>, _ criteria: [PresentationRow]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 28, verticalSpacing: 14) {
            GridRow(alignment: .bottom) {
                Color.clear.frame(height: 1).gridCellUnsizedAxes(.horizontal)
                ForEach(criteria.indices, id: \.self) { r in
                    criterion(criteria[r], "criterion.\(r)").frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            ForEach(range, id: \.self) { i in
                rule.gridCellUnsizedAxes(.horizontal)
                GridRow(alignment: .firstTextBaseline) {
                    opening(i) { option(i) }
                    ForEach(criteria.indices, id: \.self) { r in cell(criteria[r], i, "cell.\(r).\(i)", first: r == 0) }
                }
            }
        }
    }

    private func stacked(_ range: Range<Int>, _ criteria: [PresentationRow]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(range, id: \.self) { i in
                if i > range.lowerBound { rule }
                opening(i) { option(i) }
                Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 8) {
                    ForEach(criteria.indices, id: \.self) { r in
                        GridRow(alignment: .firstTextBaseline) {
                            criterion(criteria[r], "criterion.\(r).\(i)").frame(width: 150 * metrics.text, alignment: .leading)
                            cell(criteria[r], i, "cell.\(r).\(i)", first: r == 0)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Steps, dates and causes

    /// One line runs through the points. Short dates and times stand before it, and what links two points sits on it.
    private func flow(_ block: ReadingBlock) -> some View {
        let before = isShort(block.range)
        let last = block.range.upperBound - 1
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(block.range, id: \.self) { i in
                if i > block.id, let link = theme.items[i].fromPrevious, !link.isEmpty {
                    HStack(spacing: 20) {
                        if before { Color.clear.frame(width: 110 * metrics.text, height: 1) }
                        palette.bars.color.frame(width: 2).frame(width: 14)
                        VetoText(link, role: .caption, id: "link.\(i)").foregroundStyle(palette.quiet.color)
                            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
                    }.fixedSize(horizontal: false, vertical: true)
                }
                opening(i) {
                    HStack(alignment: .top, spacing: 20) {
                        if before {
                            value(i, role: small ? .item : .title).frame(width: 110 * metrics.text, alignment: .leading)
                        }
                        VStack(spacing: 0) {
                            (i == block.id ? Color.clear : palette.bars.color).frame(width: 2, height: 10 * metrics.text)
                            Circle().fill(palette.focus.color).frame(width: 14, height: 14)
                            (i == last ? Color.clear : palette.bars.color).frame(width: 2).frame(maxHeight: .infinity)
                        }.frame(width: 14).padding(.top, -2).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            note(i)
                            name(i)
                            if !before && !amount(i).isEmpty { value(i) }
                            said(i)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, i == last ? 0 : small ? 20 : 34)
                        chevron(i).padding(.top, 8)
                    }.fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Measures, facts and the decisive point

    private func chart(_ block: ReadingBlock, _ shares: [Double]) -> some View {
        let top = shares.max() ?? 1
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(block.range, id: \.self) { i in
                let share = shares[i - block.id]
                opening(i) {
                    VStack(alignment: .leading, spacing: 6) {
                        note(i)
                        HStack(spacing: 20) {
                            name(i).frame(width: (small ? 150 : 260) * metrics.text, alignment: .leading)
                            GeometryReader { proxy in
                                Rectangle().fill((share == top ? palette.focus : palette.bars).color)
                                    .frame(width: max(3, proxy.size.width * share))
                            }.frame(height: (small ? 14 : 24) * metrics.text).accessibilityHidden(true)
                            value(i, role: small ? .item : .title, weight: .semibold)
                                .frame(width: (small ? 110 : 190) * metrics.text, alignment: .trailing)
                            chevron(i)
                        }
                    }.padding(.vertical, small ? 8 : 12)
                }
            }
        }
    }

    private func ledger(_ block: ReadingBlock) -> some View {
        let beside = !small || isShort(block.range)
        let hasValues = block.range.contains { !amount($0).isEmpty }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(block.range, id: \.self) { i in
                rule
                opening(i) {
                    HStack(alignment: .firstTextBaseline, spacing: 20) {
                        VStack(alignment: .leading, spacing: 4) {
                            note(i)
                            name(i)
                            if !beside && !amount(i).isEmpty { value(i) }
                            said(i)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if beside && hasValues {
                            value(i).frame(width: (small ? 150 : 380) * metrics.text, alignment: .leading)
                        }
                        chevron(i)
                    }.padding(.vertical, small ? 12 : 18)
                }
            }
            rule
        }
    }

    private func spotlight(_ block: ReadingBlock) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(block.range, id: \.self) { i in
                opening(i) {
                    HStack(alignment: .firstTextBaseline, spacing: 20) {
                        VStack(alignment: .leading, spacing: 6) {
                            note(i)
                            name(i)
                            if !amount(i).isEmpty { value(i, role: .phrase, weight: .bold).foregroundStyle(palette.focus.color) }
                            said(i)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        chevron(i)
                    }.padding(.leading, 20).padding(.vertical, 4)
                        .overlay(alignment: .leading) { palette.focus.color.frame(width: 3).accessibilityHidden(true) }
                }
            }
        }
    }
}

private extension View {
    /// The narrowest a table can be and still read well. ViewThatFits compares this with the room there is.
    func least(_ width: CGFloat) -> some View { frame(minWidth: width, idealWidth: width, maxWidth: .infinity, alignment: .leading) }
}
