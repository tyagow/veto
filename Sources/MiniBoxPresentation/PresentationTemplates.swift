import AppKit
import MiniBoxCore
import SwiftUI

// MARK: - Dois mundos

/// Both options live in the same place. A liquid edge passes over them, and only what is different changes.
final class PresentationWorlds: PresentationDrawing {
    /// Where the edge is, as a part of the width. What is right of it belongs to the second option.
    private var edge = PresentationWeight(0.64, 46, 11.5)
    private var shown: [PresentationWeight]
    /// The reader holds the edge, or left it on the other side.
    var held: CGFloat?
    var turned: Int?
    private var lastBeat = -1

    /// The two colors stay around the paper; the words and the handle leave.
    override var behindPaper: CGFloat { 1 }

    override init(_ theme: PresentationTheme) {
        shown = theme.rows.map { _ in PresentationWeight(0, 60, 15) }
        super.init(theme)
    }

    private static func rest(_ m: PresentationMoment) -> CGFloat { 50 * m.u / max(1, m.layout.size.width) }
    /// The round handle, for the pointer.
    func handle(_ layout: PresentationLayout) -> CGPoint {
        CGPoint(x: min(max(edge.x, 0), 1) * layout.size.width, y: layout.size.height * 0.5)
    }

    func side(_ item: Int) -> Int { turned ?? PresentationTheme.side(beat: max(0, item)) }

    override func step(_ m: PresentationMoment) {
        if m.beat != lastBeat { turned = nil; lastBeat = m.beat }
        let rest = Self.rest(m)
        // Closed, the title has the larger side for itself.
        edge.to = !m.isOpen ? 0.64 : held.map { presentationClamp($0, rest, 1 - rest) } ?? (side(m.item) == 0 ? 1 - rest : rest)
        edge.step(m.dt, still: m.still)
        for index in shown.indices {
            shown[index].to = m.isOpen && index < PresentationTheme.rowsShown(beat: max(0, m.item)) ? 1 : 0
            shown[index].step(m.dt, still: m.still)
        }
    }

