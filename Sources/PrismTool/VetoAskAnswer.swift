import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

/// One piece of an answer, ready to draw.
enum VetoAskBlock: Equatable {
    case heading(Int, String)
    case paragraph(String)
    case quote(String)
    case item(depth: Int, marker: String, text: String)
    case check(depth: Int, done: Bool, text: String)
    case rule
    case table([[String]])
    case code(String?, String)
    case visual(PrismVisualArtifact)
    case drawing
}

/// `segment` is the piece of the answer that the large viewer opens.
struct VetoAskPart: Equatable {
    let block: VetoAskBlock
    let segment: Int

    static func parts(_ segments: [PrismMarkdownSegment]) -> [Self] {
        segments.enumerated().flatMap { index, segment -> [Self] in
            let blocks: [VetoAskBlock] = switch segment {
            case .prose(let text): prose(text)
            case .table(let headers, let rows): [.table([headers] + rows)]
            case .codeBlock(let language, let code): [.code(language, code)]
            case .visual(let artifact): [.visual(artifact)]
            case .pendingMermaid: [.drawing]
            }
            return blocks.map { Self(block: $0, segment: index) }
        }
    }

    /// Headings, quotes and lists. A list keeps its levels and its count across blank lines and sub-items.
    static func prose(_ text: String) -> [VetoAskBlock] {
        var blocks: [VetoAskBlock] = []
        var levels: [(indent: Int, number: Int)] = []
        var afterBlank = true

        func extend(_ line: String) -> Bool {
            guard let last = blocks.last else { return false }
            switch last {
            case .paragraph(let old) where !afterBlank: blocks[blocks.count - 1] = .paragraph(old + "\n" + line)
            case .item(let depth, let marker, let old): blocks[blocks.count - 1] = .item(depth: depth, marker: marker, text: old + "\n" + line)
            case .check(let depth, let done, let old): blocks[blocks.count - 1] = .check(depth: depth, done: done, text: old + "\n" + line)
            default: return false
            }
            return true
        }

        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            defer { afterBlank = line.isEmpty }
            if line.isEmpty { continue }
            let indent = raw.prefix { $0.isWhitespace }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            if let match = line.wholeMatch(of: /(#{1,6})\s+(.+?)\s*#*/) {
                levels.removeAll()
                blocks.append(.heading(match.1.count, String(match.2)))
            } else if line.count >= 3, let mark = line.first, "-*_".contains(mark), line.allSatisfy({ $0 == mark }) {
                levels.removeAll()
                blocks.append(.rule)
            } else if line.hasPrefix(">") {
                let words = line.drop { $0 == ">" || $0 == " " }
                if !afterBlank, case .quote(let old)? = blocks.last { blocks[blocks.count - 1] = .quote(old + "\n" + words) }
                else { levels.removeAll(); blocks.append(.quote(String(words))) }
            } else if let match = line.wholeMatch(of: /([-*+•]|\d{1,4}[.)])\s+(.+)/) {
                while let last = levels.last, last.indent > indent { levels.removeLast() }
                let written = Int(match.1.dropLast())
                if levels.isEmpty || levels[levels.count - 1].indent < indent {
                    levels.append((indent, written ?? 0))
                } else if let written {
                    // "1. 1. 1." is a valid way to write 1, 2, 3.
                    let before = levels[levels.count - 1].number
                    levels[levels.count - 1].number = written > before ? written : before + 1
                }
                let depth = levels.count - 1, words = String(match.2)
                if let check = words.wholeMatch(of: /\[([ xX])\]\s+(.+)/) {
                    blocks.append(.check(depth: depth, done: check.1 != " ", text: String(check.2)))
                } else {
                    blocks.append(.item(depth: depth, marker: written == nil ? "•" : "\(levels[depth].number)", text: words))
                }
            } else if !levels.isEmpty, !afterBlank || indent > 0, extend(line) {
                continue
            } else {
                levels.removeAll()
                if case .paragraph? = blocks.last, extend(line) { continue }
                blocks.append(.paragraph(line))
            }
        }
        return blocks
    }
}

struct VetoAskAnswer {
    let turn: PrismConversationTurn
    /// "Só decisões, fatos e riscos" brings data to organize, never to show as written.
    var parts: [VetoAskPart] {
        if !turn.isRunning, let report = turn.deSlopReport {
            return VetoAskPart.parts(PrismRichMarkdownParser.parse(report.formattedMarkdown, isRunning: false))
        }
        return VetoAskPart.parts(turn.segments)
    }
    /// What the person asked. The full instruction of a shortcut stays out of the page.
    var question: String { turn.displayPrompt ?? turn.prompt ?? "" }

