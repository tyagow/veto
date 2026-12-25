import MiniBoxCore
import SwiftUI

// What the reader has to do, with the reason beside it. One light page, one color, nothing else to look at.

/// What the three task templates share: one clock that starts when the words can be read, and the same fields.
class PresentationTaskDrawing: PresentationDrawing {
    /// Seconds since the current task could be read.
    fileprivate var clock: CGFloat = 0
    fileprivate var current = 0
    /// The task that is leaving, only when the reader went forward.
    fileprivate var last: Int?

    override func step(_ m: PresentationMoment) {
        let item = min(max(0, m.item), max(0, items.count - 1))
        if m.still { current = item; last = nil; clock = 9; return }
        guard m.see > 0 else { current = item; last = nil; clock = 0; return }
        if item != current { last = item > current ? current : nil; current = item; clock = 0 } else { clock += m.dt }
    }

    /// The column of the words. Lines longer than this are hard to come back from.
    fileprivate func column(_ m: PresentationMoment) -> CGRect {
        let home = m.home, width = min(home.width, 1_380 * m.u * pow(m.layout.text, 0.3))
        return CGRect(x: m.layout.isWide ? home.midX - width / 2 : home.minX, y: home.minY, width: width, height: home.height)
    }

    /// The facts in one row: the deadline on the one color of the page, who waits beside it in plain words.
    fileprivate func facts(_ pen: PresentationPen, _ item: PresentationItem, at origin: CGPoint, width: CGFloat, _ m: PresentationMoment, opacity: CGFloat, stacked: Bool = false) {
        var x = origin.x, y = origin.y
        let size = m.label * 1.15, high = size * 2
        for fact in item.facts {
            let isDue = fact.name == L("Até"), words = "\(fact.name) \(fact.value)", pad = isDue ? size * 0.8 : 0
            var room = origin.x + width - x
            let whole = pen.letters.width(words, size, .bold) + 2 * pad + 4
            if x > origin.x, stacked || whole > room { x = origin.x; y += high * 1.1; room = width }
            let wide = min(room, whole), box = CGRect(x: x, y: y, width: wide, height: high)
            if isDue { pen.faded(opacity).fill(Path(roundedRect: box, cornerRadius: high * 0.24), pen.lite) }
            pen.label(words, in: box.insetBy(dx: pad, dy: size * 0.35), size: size, weight: .bold, align: .leading,
                      color: isDue ? pen.surface.onLite.color : pen.ink, opacity: opacity)
            x += wide + size
        }
    }
    fileprivate func factsHeight(_ m: PresentationMoment) -> CGFloat { items.contains { !$0.facts.isEmpty } ? m.label * 2.3 : 0 }

    /// Words come one after the other, each where it stays.
    fileprivate func reveal(_ from: CGFloat, _ count: Int) -> (Int) -> CGFloat {
        let each = min(0.05, 0.4 / CGFloat(max(1, count)))
        return { [clock] index in presentationRamp(clock, from + CGFloat(index) * each, from + CGFloat(index) * each + 0.24) }
    }

    /// A closed window has no words: lines stand for them.
    fileprivate func line(_ pen: PresentationPen, _ rect: CGRect, _ color: Color, _ opacity: CGFloat = 1) {
        pen.faded(opacity).fill(Path(roundedRect: rect, cornerRadius: rect.height / 2), color)
    }
}

// MARK: - Contexto e tarefa