    /// The line between the two sides, from top to bottom.
    private func line(_ m: PresentationMoment) -> [CGPoint] {
        let size = m.window, bend = presentationClamp(edge.v * 0.13, -0.2, 0.2) * size.width
        return (0...50).map { index in
            let y = size.height * CGFloat(index) / 50, part = (CGFloat(index) - 25) / 25, at = y / m.u
            let wave = m.still ? 0 : (sin(at * 0.0085 + m.now * 1.7) * 13 + sin(at * 0.019 - m.now * 1.1) * 5) * m.u
            return CGPoint(x: edge.x * size.width - bend * (1 - pow(abs(part), 1.7)) * 0.9 + bend * 0.45 + wave, y: y)
        }
    }

    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let points = line(m), size = m.window
        world(0, pen.on(pen.palette.worlds[0]), m)
        var other = Path()
        other.addLines(points + [CGPoint(x: size.width + 40, y: size.height), CGPoint(x: size.width + 40, y: 0)])
        other.closeSubpath()
        world(1, pen.on(pen.palette.worlds[1]).clipped(other), m)
        var seam = Path()
        seam.addLines(points)
        if pen.surface.edge != nil || !pen.palette.isLight { pen.stroke(seam, pen.palette.worlds[1].lite.color, 5 * m.u) }
        guard m.open > 0.9, !m.isCovered else { return }
        let grip = pen.faded(presentationRamp(m.open, 0.95, 1)), at = CGPoint(x: presentationClamp(points[25].x, 46 * m.u, size.width - 46 * m.u), y: points[25].y), r = 40 * m.u
        grip.circle(at, r, pen.palette.worlds[0].ink.color, line: 5 * m.u, lineColor: pen.palette.worlds[0].onInk.color)
        for way in [-1.0, 1] as [CGFloat] {
            var arrow = Path()
            arrow.move(to: CGPoint(x: at.x + way * r * 0.28, y: at.y - r * 0.22))
            arrow.addLine(to: CGPoint(x: at.x + way * r * 0.5, y: at.y))
            arrow.addLine(to: CGPoint(x: at.x + way * r * 0.28, y: at.y + r * 0.22))
            grip.stroke(arrow, pen.palette.worlds[0].onInk.color, r * 0.11)
        }
    }

    private func world(_ side: Int, _ pen: PresentationPen, _ m: PresentationMoment) {
        let size = m.window, layout = m.layout, u = m.u
        pen.fill(Path(CGRect(origin: .zero, size: size)), pen.fill)
        var ground = Path()
        ground.move(to: CGPoint(x: 0, y: size.height))
        for index in 0...40 {
            let x = CGFloat(index) / 40, hill = side == 0 ? 0.9 + 0.012 * sin(x * 5) : 0.9 - 0.03 * sin(x * 4 + 1)
            ground.addLine(to: CGPoint(x: x * size.width, y: size.height * hill))
        }
        ground.addLine(to: CGPoint(x: size.width, y: size.height))
        pen.fill(ground, pen.palette.grounds[side].color)
        guard m.see > 0 else { return }

        let left = layout.margin + 62 * u, right = size.width - layout.margin - 62 * u, width = right - left
        let names = pen.letters.paragraphs(items.map(\.label), size: layout.captionSize * 0.86, least: 22, weight: .bold,
                                           box: CGSize(width: width, height: layout.body.height * 0.24))
        pen.paragraph(names[side], at: CGPoint(x: left, y: layout.margin), color: pen.ink, opacity: m.see)
        let action = theme.action.isEmpty ? nil : pen.letters.paragraph(theme.action, size: layout.label * 1.35, least: 17, weight: .bold,
                                                                        box: CGSize(width: width, height: layout.body.height * 0.2))
        let top = layout.margin + (names.map(\.height).max() ?? 0) + 24 * u * layout.spacing
        let bottom = layout.body.maxY - (action.map { $0.height + 14 * u } ?? 0)
        let rows = theme.rows, stacked = size.width < size.height || width < 440 * u * layout.text
        let high = min((bottom - top) / CGFloat(rows.count), (stacked ? 300 : 225) * u * layout.large)
        let label = CGSize(width: stacked ? width : width * 0.36, height: high * (stacked ? 0.32 : 0.9))
        let value = CGSize(width: stacked ? width : width * 0.61, height: high * (stacked ? 0.6 : 0.94))
        let titles = pen.letters.paragraphs(rows.map(\.label), size: layout.label * 1.3, least: 14, weight: .semibold, box: label)
        let values = pen.letters.paragraphs(rows.flatMap(\.values), size: 124 * u * layout.large, least: 17, weight: .heavy, box: value, leading: 1.04)
        for index in rows.indices {
            let y = top + high * CGFloat(index), opacity = m.see * presentationClamp(shown[index].x), figure = values[index * 2 + side]
            if stacked {
                pen.paragraph(titles[index], at: CGPoint(x: left, y: y), color: pen.ink, opacity: opacity)
                pen.paragraph(figure, at: CGPoint(x: left, y: y + label.height), color: pen.ink, opacity: opacity)
            } else {
                pen.paragraph(titles[index], at: CGPoint(x: left, y: y + (high - titles[index].height) / 2), color: pen.ink, opacity: opacity)
                pen.paragraph(figure, at: CGPoint(x: left + width * 0.39, y: y + (high - figure.height) / 2), color: pen.ink, opacity: opacity)
            }
        }
        if let action, m.isOpen, m.beat > rows.count {
            pen.paragraph(action, at: CGPoint(x: left, y: bottom + 14 * u), color: pen.ink, opacity: m.see * presentationRamp(m.still ? 1 : m.beatAge, 0.1, 0.6))
        }
    }
}

// MARK: - Roda do tempo