    /// Only supporting material explicitly separated by the assistant starts collapsed.
    static func preview(_ parts: [VetoAskPart]) -> (parts: [VetoAskPart], more: Bool) {
        guard let index = parts.firstIndex(where: { $0.block == .heading(2, "Detalhes") || $0.block == .heading(2, "Details") }),
              index > 0, index + 1 < parts.count else { return (parts, false) }
        return (Array(parts[..<index]), true)
    }

    @MainActor static func source(_ url: URL, knowledge: MiniBoxKnowledge = .shared) async -> MiniBoxKnowledgeItem? {
        guard let id = MiniBoxKnowledgeLink.id(from: url), let source = id.split(separator: ":").first else { return nil }
        guard let origin = knowledge.sources.first(where: { $0.id == source }) else { return nil }
        if let item = await origin.items().first(where: { $0.id == id }) { return item }
        knowledge.prepare()
        return await origin.items().first { $0.id == id }
    }
}

extension AttributedString {
    /// The words that just arrived have the color of the pen.
    func fresh(_ isFresh: Bool, _ color: Color) -> Self {
        guard isFresh, let end = characters.lastIndex(where: { !$0.isWhitespace }) else { return self }
        var text = self
        let near = characters.index(end, offsetBy: -14, limitedBy: startIndex) ?? startIndex
        let start = near == startIndex ? near : characters[near...end].firstIndex(where: \.isWhitespace) ?? near
        for run in text[start...].runs where run.backgroundColor == nil { text[run.range].foregroundColor = color }
        return text
    }
}

/// An answer changes many times per second, and almost always only in its last piece.
extension VetoAskBlockView: Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.part == b.part && a.id == b.id && a.lead == b.lead && a.proof == b.proof && a.isRunning == b.isRunning && a.isHealing == b.isHealing && a.isFresh == b.isFresh
    }
}

struct VetoAskBlockView: View {
    let part: VetoAskPart
    let id: String
    var lead = false
    var proof: String? = nil
    var isRunning = false
    var isHealing = false
    var isFresh = false
    let open: () -> Void
    let broken: (String, String) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    private var palette: VetoTrace.Palette { VetoTrace.palette(scheme) }