/// First what happened, then a line that leads to what it asks for.
final class PresentationReason: PresentationTaskDrawing {
    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let closed = 1 - presentationRamp(m.open, 0, 0.4)
        if closed > 0.01 {
            let box = m.area, high = min(box.height, box.width * 0.5), top = box.midY - high / 2, x = box.minX + high * 0.1, thick = high * 0.1
            line(pen, CGRect(x: x - thick * 0.15, y: top + thick, width: thick * 0.3, height: high * 0.66), pen.ink, closed)
            pen.faded(closed).circle(CGPoint(x: x, y: top + thick), thick * 0.5, pen.ink)
            line(pen, CGRect(x: x + high * 0.2, y: top + thick * 0.5, width: box.width * 0.5, height: thick), pen.ink, 0.3 * closed)
            line(pen, CGRect(x: x + high * 0.2, y: top + thick * 2.2, width: box.width * 0.36, height: thick), pen.ink, 0.3 * closed)
            pen.faded(closed).circle(CGPoint(x: x, y: top + high * 0.78), thick * 1.15, pen.lite, line: thick * 0.3)
            line(pen, CGRect(x: x + high * 0.2, y: top + high * 0.66, width: box.width * 0.62, height: high * 0.24), pen.ink, closed)
        }
        guard m.see > 0 else { return }
        let area = column(m), u = m.u, indent = 92 * u, width = area.width - indent, gap = 74 * u * m.layout.spacing
        let row = factsHeight(m), free = area.height - gap - row - 30 * u
        let reasons = pen.letters.paragraphs(items.map(\.context), size: 56 * u * m.layout.large, least: 17, weight: .medium, box: CGSize(width: width * 0.9, height: free * 0.42), leading: 1.22, balanced: true)
        let tasks = pen.letters.paragraphs(items.map(\.said), marks: [], size: 112 * u * m.layout.large, least: 22, weight: .heavy, box: CGSize(width: width, height: free * 0.58), leading: 1.06, balanced: true)
        let high = reasons.map(\.height).max() ?? 0, low = tasks.map(\.height).max() ?? 0
        let top = area.minY + max(0, (area.height - high - gap - low - 30 * u - row) * 0.42), x = area.minX + indent
        let second = top + high + gap
        for index in [last, current].compactMap({ $0 }) {
            let isOld = index != current, out = isOld ? 1 - presentationRamp(clock, 0, 0.13) : 1
            guard out > 0 else { continue }
            let reason = reasons[index], task = tasks[index]
            // A short reason stands next to its task, so the two are read as one thing.
            pen.paragraph(reason, at: CGPoint(x: x, y: top + high - reason.height), color: pen.ink, opacity: m.see * out, reveal: isOld ? { _ in 1 } : reveal(0.1, reason.words.count))
            pen.paragraph(task, at: CGPoint(x: x, y: second), color: pen.ink, opacity: m.see * out, reveal: isOld ? { _ in 1 } : reveal(0.95, task.words.count))
            facts(pen, items[index], at: CGPoint(x: x, y: second + task.height + 30 * u), width: width, m, opacity: m.see * out * (isOld ? 1 : presentationRamp(clock, 1.3, 1.6)))
        }
        let reason = reasons[current], way = presentationRamp(clock, 0.45, 0.95), spine = area.minX + 26 * u
        let from = CGPoint(x: spine, y: top + high - reason.height + reason.lineHeight / 2), to = CGPoint(x: spine, y: second + tasks[current].lineHeight / 2)
        if items[current].context.isEmpty == false {
            pen.circle(from, 11 * u * presentationRamp(clock, 0, 0.25), pen.ink)
            var path = Path()
            path.move(to: from)
            path.addLine(to: CGPoint(x: spine, y: presentationLerp(from.y, to.y, way)))
            if way > 0 { pen.stroke(path, pen.ink, 6 * u) }
        }
        let pop = presentationRamp(clock, 0.85, 1.1)
        pen.circle(to, 26 * u * (pop + 0.25 * sin(pop * .pi)), pen.lite, line: pop > 0.02 ? 6 * u : 0)
    }
}

// MARK: - Só a próxima

