import MiniBoxCore
import SwiftUI

/// The text of the person, laid out in rows, with the amounts, dates and terms that are written in it.
/// Everything here is found on this Mac, by rule, before any model answers. Nothing is guessed.
struct VetoReadingScript: Equatable, Sendable {
    struct Fact: Equatable, Sendable { let value, before, after: String; let row: Int }
    struct Piece: Equatable, Sendable { let text: String; let fact: Int? }

    private(set) var rows: [[Piece]] = []
    /// Each value once, in the order it is written.
    private(set) var facts: [Fact] = []

    private static let months = "janeiro|fevereiro|março|abril|maio|junho|julho|agosto|setembro|outubro|novembro|dezembro"
    private static let pattern = try? NSRegularExpression(pattern: [
        #"(?:R\$|US\$|€|\$)\s?\d+(?:[.,]\d+)*(?:\s(?:mil|milhão|milhões|bilhões)\b)?(?:/(?:mês|ano|dia|hora)\b)?"#,
        #"\d+(?:[.,]\d+)*\s?%"#,
        #"\b\d{1,2}º?\sde\s(?:"# + months + #")(?:\sde\s\d{4})?"#,
        #"\b\d{1,2}/\d{1,2}(?:/\d{2,4})?\b"#,
        #"\b\d{1,2}(?::\d{2}|h\d{0,2})\b"#,
        #"\b\d+\s(?:minutos?|horas?|dias?|semanas?|mês|meses|anos?)\b"#,
        #"\b(?:segunda|terça|quarta|quinta|sexta)-feira\b"#
    ].joined(separator: "|"), options: .caseInsensitive)

    init(_ lines: [String], columns: Int) {
        var known: [String: Int] = [:]
        // The scene shows the beginning of a very long text. The reading itself uses all of it.
        for line in lines.lazy.map({ $0.trimmingCharacters(in: .whitespaces) }).filter({ !$0.isEmpty }).prefix(240) {
            let line = String(line.prefix(1200))
            var words: [(text: String, fact: Int?, glued: Bool)] = [], from = line.startIndex
            func plain(_ part: Substring, _ glued: Bool) {
                for (i, word) in part.split(separator: " ").enumerated() {
                    words.append((String(word), nil, i == 0 && glued && part.first != " "))
                }
            }
            let found = Self.pattern?.matches(in: line, range: NSRange(line.startIndex..., in: line)) ?? []
            var fresh: [(Int, Range<String.Index>)] = []
            for match in found {
                guard let range = Range(match.range, in: line) else { continue }
                plain(line[from..<range.lowerBound], from != line.startIndex)
                let value = String(line[range]), key = value.lowercased().filter { !$0.isWhitespace }
                let index = known[key] ?? known.count
                if known[key] == nil { known[key] = index; fresh.append((index, range)) }
                let before = range.lowerBound > line.startIndex ? line[line.index(before: range.lowerBound)] : " "
                words.append((value, index, before != " "))
                from = range.upperBound
            }
            plain(line[from...], from != line.startIndex)

            var row: [Piece] = [], length = 0, place: [Int: Int] = [:]
            for word in words {
                if !word.glued, length > 0, length + 1 + word.text.count > columns { rows.append(row); row = []; length = 0 }
                let text = (word.glued || length == 0 ? "" : " ") + word.text
                if word.fact == nil, let last = row.last, last.fact == nil { row[row.count - 1] = Piece(text: last.text + text, fact: nil) }
                else if word.fact != nil, text.hasPrefix(" ") { row += [Piece(text: " ", fact: nil), Piece(text: word.text, fact: word.fact)] }
                else { row.append(Piece(text: text, fact: word.fact)) }
                length += text.count
                if let fact = word.fact, place[fact] == nil { place[fact] = rows.count }
            }
            if !row.isEmpty { rows.append(row) }
            for (index, range) in fresh {
                facts.append(Fact(value: String(line[range]), before: Self.words(line[..<range.lowerBound], last: true),
                                  after: Self.words(line[range.upperBound...], last: false), row: place[index] ?? 0))
            }
            rows.append([])
        }
        if rows.last?.isEmpty == true { rows.removeLast() }
    }

    /// The words of the same sentence beside a value, which say what it is about.
    private static func words(_ text: Substring, last: Bool) -> String {
        let ends: Set<Character> = [".", "!", "?", ";"]
        let all = text.split(separator: " ")
        var taken: [Substring] = []
        for word in last ? Array(all.reversed()) : Array(all) {
            let closes = word.last.map(ends.contains) == true
            if last && closes { break }
            taken.append(word)
            if closes || taken.count == (last ? 4 : 7) { break }
        }
        return (last ? taken.reversed() : taken).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:!?|"))
    }
}