    var body: some View {
        switch part.block {
        case .heading(let level, let text):
            words(text, role: level <= 2 ? .title : .body, weight: level <= 2 ? .bold : .semibold)
                .padding(.top, 10).accessibilityAddTraits(.isHeader)
        // A short first line is the answer itself. A long one reads as text.
        case .paragraph(let text): words(text, role: lead && text.count <= 160 ? .title : .body)
        case .quote(let text):
            words(text).foregroundStyle(palette.quiet.color).padding(.leading, 16)
                .overlay(alignment: .leading) { palette.rule.color.frame(width: 3) }
        case .item(let depth, let marker, let text):
            row(depth) {
                VetoText(marker, role: .body, id: id + ".mark", weight: .semibold).monospacedDigit()
                    .foregroundStyle(palette.focus.color)
            } text: { words(text) }
        case .check(let depth, let done, let text):
            row(depth) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .vetoIcon(20).foregroundStyle(palette.focus.color)
                    .accessibilityLabel(done ? L("Concluído") : L("Pendente"))
            } text: { words(text).foregroundStyle(done ? palette.quiet.color : palette.ink.color) }
        case .rule: palette.rule.color.frame(height: 1).padding(.vertical, 8).accessibilityHidden(true)
        case .table(let rows): table(rows)
        case .code(let language, let code):
            card(language ?? L("Código"), symbol: "chevron.left.forwardslash.chevron.right", copy: code) {
                ScrollView(.horizontal) {
                    Text(verbatim: code).vetoPlainText(17, design: .monospaced).lineSpacing(4)
                        .fixedSize().textSelection(.enabled).padding(16)
                }.fixedSize(horizontal: false, vertical: true)
            }
        case .visual(let artifact):
            PrismInlineVisual(artifact: artifact, isRunning: isRunning, isHealing: isHealing, onMermaidError: broken, onStudio: open,
                              accent: VetoTrace.mint.color)
                // The other text of the page is larger than in the MiniBox chat.
                .environment(\.miniboxScale, metrics.scaledText(by: 1.35))
                .padding(8)
                .background(VetoTrace.palette(.dark).place.color, in: RoundedRectangle(cornerRadius: VetoTrace.sheetRadius))
                .foregroundStyle(VetoTrace.palette(.dark).ink.color)
                .environment(\.colorScheme, .dark)
        case .drawing:
            VStack(alignment: .leading, spacing: 18) {
                VetoBusy(L("Desenhando…"), role: .item, id: id + ".drawing")
                VetoGhostDrawing()
            }
        }
    }

    private func row(_ depth: Int, @ViewBuilder mark: () -> some View, @ViewBuilder text: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            mark().frame(minWidth: 28 * metrics.text, alignment: .leading)
            text()
        }
        .padding(.leading, CGFloat(min(depth, 4)) * 40 * metrics.text)
        .accessibilityElement(children: .contain)
    }

    private func styled(_ raw: String) -> AttributedString {
        var text = MiniBoxMarkdownParser.inline(raw)
        for run in text.runs {
            if let url = run.link {
                text[run.range].underlineStyle = .single
                if let key = MiniBoxKnowledgeLink.id(from: url), key == proof {
                    text[run.range].backgroundColor = palette.mark.color
                    text[run.range].foregroundColor = VetoTrace.onMark.color
                }
            }
        }
        return text
    }

    private func words(_ raw: String, role: VetoTextRole = .body, weight: Font.Weight? = nil) -> some View {
        let text = styled(raw).fresh(isFresh, palette.focus.color)
        return VetoText(Text(text), role: role, id: id, weight: weight, source: String(text.characters))
            .lineSpacing(4).tint(palette.ink.color).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func table(_ rows: [[String]]) -> some View {
        card(L("Tabela"), symbol: "tablecells", copy: rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")) {
            // Whole cells when they fit, then cells that wrap, then a table that moves sideways.
            ViewThatFits(in: .horizontal) {
                grid(rows) { $0.fixedSize() }
                grid(rows) { $0.frame(minWidth: 110, idealWidth: 170, maxWidth: .infinity, alignment: .leading) }
                ScrollView(.horizontal) { grid(rows) { $0.frame(width: 220 * metrics.text, alignment: .leading) } }
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func grid<Cell: View>(_ rows: [[String]], size: @escaping (AnyView) -> Cell) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 28, verticalSpacing: 0) {
            ForEach(rows.indices, id: \.self) { i in
                if i > 0 { palette.rule.color.frame(height: 1).gridCellUnsizedAxes(.horizontal) }
                GridRow {
                    ForEach(rows[i].indices, id: \.self) { j in
                        let text = styled(rows[i][j].replacing(/<br\s*\/?>/, with: "\n"))
                        size(AnyView(
                            VetoText(Text(text), role: .item, id: id + ".\(i).\(j)", weight: i == 0 ? .semibold : .regular, source: String(text.characters))
                                .monospacedDigit().foregroundStyle(i == 0 ? palette.quiet.color : palette.ink.color)
                                .tint(palette.ink.color).textSelection(.enabled)
                        )).padding(.vertical, 10)
                    }
                }
            }
        }.padding(.horizontal, 16).padding(.vertical, 4)
    }

    private func card(_ title: String, symbol: String, copy: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: symbol).vetoIcon(14).accessibilityHidden(true)
                VetoText(title, role: .label, id: id + ".title")
                Spacer(minLength: 12)
                VetoToolButton(symbol: "arrow.up.left.and.arrow.down.right", name: L("Abrir grande"), action: open)
                VetoToolButton(symbol: "doc.on.doc", name: L("Copiar")) {
                    MiniBoxTextBridge.copyToClipboard(copy)
                    ToastHUD.shared.show(title: L("Copiado"), symbolName: "doc.on.clipboard.fill", accent: VetoTrace.mint.color)
                }
            }
            .foregroundStyle(palette.quiet.color).padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 2)
            palette.rule.color.frame(height: 1)
            content()
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(palette.place.color, in: RoundedRectangle(cornerRadius: VetoTrace.sheetRadius))
        .overlay { RoundedRectangle(cornerRadius: VetoTrace.sheetRadius).strokeBorder(palette.rule.color).allowsHitTesting(false) }
    }
}