/// The eye stays in the middle. Every petal is a day, a month or a year, and the time lights up around the words.
final class PresentationWheel: PresentationDrawing {
    enum Unit: Equatable { case day, month, year, order }
    struct Plan: Equatable {
        var count: Int
        var unit: Unit
        /// The petal of each item.
        var marks: [Int]
        /// Names around the wheel.
        var names: [Int: String] = [:]
    }

    let plan: Plan
    /// What is written in the middle.
    let dates: [String]
    private var length: [PresentationWeight]
    private var tint: [Int]

    override init(_ theme: PresentationTheme) {
        plan = Self.plan(theme.items.map(\.value))
        dates = Self.short(theme.items.map { $0.value.isEmpty ? $0.label : $0.value })
        length = Array(repeating: PresentationWeight(0.05, 120, 11), count: plan.count)
        tint = Array(repeating: 0, count: plan.count)
        super.init(theme)
    }

    /// "22 de dezembro" is "22 dez". The year stays when the dates are of different years.
    static func short(_ texts: [String]) -> [String] {
        let parts = texts.map(PresentationDate.parts), years = Set(parts.compactMap { $0?.year })
        return texts.indices.map { index in
            // "fim de janeiro" is not "jan": without a day or a year the words stay.
            guard let part = parts[index], let month = part.month, part.day != nil || part.year != nil else { return texts[index] }
            let year = part.year.map { years.count > 1 || part.day == nil ? " \($0)" : "" } ?? ""
            return (part.day.map { "\($0) " } ?? "") + PresentationDate.name(month) + year
        }
    }

    static func plan(_ texts: [String]) -> Plan {
        let parts = texts.compactMap(PresentationDate.parts)
        guard parts.count == texts.count, let days = PresentationDate.days(texts), let first = days.first, let last = days.last, last > first else {
            let gap = max(4, 48 / max(1, texts.count))
            return Plan(count: gap * max(1, texts.count), unit: .order, marks: texts.indices.map { $0 * gap })
        }
        // Some empty time after the last date keeps the end apart from the beginning.
        func ring(_ span: Int) -> Int { max(36, span + 1 + max(2, span / 7)) }
        if parts.allSatisfy({ $0.day != nil }), ring(last - first) <= 92 {
            var names = [0: PresentationDate.name(PresentationDate.month(ofDay: first).month)]
            for offset in 1..<ring(last - first) {
                let day = PresentationDate.month(ofDay: first + offset)
                if day.day == 1 { names[offset] = PresentationDate.name(day.month) }
            }
            return Plan(count: ring(last - first), unit: .day, marks: days.map { $0 - first }, names: names)
        }
        let months = days.map { day in let part = PresentationDate.month(ofDay: day); return part.year * 12 + part.month - 1 }
        if parts.allSatisfy({ $0.month != nil }), ring(months.last! - months[0]) <= 92 {
            var names: [Int: String] = [:]
            // No year in the text, so no year on the wheel: the first and the last month, when there is room for both.
            guard parts.contains(where: { $0.year != nil }) else {
                for month in [months[0], months.last!] where month == months[0] || month - months[0] > 3 { names[month - months[0]] = PresentationDate.name(month % 12 + 1) }
                return Plan(count: ring(months.last! - months[0]), unit: .month, marks: months.map { $0 - months[0] }, names: names)
            }
            for offset in 0..<ring(months.last! - months[0]) where offset == 0 || (months[0] + offset) % 12 == 0 { names[offset] = "\((months[0] + offset) / 12)" }
            return Plan(count: ring(months.last! - months[0]), unit: .month, marks: months.map { $0 - months[0] }, names: names)
        }
        let years = months.map { $0 / 12 }
        if ring(years.last! - years[0]) <= 92 {
            var names = [0: "\(years[0])"]
            let every = years.last! - years[0] > 40 ? 20 : 10
            for offset in 1..<ring(years.last! - years[0]) where (years[0] + offset) % every == 0 { names[offset] = "\(years[0] + offset)" }
            return Plan(count: ring(years.last! - years[0]), unit: .year, marks: years.map { $0 - years[0] }, names: names)
        }
        let gap = max(4, 48 / texts.count)
        return Plan(count: gap * texts.count, unit: .order, marks: texts.indices.map { $0 * gap })
    }