/// The wait shows the work: a light goes down the real text, and what it finds flies to the list beside it.
struct VetoReadingScene: View {
    let model: PresentationStageModel
    let size: CGSize
    var showsFacts = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.vetoWait) private var wait
    @State private var started = Date().timeIntervalSinceReferenceDate

    /// Seconds the light stays on one row.
    static let pace = 0.3

    private struct Frame {
        let page, list: CGRect
        let row, slot: CGFloat
        let slots: Int
    }

    private var frame: Frame {
        let text = metrics.text, wide = size.width > 800 * text, top = 40 * text
        let slot = 84 * text
        guard showsFacts else {
            return Frame(page: CGRect(origin: .zero, size: size), list: .zero, row: 34 * text, slot: slot, slots: 0)
        }
        let page = wide ? CGRect(x: 0, y: top, width: size.width * 0.52, height: size.height - top)
            : CGRect(x: 0, y: top, width: size.width, height: size.height * 0.46 - top)
        let list = wide ? CGRect(x: page.maxX + 64, y: top, width: size.width - page.maxX - 64, height: size.height - top)
            : CGRect(x: 0, y: page.maxY + top + 12, width: size.width, height: size.height - page.maxY - top - 12)
        return Frame(page: page, list: list, row: 36 * text, slot: slot, slots: max(1, Int(list.height / slot)))
    }

    var body: some View {
        let frame = frame, letter = 20 * metrics.text
        let script = VetoReadingScript((model.source?.lines ?? []).prefix(240).compactMap(VetoProof.shown), columns: max(16, Int(frame.page.width / (letter * 0.5))))
        VetoTicking { time in
            Canvas { context, _ in
                let elapsed: TimeInterval? = time.map { wait == .live ? max(0, $0 - started) : $0 }
                draw(&context, frame, script, elapsed)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityElement().accessibilityLabel(script.facts.isEmpty ? L("Lendo o texto") : L("Já no texto: ") + script.facts.prefix(frame.slots).map(\.value).joined(separator: ", "))
    }

    private func words(_ text: String, _ points: CGFloat, _ weight: Font.Weight, _ color: Color) -> Text {
        Text(verbatim: text).vetoDrawn(points * metrics.text, weight: weight).foregroundStyle(color)
    }

    private static func ease(_ value: Double) -> Double {
        let x = min(1, max(0, value))
        return 1 - pow(1 - x, 3)
    }

    private func draw(_ context: inout GraphicsContext, _ frame: Frame, _ script: VetoReadingScript, _ elapsed: TimeInterval?) {
        let palette = VetoTrace.palette(scheme), text = metrics.text
        let page = frame.page, shown = Int(page.height / frame.row), count = max(script.rows.count, 1)
        // Where the light is, in rows. After the last row it rests a little and goes round again; what was read stays read.
        let round = Double(max(count, script.rows.isEmpty ? shown : 0)) + 3
        let turn = elapsed.map { $0 / Self.pace } ?? .infinity
        let light = turn.isFinite ? turn.truncatingRemainder(dividingBy: round) - 0.5 : -10
        let readAll = turn >= round
        // A long text goes up under the light, as on a teleprompter.
        let scroll = min(max(0, light - Double(shown) * 0.45), max(0, Double(count - shown)))
        func y(_ row: Double) -> CGFloat { page.minY + CGFloat(row - scroll) * frame.row }

        if showsFacts {
            let title = context.resolve(words(L("O seu texto"), 16, .semibold, palette.quiet.color))
            context.draw(title, at: CGPoint(x: page.minX, y: page.minY - 40 * text), anchor: .topLeading)
        }
        if let elapsed { beam(&context, page, script.rows.isEmpty && model.picture == nil ? nil : y(light + 0.5), palette, elapsed, model.picture, turn) }

        var places: [Int: CGPoint] = [:]
        if script.rows.isEmpty {
            if model.picture == nil {
                let widths = [0.92, 0.8, 0.96, 0.62, 0.0, 0.88, 0.94, 0.5]
                for row in 0..<shown where widths[row % 8] > 0 {
                    ghost(&context, CGRect(x: page.minX, y: page.minY + CGFloat(row) * frame.row + 8, width: page.width * widths[row % 8], height: 14 * text), elapsed, row, palette)
                }
            }
        }
        let first = max(0, Int(scroll)), last = min(script.rows.count, first + shown + 2)
        if first < last {
            for row in first..<last {
                let middle = y(Double(row) + 0.5), ahead = light - Double(row)
                let edge = min(1, max(0, (middle - page.minY + frame.row * 0.5) / frame.row), max(0, (page.maxY - middle) / (frame.row * 1.6)))
                let read = readAll || ahead > 0 || elapsed == nil, glow = max(0, 1 - abs(ahead) / 1.4)
                var x = page.minX
                for piece in script.rows[row] {
                    let marks = piece.fact != nil && read
                    let color = marks ? palette.focus.color : glow > 0.25 ? palette.ink.color : palette.quiet.color
                    let resolved = context.resolve(words(piece.text, 20, piece.fact == nil ? .regular : .semibold, color))
                    let box = resolved.measure(in: CGSize(width: CGFloat.infinity, height: frame.row))
                    var copy = context
                    copy.opacity = edge * (read ? 1 : 0.72 + 0.28 * glow)
                    if marks {
                        // The mark opens from the left as the light passes.
                        let open = readAll || elapsed == nil ? 1 : Self.ease(ahead / 1.2)
                        let rect = CGRect(x: x - 3, y: middle - box.height / 2 - 2, width: (box.width + 6) * open, height: box.height + 4)
                        copy.fill(Path(roundedRect: rect, cornerRadius: MiniBoxTheme.Radius.small), with: .color(palette.focus.color.opacity(0.13 + 0.25 * glow)))
                        if let fact = piece.fact, places[fact] == nil { places[fact] = CGPoint(x: x, y: middle) }
                    }
                    copy.draw(resolved, at: CGPoint(x: x, y: middle), anchor: .leading)
                    x += box.width
                }
            }
        }
        if frame.slots > 0 { list(&context, frame, script, places, light: light, readAll: readAll, elapsed: elapsed, palette) }
    }

    /// The light itself: a thin line with a soft tail over what it has just read.
    private func beam(_ context: inout GraphicsContext, _ page: CGRect, _ at: CGFloat?, _ palette: VetoTrace.Palette, _ elapsed: TimeInterval,
                      _ picture: NSImage?, _ turn: Double) {
        var area = page, line = at
        if let picture, model.source?.lines.contains(where: { !$0.isEmpty }) != true, picture.size.width > 0, picture.size.height > 0 {
            let ratio = min(page.width / picture.size.width, page.height / picture.size.height)
            area = CGRect(x: page.minX, y: page.minY, width: picture.size.width * ratio, height: picture.size.height * ratio)
            context.draw(Image(nsImage: picture), in: area)
            line = area.minY + area.height * CGFloat(0.5 - 0.5 * cos(turn / 6))
        }
        guard let line, line > area.minY - 4, line < area.maxY + 4 else { return }
        let tail = min(120 * metrics.text, line - area.minY), left = area.minX - 16, width = area.width + 32
        let color = palette.focus.color
        if tail > 1 {
            context.fill(Path(CGRect(x: left, y: line - tail, width: width, height: tail)),
                         with: .linearGradient(Gradient(colors: [color.opacity(0), color.opacity(0.14)]), startPoint: CGPoint(x: 0, y: line - tail), endPoint: CGPoint(x: 0, y: line)))
        }
        let sides = Gradient(stops: [.init(color: color.opacity(0), location: 0), .init(color: color, location: 0.12),
                                     .init(color: color, location: 0.7), .init(color: color.opacity(0), location: 1)])
        context.fill(Path(CGRect(x: left, y: line - 1, width: width, height: 2)),
                     with: .linearGradient(sides, startPoint: CGPoint(x: left, y: 0), endPoint: CGPoint(x: left + width, y: 0)))
    }

    private func list(_ context: inout GraphicsContext, _ frame: Frame, _ script: VetoReadingScript, _ places: [Int: CGPoint],
                      light: Double, readAll: Bool, elapsed: TimeInterval?, _ palette: VetoTrace.Palette) {
        let text = metrics.text, area = frame.list
        /// From 0, still in the text, to 1, in its place in the list.
        func arrival(_ fact: VetoReadingScript.Fact) -> Double {
            readAll || elapsed == nil ? 1 : min(1, max(0, (light - Double(fact.row) - 0.4) / 2.6))
        }
        let found = script.facts.filter { arrival($0) >= 1 }.count
        let title = found == 0 ? L("Procurando valores, datas e prazos") : found == 1 ? L("1 achado no texto") : L("\(found) achados no texto")
        context.draw(context.resolve(words(title, 16, .semibold, found == 0 ? palette.quiet.color : palette.focus.color)),
                     at: CGPoint(x: area.minX, y: area.minY - 40 * text), anchor: .topLeading)

        // When there are more than fit, the newest ones stay in sight and the older ones go up.
        let going = script.facts.reduce(0.0) { $0 + Self.ease(arrival($1) * 2) }
        let lift = max(0, going - Double(frame.slots))
        var clipped = context
        clipped.clip(to: Path(CGRect(x: area.minX - 8, y: area.minY, width: area.width + 16, height: CGFloat(frame.slots) * frame.slot + 2)))
        for index in 0..<max(frame.slots + 1, script.facts.count) {
            let top = area.minY + CGFloat(Double(index) - lift) * frame.slot
            guard top > area.minY - frame.slot, top < area.minY + CGFloat(frame.slots) * frame.slot else { continue }
            clipped.fill(Path(CGRect(x: area.minX, y: top, width: area.width, height: 1)), with: .color(palette.rule.color))
            let fact = script.facts.indices.contains(index) ? script.facts[index] : nil
            let here = fact.map(arrival) ?? 0
            if here < 1 {
                var faint = clipped
                faint.opacity = (1 - here) * max(0.3, 1 - 0.18 * Double(index) + 0.18 * lift)
                ghost(&faint, CGRect(x: area.minX, y: top + 20 * text, width: min(area.width, 170 * text), height: 20 * text), elapsed, index * 2, palette)
                ghost(&faint, CGRect(x: area.minX, y: top + 52 * text, width: min(area.width, CGFloat([330, 270, 360, 240][index % 4]) * text), height: 12 * text), elapsed, index * 2 + 1, palette)
            }
            guard let fact, here > 0 else { continue }
            let value = context.resolve(words(fact.value, 28, .bold, palette.focus.color))
            let end = CGPoint(x: area.minX, y: top + 30 * text)
            if here < 1, let start = places[index] {
                // On its way it is over both columns, and grows from the size of the text to the size of the list.
                let go = Self.ease(here), grow = 20.0 / 28 + (1 - 20.0 / 28) * go
                var flying = context
                flying.translateBy(x: start.x + (end.x - start.x) * go, y: start.y + (end.y - start.y) * go - sin(go * .pi) * 36 * text)
                flying.scaleBy(x: grow, y: grow)
                flying.draw(value, at: .zero, anchor: .leading)
            } else {
                clipped.draw(value, at: end, anchor: .leading)
            }
            var beside = clipped
            beside.opacity = Self.ease((here - 0.6) / 0.4)
            let around = [fact.before, fact.value, fact.after].filter { !$0.isEmpty }.joined(separator: " ")
            let line = context.resolve(words(around, 18, .regular, palette.quiet.color))
            // One line only: what does not fit fades at the edge.
            let row = CGRect(x: area.minX, y: top + 48 * text, width: area.width, height: 26 * text)
            let wide = line.measure(in: CGSize(width: CGFloat.infinity, height: row.height)).width
            if wide > row.width {
                beside.clipToLayer { layer in
                    layer.fill(Path(row), with: .linearGradient(Gradient(stops: [.init(color: .black, location: 0.86), .init(color: .clear, location: 1)]),
                                                               startPoint: CGPoint(x: row.minX, y: 0), endPoint: CGPoint(x: row.maxX, y: 0)))
                }
            }
            beside.draw(line, at: CGPoint(x: row.minX, y: row.midY), anchor: .leading)
        }
    }

    private func ghost(_ context: inout GraphicsContext, _ rect: CGRect, _ elapsed: TimeInterval?, _ order: Int, _ palette: VetoTrace.Palette) {
        let path = Path(roundedRect: rect, cornerRadius: MiniBoxTheme.Radius.small)
        context.fill(path, with: .color(palette.rule.color))
        guard let elapsed else { return }
        let turn = elapsed / 2 - Double(order) * 0.09, middle = rect.minX + rect.width * CGFloat(-0.5 + 2.4 * (turn - turn.rounded(.down)))
        let glow = palette.focus.color
        context.fill(path, with: .linearGradient(Gradient(colors: [glow.opacity(0), glow.opacity(0.45), glow.opacity(0)]),
                                                 startPoint: CGPoint(x: middle - rect.width * 0.4, y: 0), endPoint: CGPoint(x: middle + rect.width * 0.4, y: 0)))
    }
}