/// One task on the page. Going on checks it, and the next one takes the same place.
final class PresentationNext: PresentationTaskDrawing {
    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let closed = 1 - presentationRamp(m.open, 0, 0.4)
        if closed > 0.01 {
            let box = m.area, radius = min(box.height * 0.3, box.width * 0.13), x = box.minX + radius * 3, wide = box.maxX - x
            pen.faded(closed).circle(CGPoint(x: box.minX + radius * 1.3, y: box.midY), radius, pen.lite, line: radius * 0.24)
            line(pen, CGRect(x: x, y: box.midY - radius * 0.75, width: wide * 0.9, height: radius * 0.6), pen.ink, closed)
            line(pen, CGRect(x: x, y: box.midY + radius * 0.2, width: wide * 0.6, height: radius * 0.6), pen.ink, closed)
        }
        guard m.see > 0 else { return }
        let area = column(m), u = m.u, radius = 62 * u * min(1.5, m.layout.large), indent = 2 * radius + 56 * u, width = area.width - indent
        let hasContext = items.contains { !$0.context.isEmpty }, gap = 40 * u * m.layout.spacing, row = factsHeight(m)
        let free = area.height - (hasContext ? gap : 0) - (row > 0 ? row + gap : 0)
        let tasks = pen.letters.paragraphs(items.map(\.said), size: 124 * u * m.layout.large, least: 22, weight: .heavy, box: CGSize(width: width, height: free * (hasContext ? 0.6 : 0.9)), leading: 1.06, balanced: true)
        let reasons = pen.letters.paragraphs(items.map(\.context), size: 50 * u * m.layout.large, least: 17, weight: .medium, box: CGSize(width: width * 0.92, height: free * 0.4), leading: 1.24, balanced: true)
        let high = tasks.map(\.height).max() ?? 0, low = hasContext ? reasons.map(\.height).max() ?? 0 : 0
        let top = area.minY + max(0, (area.height - high - low - (hasContext ? gap : 0) - (row > 0 ? row + gap : 0)) * 0.42), x = area.minX + indent
        // The old task stays while it is checked.
        let change: CGFloat = last == nil ? 0 : 0.5
        for index in [last, current].compactMap({ $0 }) {
            let isOld = index != current, out = isOld ? 1 - presentationRamp(clock, 0.36, 0.48) : 1
            guard out > 0 else { continue }
            let task = tasks[index], reason = reasons[index], y = top + task.height + gap
            pen.paragraph(task, at: CGPoint(x: x, y: top), color: pen.ink, opacity: m.see * out, reveal: isOld ? { _ in 1 } : reveal(change + 0.05, task.words.count))
            if !items[index].context.isEmpty {
                pen.paragraph(reason, at: CGPoint(x: x, y: y), color: pen.ink, opacity: m.see * out, reveal: isOld ? { _ in 1 } : reveal(change + 0.45, reason.words.count))
            }
            facts(pen, items[index], at: CGPoint(x: x, y: items[index].context.isEmpty ? y : y + reason.height + gap * 0.8), width: width, m,
                  opacity: m.see * out * (isOld ? 1 : presentationRamp(clock, change + 0.8, change + 1.1)))
        }
        let center = CGPoint(x: area.minX + radius + 6 * u, y: top + tasks[current].lineHeight / 2)
        if last != nil, clock < 0.5 {
            let fill = presentationRamp(clock, 0, 0.16), out = 1 - presentationRamp(clock, 0.4, 0.5)
            let mark = pen.faded(out)
            mark.circle(center, radius * (1 + 0.08 * sin(fill * .pi)), pen.ink)
            var check = Path()
            check.move(to: CGPoint(x: -0.4, y: 0.03)); check.addLine(to: CGPoint(x: -0.11, y: 0.34)); check.addLine(to: CGPoint(x: 0.43, y: -0.3))
            mark.stroke(check.trimmedPath(from: 0, to: presentationRamp(clock, 0.08, 0.3)).applying(CGAffineTransform(translationX: center.x, y: center.y).scaledBy(x: radius, y: radius)),
                        pen.lite, radius * 0.2)
        } else {
            let turn = presentationRamp(clock, change, change + 0.45)
            var ring = Path()
            ring.addArc(center: center, radius: radius - 5 * u, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * turn), clockwise: false)
            pen.faded(turn).circle(center, radius * 0.5, pen.lite)
            pen.stroke(ring, pen.ink, 10 * u)
        }
    }
}

// MARK: - Tudo numa página

/// The whole list, still. One mark goes from line to line and opens into the reason.
final class PresentationPage: PresentationTaskDrawing {
    private var place: PresentationWeight
    private var tall: PresentationWeight
    private var hasPlace = false

    override init(_ theme: PresentationTheme) {
        place = PresentationWeight(0, 130, 19)
        tall = PresentationWeight(0, 130, 19)
        super.init(theme)
    }

    private var hasSide: Bool { items.contains { !$0.context.isEmpty || !$0.facts.isEmpty } }

    private struct Plan { var rows: [CGRect]; var words: [PresentationLetters.Paragraph]; var side: CGRect; var indent: CGFloat }