    private func angle(_ petal: CGFloat) -> CGFloat { -.pi / 2 + (petal + 0.5) / CGFloat(plan.count) * 2 * .pi }

    override func step(_ m: PresentationMoment) {
        let item = m.isOpen ? max(0, m.item) : plan.marks.count - 1, focus = plan.marks[min(item, plan.marks.count - 1)], count = plan.count
        let before = item > 0 ? plan.marks[item - 1] : focus
        for index in length.indices {
            let away = min(abs(index - focus), count - abs(index - focus))
            let turn = CGFloat(away) * 0.022
            if m.still || !m.isOpen || m.beatAge > turn {
                if index == focus { length[index].to = 0.36; tint[index] = 3 }
                else if let mark = plan.marks.firstIndex(of: index) { length[index].to = 0.2; tint[index] = mark < item ? 2 : 4 }
                else if index > before, index < focus { length[index].to = 0.12; tint[index] = 1 }
                else { length[index].to = 0.05; tint[index] = 0 }
            }
            length[index].step(m.dt, still: m.still)
        }
    }

    private struct Middle { var dates: [PresentationLetters.Paragraph]; var sentences: [PresentationLetters.Paragraph]? }

    private static func radius(_ home: CGRect, _ layout: PresentationLayout) -> CGFloat {
        max(20, min(home.width, home.height) / 2 - layout.label * 1.75) / 1.36
    }

    private func middle(_ home: CGRect, _ layout: PresentationLayout, _ letters: PresentationLetters) -> Middle {
        let radius = Self.radius(home, layout), texts = items.map(\.said)
        let dates = letters.paragraphs(dates, size: 150 * layout.u * layout.large, least: 20, weight: .heavy, box: CGSize(width: radius * 1.6, height: radius * 0.62), leading: 1, balanced: true)
        let wanted = 42 * layout.u * layout.text
        let sentences = letters.paragraphs(texts, size: wanted, least: wanted * 0.72, weight: .semibold, box: CGSize(width: radius * 1.46, height: radius * 0.86), balanced: true)
        return Middle(dates: dates, sentences: sentences.allSatisfy(\.fits) ? sentences : nil)
    }