    private func plan(_ m: PresentationMoment, _ letters: PresentationLetters) -> Plan {
        let home = m.home, u = m.u, isTall = m.layout.size.height > m.layout.size.width, indent = 78 * u
        var list = home, side = CGRect.zero
        if hasSide, isTall {
            list.size.height = home.height * 0.56
            side = CGRect(x: home.minX, y: home.minY + home.height * 0.6, width: home.width, height: home.height * 0.4)
        } else if hasSide {
            list.size.width = home.width * 0.54
            side = CGRect(x: list.maxX, y: home.minY, width: home.width - list.width, height: home.height)
        }
        let count = CGFloat(items.count), gap = 10 * u
        let words = letters.paragraphs(items.map(\.said), size: 58 * u * m.layout.large, least: 16, weight: .bold,
                                       box: CGSize(width: list.width - indent - 40 * u, height: (list.height - gap * (count - 1)) / count - 30 * u), leading: 1.12)
        let spare = list.height - words.map(\.height).reduce(0, +) - gap * (count - 1), pad = min(34 * u * m.layout.spacing, max(12 * u, spare / count / 2))
        let all = words.map { $0.height + 2 * pad }.reduce(0, +) + gap * (count - 1)
        var y = list.minY + max(0, (list.height - all) * (isTall ? 0 : 0.5)), rows: [CGRect] = []
        for word in words {
            rows.append(CGRect(x: list.minX, y: y, width: list.width, height: word.height + 2 * pad))
            y += word.height + 2 * pad + gap
        }
        return Plan(rows: rows, words: words, side: side, indent: indent)
    }

    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let closed = 1 - presentationRamp(m.open, 0, 0.4)
        if closed > 0.01 {
            let box = m.area, count = CGFloat(min(5, max(2, items.count))), step = box.height / count, side = box.width * 0.6
            let faint = pen.faded(closed)
            faint.fill(Path(roundedRect: CGRect(x: box.minX + side, y: box.minY, width: box.width - side, height: box.height), cornerRadius: MiniBoxTheme.Radius.floating * m.u), pen.lite)
            faint.fill(Path(roundedRect: CGRect(x: box.minX, y: box.minY, width: side + 20 * m.u, height: step), cornerRadius: MiniBoxTheme.Radius.floating * m.u), pen.lite)
            for index in 0..<Int(count) {
                line(pen, CGRect(x: box.minX + step * 0.35, y: box.minY + step * (CGFloat(index) + 0.36), width: side * (0.6 + 0.2 * Self.noise(index, 9)), height: step * 0.28), pen.ink, closed * (index == 0 ? 1 : 0.4))
            }
        }
        guard m.see > 0 else { hasPlace = false; return }
        let plan = plan(m, pen.letters), row = plan.rows[current], u = m.u, isTall = m.layout.size.height > m.layout.size.width
        place.to = row.minY
        tall.to = row.height
        if !hasPlace { place.x = row.minY; tall.x = row.height; place.v = 0; tall.v = 0; hasPlace = true }
        place.step(m.dt, still: m.still)
        tall.step(m.dt, still: m.still)
        let corner = MiniBoxTheme.Radius.floating * 2 * u, page = pen.faded(m.see)
        // It leans while it travels, like something with weight.
        let lean = presentationClamp(abs(place.v) * 0.012, 0, 16 * u)
        var mark = CGRect(x: row.minX, y: place.x + lean / 2, width: row.width, height: max(8, tall.x - lean))
        if hasSide {
            if !isTall { mark.size.width += corner }
            page.fill(Path(roundedRect: plan.side, cornerRadius: corner), pen.lite)
        }
        page.fill(Path(roundedRect: mark, cornerRadius: min(corner, mark.height / 2)), pen.lite)
        for index in items.indices {
            let line = plan.rows[index], near = presentationClamp(1 - abs(place.x - line.minY) / max(1, line.height * 0.7)), words = plan.words[index]
            let color = near > 0.5 ? pen.surface.onLite.color : pen.ink, opacity = m.see * (0.72 + 0.28 * near)
            pen.paragraph(words, at: CGPoint(x: line.minX + plan.indent, y: line.midY - words.height / 2), color: color, opacity: opacity)
            pen.label(index < current ? "✓" : "\(index + 1)", in: CGRect(x: line.minX + 12 * u, y: line.midY - words.height / 2, width: plan.indent - 24 * u, height: words.lineHeight),
                      size: words.size * 0.8, weight: .bold, color: color, opacity: opacity)
        }
        guard hasSide else { return }
        let inside = plan.side.insetBy(dx: 52 * u, dy: 44 * u), low = factsHeight(m) * CGFloat(items.map(\.facts.count).max() ?? 0), shown = pen.on(.init(pen.surface.lite, ink: pen.surface.onLite, lite: pen.surface.ink, onLite: pen.surface.onInk, onInk: pen.surface.lite))
        // A task whose reason is not in the text says so, instead of leaving a hole.
        let reasons = pen.letters.paragraphs(items.map { $0.context.isEmpty ? L("O texto não diz o motivo.") : $0.context }, size: 54 * u * m.layout.large, least: 16, weight: .semibold, box: CGSize(width: inside.width, height: inside.height - low - 30 * u), leading: 1.24)
        for index in [last, current].compactMap({ $0 }) {
            let isOld = index != current, out = isOld ? 1 - presentationRamp(clock, 0, 0.12) : 1
            guard out > 0 else { continue }
            let reason = reasons[index]
            shown.paragraph(reason, at: inside.origin, color: shown.ink, opacity: m.see * out, reveal: isOld ? { _ in 1 } : reveal(0.22, reason.words.count))
            facts(shown, items[index], at: CGPoint(x: inside.minX, y: inside.maxY - low), width: inside.width, m, opacity: m.see * out * (isOld ? 1 : presentationRamp(clock, 0.55, 0.8)), stacked: true)
        }
    }
}