    /// The sentence goes out of the wheel when it would need small letters to stay inside.
    func needsCaption(_ layout: PresentationLayout, _ letters: PresentationLetters) -> Bool { middle(layout.body, layout, letters).sentences == nil }

    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let home = m.home, center = CGPoint(x: m.area.midX, y: m.area.midY), small = min(m.area.width, m.area.height) / 2 / 1.36
        let radius = presentationLerp(small, Self.radius(home, m.layout), m.open)
        let colors = [pen.palette.petal, pen.palette.stretch, pen.palette.past, pen.palette.now, pen.palette.next].map(\.color)
        let room = 2 * .pi * radius / CGFloat(plan.count)
        for index in length.indices {
            let way = angle(CGFloat(index)), breath = m.still ? 0 : sin(m.now * 1.4 + CGFloat(index) * 0.35) * 0.008
            let size = max(0.02, length[index].x + breath) * radius, wide = min(room * (0.6 + 0.6 * length[index].x), 30 * m.u)
            var petal = Path()
            petal.move(to: CGPoint(x: center.x + cos(way) * radius, y: center.y + sin(way) * radius))
            petal.addLine(to: CGPoint(x: center.x + cos(way) * (radius + size), y: center.y + sin(way) * (radius + size)))
            pen.stroke(petal, colors[tint[index]], wide)
        }
        guard m.see > 0 else { return }
        let out = radius * 1.36 + m.label * 1.05
        var last = -CGFloat.infinity
        for (petal, name) in plan.names.sorted(by: { $0.key < $1.key }) {
            let way = angle(CGFloat(petal) - (petal == 0 ? 0.5 : 0)), width = pen.letters.width(name, m.label, .semibold) + 8
            guard (way - last) * out > width * 1.3, (angle(CGFloat(plan.count)) - way) * out > width * 0.9 || petal == 0 else { continue }
            last = way
            let at = CGPoint(x: center.x + cos(way) * (out + width * 0.3 * abs(cos(way))), y: center.y + sin(way) * out)
            pen.label(name, in: CGRect(x: at.x - width / 2, y: at.y - m.label, width: width, height: m.label * 2), size: m.label, opacity: m.see)
        }
        guard m.isOpen else { return }
        let item = min(max(0, m.item), items.count - 1), parts = middle(m.layout.body, m.layout, pen.letters)
        let shown = m.see * presentationRamp(m.still ? 1 : m.beatAge, 0.12, 0.5)
        let isAction = m.beat >= items.count
        if let sentences = parts.sentences {
            let high = (parts.dates.map(\.height).max() ?? 0), low = sentences.map(\.height).max() ?? 0, gap = 8 * m.u
            let top = center.y - (high + gap + low) / 2
            let date = parts.dates[item]
            pen.paragraph(date, at: CGPoint(x: center.x - radius, y: top + high - date.height), width: radius * 2, align: .center, color: pen.ink, opacity: isAction ? m.see : shown)
            if isAction {
                pen.label(theme.action, in: CGRect(x: center.x - radius * 0.73, y: top + high + gap, width: radius * 1.46, height: radius * 0.86), size: sentences[0].size,
                          vertical: 0, color: pen.palette.now.color, opacity: shown)
            } else {
                pen.paragraph(sentences[item], at: CGPoint(x: center.x - radius, y: top + high + gap), width: radius * 2, align: .center, color: pen.ink, opacity: shown)
            }
        } else {
            let date = pen.letters.paragraphs(dates, size: 130 * m.u * m.layout.large, least: 15, weight: .heavy, box: CGSize(width: radius * 1.66, height: radius * 1.2), leading: 1)[item]
            pen.paragraph(date, at: CGPoint(x: center.x - radius, y: center.y - date.height / 2), width: radius * 2, align: .center, color: pen.ink, opacity: shown)
        }
    }
}

// MARK: - Maquininha

/// One sheet goes through the steps. Each machine works when its sentence comes.
final class PresentationMachine: PresentationDrawing {
    enum Work: Equatable { case look, stamp, send, make }

    let works: [Work]
    private let stops: [CGFloat]
    private let reach: CGFloat
    private var sheet: PresentationWeight
    private var lamp: [PresentationWeight]
    private var time: [CGFloat]
    private var trail: [CGPoint] = []

    override init(_ theme: PresentationTheme) {
        let count = theme.items.count, gap: CGFloat = count <= 3 ? 4.7 : count == 4 ? 4 : 3.4
        stops = (0..<count).map { (CGFloat(count - 1) / 2 - CGFloat($0)) * gap }
        reach = stops[0] + 2.8
        works = theme.items.indices.map { Self.work(theme.items[$0], isLast: $0 == count - 1) }
        sheet = PresentationWeight(reach, 15, 7.4)
        lamp = Array(repeating: PresentationWeight(0, 90, 12), count: count)
        time = Array(repeating: 0, count: count)
        super.init(theme)
    }

    /// What the machine does comes from the verb of the step. Only the last one can send the sheet away.
    static func work(_ item: PresentationItem, isLast: Bool) -> Work {
        let words = "\(item.sentence) \(item.label)".folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .split { !$0.isLetter }.prefix(4)
        func has(_ roots: [String]) -> Bool { words.contains { word in roots.contains { word.hasPrefix($0) } } }
        if isLast, has(["envi", "mand", "public", "entreg", "respond", "compartilh", "encaminh", "vote", "send"]) { return .send }
        if has(["confer", "confir", "verif", "revis", "olh", "leia", "ler", "analis", "test", "check", "med", "compar"]) { return .look }
        if has(["emit", "assin", "aprov", "carimb", "registr", "cadastr", "marc", "escolh", "pag", "inscrev"]) { return .stamp }
        return .make
    }

    override func step(_ m: PresentationMoment) {
        let item = m.isOpen ? m.item : -1
        sheet.to = item >= 0 ? stops[min(item, stops.count - 1)] : reach
        sheet.step(m.dt, still: m.still)
        for index in lamp.indices {
            let isHere = item == index && abs(sheet.x - stops[index]) < 0.25
            time[index] = isHere ? (m.still ? 9 : time[index] + m.dt) : 0
            lamp[index].to = item > index || isHere && time[index] > 1.1 ? 1 : 0
            lamp[index].step(m.dt, still: m.still)
        }
        if item != stops.count - 1 { trail = [] }
    }

    // MARK: Isometric drawing

    private struct Iso {
        var origin: CGPoint
        var unit: CGFloat
        func at(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat = 0) -> CGPoint {
            CGPoint(x: origin.x + (x - y) * 0.866 * unit, y: origin.y + (x + y) * 0.5 * unit - z * unit)
        }
    }

    private func face(_ pen: PresentationPen, _ points: [CGPoint], _ color: MiniBoxTheme.SRGB, _ shade: Double = 1) {
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        let tone = MiniBoxTheme.SRGB.shaded(color, shade).color
        pen.fill(path, tone, line: 1, lineColor: tone)
    }

    private func box(_ pen: PresentationPen, _ iso: Iso, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat, _ w: CGFloat, _ d: CGFloat, _ h: CGFloat, _ color: MiniBoxTheme.SRGB) {
        func at(_ i: CGFloat, _ j: CGFloat, _ k: CGFloat) -> CGPoint { iso.at(x + i * w, y + j * d, z + k * h) }
        face(pen, [at(0, 0, 1), at(1, 0, 1), at(1, 1, 1), at(0, 1, 1)], color)
        face(pen, [at(0, 1, 0), at(1, 1, 0), at(1, 1, 1), at(0, 1, 1)], color, 0.84)
        face(pen, [at(1, 0, 0), at(1, 1, 0), at(1, 1, 1), at(1, 0, 1)], color, 0.68)
    }

    private func scene(in area: CGRect) -> Iso {
        // The belt runs from the lower left to the upper right. Its box is as wide as both half lengths and the machines.
        let wide = (2 * reach + 5.2) * 0.866, high = (2 * reach + 2.4) * 0.5 + 2
        let unit = min(area.width / wide, area.height / high, 120)
        return Iso(origin: CGPoint(x: area.midX + 0.9 * unit * 0.866, y: area.midY + 0.9 * unit), unit: unit)
    }

    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let iso = scene(in: m.area), palette = pen.palette, white = palette.machine.lite == palette.machine.ink ? palette.paperInk : MiniBoxTheme.SRGB.sheet
        let u = iso.unit / 80, item = m.isOpen ? m.item : -1, y = sheet.x
        func floorPoint(_ i: CGFloat, _ j: CGFloat) -> CGPoint { iso.at(i, j, -0.62) }
        face(pen, [floorPoint(-3.6, -reach - 0.3), floorPoint(2.1, -reach - 0.3), floorPoint(2.1, reach + 0.9), floorPoint(-3.6, reach + 0.9)], palette.floor)
        for index in stops.indices.reversed() {
            let stop = stops[index]
            box(pen, iso, -2.9, stop - 1.15, -0.6, 1.85, 2.3, 2.3, palette.machines[index % palette.machines.count])
            let at = iso.at(-2, stop, 1.95), on = presentationClamp(lamp[index].x)
            func glow(_ grow: CGFloat) -> Path { Path(ellipseIn: CGRect(x: at.x - 26 * u * grow, y: at.y - 20 * u * grow, width: 52 * u * grow, height: 40 * u * grow)) }
            if on > 0.02 { pen.fill(glow(1 + 0.7 * on), palette.lamp.color.opacity(0.33 * on)) }
            pen.fill(glow(1), on > 0.5 ? palette.lamp.color : MiniBoxTheme.SRGB.machineDark.color)
        }
        box(pen, iso, -0.72, -reach - 0.1, -0.62, 1.44, 2 * reach + 0.6, 0.6, palette.belt)
        let turn = ((reach + 1.1 - y).truncatingRemainder(dividingBy: 0.8) + 0.8).truncatingRemainder(dividingBy: 0.8)
        var mark = reach + 0.4 - turn
        while mark > -reach {
            var line = Path()
            line.move(to: iso.at(-0.66, mark, -0.01)); line.addLine(to: iso.at(0.66, mark, -0.01))
            pen.stroke(line, palette.beltMark.color, 5 * u)
            mark -= 0.8
        }
        let last = stops.count - 1, sends = works[last] == .send, flight = item == last && sends ? (m.still ? 0.5 : presentationClamp((time[last] - 0.55) / 1.5)) : 0
        for index in stops.indices.reversed() where y < stops[index] - 0.3 { tool(index, pen, iso, u, white) }
        if flight > 0 { plane(pen, iso, u, flight, m, white) } else { paper(pen, iso, u, y, item, white) }
        for index in stops.indices.reversed() where y >= stops[index] - 0.3 { tool(index, pen, iso, u, white) }
        if trail.count > 1 {
            var path = Path()
            path.addLines(trail)
            pen.stroke(path, pen.ink, 5 * u, dash: [2 * u, 16 * u])
        }
        guard m.see > 0 else { return }
        let still = scene(in: m.home), wide = stops.count > 1 ? (stops[0] - stops[1]) * 0.866 * still.unit : 400 * m.u
        for index in stops.indices {
            let at = still.at(1.5, stops[index] + 0.1), width = min(wide * 1.25, m.window.width - 14 * m.u - at.x - 18 * m.u)
            pen.label(items[index].label, in: CGRect(x: at.x + 16 * m.u, y: at.y - 4 * m.u, width: width, height: m.label * 2.5), size: m.label * 1.25, weight: .bold,
                      align: .leading, vertical: 0, opacity: m.see)
        }
    }

    /// The part of a machine that reaches over the belt.
    private func tool(_ index: Int, _ pen: PresentationPen, _ iso: Iso, _ u: CGFloat, _ white: MiniBoxTheme.SRGB) {
        let stop = stops[index], t = time[index]
        switch works[index] {
        case .look:
            box(pen, iso, -1.1, stop - 0.16, 1.02, 1.75, 0.32, 0.26, white)
            guard t > 0, t < 1.4 else { return }
            let sweep = sin(presentationClamp(t / 1.3) * .pi * 2) * 0.5, from = iso.at(0.1, stop, 1.02), a = iso.at(-0.45, stop + sweep, 0.06), b = iso.at(0.45, stop + sweep, 0.06)
            var beam = Path()
            beam.addLines([from, a, b]); beam.closeSubpath()
            pen.fill(beam, pen.palette.machines[0].color.opacity(0.4))
            var line = Path()
            line.move(to: a); line.addLine(to: b)
            pen.stroke(line, pen.palette.machines[0].color, 6 * u)
        case .stamp, .make:
            let press = t > 0 ? max(0, sin(presentationClamp((t - 0.15) / 0.7) * .pi)) : 0, z = 1.25 - press * 1.02
            let head: MiniBoxTheme.SRGB = works[index] == .stamp ? .machineDark : pen.palette.machines[(index + 1) % pen.palette.machines.count]
            box(pen, iso, -0.12, stop + 0.1, z + 0.2, 0.24, 0.24, 1.5 - z, white)
            box(pen, iso, -1.1, stop - 0.2, 1.62, 1.5, 0.75, 0.24, white)
            box(pen, iso, -0.3, stop - 0.08, z, 0.6, 0.6, 0.24, head)
        case .send:
            box(pen, iso, -1.1, stop - 0.9, 0.9, 1.7, 0.2, 0.2, white)
        }
    }

    private func paper(_ pen: PresentationPen, _ iso: Iso, _ u: CGFloat, _ y: CGFloat, _ item: Int, _ white: MiniBoxTheme.SRGB) {
        let wide: CGFloat = 0.78
        func at(_ i: CGFloat, _ j: CGFloat, _ up: CGFloat = 0) -> CGPoint { iso.at(-wide / 2 + i * wide, y - 0.5 + j, 0.03 + up) }
        face(pen, [at(0, 0), at(1, 0), at(1, 1), at(0, 1)], white)
        for row in [0.2, 0.38, 0.56] as [CGFloat] {
            var line = Path()
            line.move(to: at(0.18, row, 0.01)); line.addLine(to: at(0.82, row, 0.01))
            pen.stroke(line, MiniBoxTheme.SRGB.machineDark.color.opacity(0.28), 5 * u)
        }
        // What each step left on the sheet.
        for index in stops.indices where item > index || item == index && time[index] > 0.5 {
            let center = at(0.24 + 0.26 * CGFloat(index % 3), index < 3 ? 0.78 : 0.4, 0.02), r = 13 * u
            let seal = Path(ellipseIn: CGRect(x: -r, y: -r * 0.58, width: 2 * r, height: r * 1.16)).applying(CGAffineTransform(translationX: center.x, y: center.y))
            let color = pen.palette.machines[index % pen.palette.machines.count].color
            if works[index] == .make { pen.fill(seal, color) } else { pen.stroke(seal, color, 6 * u) }
        }
    }

    private func plane(_ pen: PresentationPen, _ iso: Iso, _ u: CGFloat, _ flight: CGFloat, _ m: PresentationMoment, _ white: MiniBoxTheme.SRGB) {
        let e = presentationRamp(flight, 0, 1), from = iso.at(0, stops[stops.count - 1], 0.1)
        let at = CGPoint(x: presentationLerp(from.x, m.window.width + 120 * u, e), y: from.y - sin(e * .pi * 0.8) * 250 * u - e * 40 * u)
        guard flight < 1 || m.still else { return }
        if !m.still, trail.last.map({ hypot($0.x - at.x, $0.y - at.y) > 3 }) ?? true { trail.append(at) }
        let place = CGAffineTransform(translationX: at.x, y: at.y).rotated(by: presentationLerp(-0.35, -0.1, e) + sin(e * 7) * 0.08).scaledBy(x: 1.25 * u, y: 1.25 * u)
        func wing(_ points: [(CGFloat, CGFloat)], _ shade: Double) { face(pen, points.map { CGPoint(x: $0.0, y: $0.1).applying(place) }, white, shade) }
        wing([(62, -6), (-52, -38), (-28, 2)], 1)
        wing([(62, -6), (-28, 2), (-36, 30)], 0.82)
        wing([(62, -6), (-28, 2), (-52, 20)], 0.94)
    }
}

extension MiniBoxTheme.SRGB {
    static let sheet = Self.bytes(255, 255, 255)
    static let machineDark = Self.bytes(27, 26, 58)

    /// The same color in less light, for the sides of a box.
    static func shaded(_ color: Self, _ light: Double) -> Self {
        func part(_ value: Double) -> UInt8 { UInt8(min(255, max(0, (value * light * 255).rounded()))) }
        return bytes(part(color.r), part(color.g), part(color.b))
    }
}
