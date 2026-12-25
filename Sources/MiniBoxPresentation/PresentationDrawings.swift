import AppKit
import MiniBoxCore
import SwiftUI

/// What a drawing knows about one frame.
struct PresentationMoment {
    /// The window as it is now, from its own top left corner.
    var window = CGSize.zero
    /// Where the drawing is now, and where it is once the window is open. Words only use the second one, so they never move.
    var area = CGRect.zero
    var home = CGRect.zero
    var caption = CGRect.zero
    /// 0 is a closed window, 1 an open one.
    var open: CGFloat = 1
    /// The last item reached. -1 before the first one.
    var item = -1
    var beat = 0
    var isOpen = true
    /// Seconds since the window opened, and since the sentence changed.
    var age: CGFloat = 9
    var beatAge: CGFloat = 9
    /// How visible the words of the drawing are: zero until everything stands still.
    var see: CGFloat = 1
    /// The original text lies over the drawing.
    var isCovered = false
    var now: CGFloat = 0
    var dt: CGFloat = 0
    var still = false
    var layout: PresentationLayout
    var pointer: CGPoint?

    var u: CGFloat { layout.u }
    var label: CGFloat { layout.label }
}

/// One subject drawn with one template. It keeps its own movement between frames.
@MainActor
class PresentationDrawing {
    let theme: PresentationTheme
    init(_ theme: PresentationTheme) { self.theme = theme }

    func step(_ m: PresentationMoment) {}
    func draw(_ pen: PresentationPen, _ m: PresentationMoment) {}
    /// How visible the drawing stays while the original text lies over it.
    var behindPaper: CGFloat { 0 }

    var items: [PresentationItem] { theme.items }

    static func make(_ theme: PresentationTheme, _ template: PresentationTemplate, picture: PresentationLook?, isPlain: Bool = false) -> PresentationDrawing {
        switch template {
        case .worlds: return PresentationWorlds(theme)
        case .wheel: return PresentationWheel(theme)
        case .machine: return PresentationMachine(theme)
        case .reason: return PresentationReason(theme)
        case .next: return PresentationNext(theme)
        case .page: return PresentationPage(theme)
        case .sentence:
            if theme.nature == .imagem, let picture { return PresentationPictureDrawing(theme, picture) }
            // Words first: a drawing only where it measures something. A shape that measures nothing is one more thing to understand.
            if isPlain { return theme.nature == .comparacao && theme.isComparable ? PresentationFigures(theme) : PresentationRows(theme) }
            guard !theme.items.isEmpty else { return PresentationWhole(theme) }
            switch theme.nature {
            case .comparacao where theme.isCountable: return PresentationDots(theme)
            case .comparacao, .numeros: return theme.items.contains { !$0.value.isEmpty } ? PresentationFigures(theme) : PresentationStrips(theme)
            case .causa: return theme.items.count > 1 ? PresentationDominoes(theme) : PresentationWhole(theme)
            case .passos, .tempo: return PresentationPath(theme)
            case .decisao: return theme.items.count > 1 ? PresentationFork(theme) : PresentationWhole(theme)
            case .conceito: return PresentationWhole(theme)
            case .lista, .imagem, .tarefa: return PresentationStrips(theme)
            }
        }
    }

    /// Equal columns of the open drawing, for words under or over shapes.
    func column(_ index: Int, of count: Int, in rect: CGRect) -> CGRect {
        let width = rect.width / CGFloat(max(1, count))
        return CGRect(x: rect.minX + width * CGFloat(index), y: rect.minY, width: width, height: rect.height)
    }

    /// Always the same order for the same seed, so a drawing looks the same every time.
    static func noise(_ index: Int, _ seed: Int = 1) -> CGFloat {
        var x = UInt64(truncatingIfNeeded: index &* 7_919 &+ seed &* 104_729 &+ 17)
        x ^= x << 13; x ^= x >> 7; x ^= x << 17
        x = x &* 0x9E37_79B9_7F4A_7C15
        return CGFloat(x >> 40) / CGFloat(1 << 24)
    }
}

// MARK: - Só as palavras

/// The points of a subject as lines of text, all in one size, with the value at the right.
final class PresentationRows: PresentationDrawing {
    private var rows: [(words: String, value: String)] {
        items.enumerated().map { index, item in
            if !item.label.isEmpty, !item.value.isEmpty { return (item.label, item.value) }
            return ((theme.nature == .passos && !item.sentence.isEmpty ? "\(index + 1). " : "") + item.said, "")
        }
    }

    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let rows = rows, home = m.home
        if theme.isBrief, rows.isEmpty, m.see > 0 {
            let text = pen.letters.paragraph(L("Lendo os detalhes…"), size: m.layout.captionSize * 0.5, least: 13, weight: .medium, box: home.size)
            pen.paragraph(text, at: home.origin, color: pen.ink, opacity: 0.72 * m.see)
        }
        guard m.see > 0, !rows.isEmpty else { return }
        let hasValues = rows.contains { !$0.value.isEmpty }, step = home.height / CGFloat(rows.count), gap = 18 * m.u
        let wide = hasValues ? home.width * 0.56 : home.width, narrow = home.width - wide - gap
        let size = min(m.layout.captionSize * 0.62, step * 0.6)
        var words = pen.letters.paragraphs(rows.map(\.words), size: size, least: 13, weight: .semibold, box: CGSize(width: wide, height: step * 0.9), leading: 1.14)
        let values = hasValues ? pen.letters.paragraphs(rows.map { $0.value.isEmpty ? " " : $0.value }, size: words[0].size * 1.12, least: 13, weight: .heavy, box: CGSize(width: narrow, height: step * 0.9), leading: 1.1) : []
        if let value = values.first, value.size < words[0].size {
            words = pen.letters.paragraphs(rows.map(\.words), size: value.size, least: 13, weight: .semibold, box: CGSize(width: wide, height: step * 0.9), leading: 1.14)
        }
        // Near each other and under the sentence, not spread over an empty window.
        let high = min(step, (zip(words.indices, words).map { max($1.height, values.isEmpty ? 0 : values[$0].height) }.max() ?? 0) + 30 * m.u)
        for index in rows.indices {
            let top = home.minY + high * CGFloat(index)
            pen.fill(Path(CGRect(x: home.minX, y: top, width: home.width, height: max(1, 2 * m.u))), pen.ink.opacity(0.28 * m.see))
            pen.paragraph(words[index], at: CGPoint(x: home.minX, y: top + (high - words[index].height) / 2), color: pen.ink, opacity: m.see)
            if !rows[index].value.isEmpty {
                pen.paragraph(values[index], at: CGPoint(x: home.maxX - narrow, y: top + (high - values[index].height) / 2), width: narrow, align: .trailing, color: pen.ink, opacity: m.see)
            }
        }
    }
}

// MARK: - Comparação

/// Every amount is a pile of dots. Closed, they are one ball.
final class PresentationDots: PresentationDrawing {
    private struct Dot { var column: Int; var index: Int; var ball: CGPoint; var delay: CGFloat }
    private var dots: [Dot] = []
    private let counts: [Int]
    /// What one dot stands for.
    let unit: Double
    private var spread = PresentationWeight(0, 46, 13)
    private var focus = PresentationWeight(0, 70, 15)

    override init(_ theme: PresentationTheme) {
        let values = theme.items.map { PresentationNumber.measure($0.value)?.value ?? 0 }
        unit = Self.unit(for: values)
        let unit = unit
        counts = values.map { $0 <= 0 ? 0 : max(1, Int(($0 / unit).rounded())) }
        super.init(theme)
        let all = counts.reduce(0, +)
        let order = (0..<all).sorted { Self.noise($0) < Self.noise($1) }
        var next = 0
        for (column, count) in counts.enumerated() {
            for index in 0..<count {
                let radius = sqrt((CGFloat(order[next]) + 0.5) / CGFloat(max(1, all))), angle = CGFloat(order[next]) * 2.39996
                dots.append(Dot(column: column, index: index, ball: CGPoint(x: radius * cos(angle), y: radius * sin(angle)), delay: Self.noise(next, 3)))
                next += 1
            }
        }
    }

    /// 1, 2 or 5 of some power of ten, for about a hundred dots in all.
    static func unit(for values: [Double]) -> Double {
        let total = values.filter { $0 > 0 }.reduce(0, +)
        guard total > 0 else { return 1 }
        let raw = total / 140, power = pow(10, floor(log10(raw)))
        for step in [1.0, 2, 5, 10] where step * power >= raw * 0.999 {
            let unit = step * power
            // Whole things are not cut in half.
            return values.allSatisfy { $0 == $0.rounded() } ? max(1, unit) : unit
        }
        return 10 * power
    }

    override func step(_ m: PresentationMoment) {
        spread.to = m.isOpen ? 1 : 0
        focus.to = m.isOpen && m.item >= 0 ? 1 : 0
        spread.step(m.dt, still: m.still)
        focus.step(m.dt, still: m.still)
    }

    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let count = items.count, home = m.home, top = theme.largest ?? 0
        let names = m.label * 1.6, gap = home.width / CGFloat(count)
        let figure = pen.letters.paragraphs(items.map(\.value), size: min(96 * m.u * m.layout.text, home.height * 0.22), least: 15, weight: .bold,
                                            box: CGSize(width: gap * 0.94, height: home.height * 0.26))
        let room = home.height - names - (figure.first?.lineHeight ?? 0) * 1.1
        let most = counts.max() ?? 1
        var across = 3, side: CGFloat = 0
        for wide in 3...18 {
            let fits = min(gap / (CGFloat(wide) + 1.2), room / CGFloat((most + wide - 1) / wide), 46 * m.u)
            if fits > side { side = fits; across = wide }
        }
        let floor = home.maxY - names - side / 2
        let center = CGPoint(x: m.area.midX, y: m.area.midY), ball = min(m.area.width, m.area.height) * 0.46
        let grain = ball * 0.86 / sqrt(CGFloat(max(1, dots.count)))
        var bright = Path(), dark = Path()
        for (index, dot) in dots.enumerated() {
            let e = presentationRamp(spread.x, dot.delay * 0.4, 0.6 + dot.delay * 0.4)
            let x = column(dot.column, of: count, in: home).midX + (CGFloat(dot.index % across) - CGFloat(across - 1) / 2) * side
            let y = floor - CGFloat(dot.index / across) * side
            let drift = m.still ? 0 : sin(m.now * 1.1 + CGFloat(index)) * 1.6 * (1 - e)
            let quiet = dot.column == top ? 1 : 1 - 0.42 * focus.x
            let radius = presentationLerp(grain, side * 0.4 * quiet, e)
            let at = CGPoint(x: presentationLerp(center.x + dot.ball.x * ball, x, e) + drift,
                             y: presentationLerp(center.y + dot.ball.y * ball, y, e) - sin(e * .pi) * 90 * m.u * dot.delay)
            let circle = CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2)
            if dot.column == top { bright.addEllipse(in: circle) } else { dark.addEllipse(in: circle) }
        }
        pen.fill(dark, pen.ink)
        pen.fill(bright, pen.lite, line: presentationLerp(1.5, 3, m.open))
        guard m.see > 0 else { return }
        for index in items.indices {
            let box = column(index, of: count, in: home)
            pen.label(items[index].label, in: CGRect(x: box.minX + 4, y: home.maxY - names, width: box.width - 8, height: names), size: m.label, opacity: m.see)
            let rows = CGFloat((counts[index] + across - 1) / across), line = figure[index]
            pen.paragraph(line, at: CGPoint(x: box.minX, y: floor + side / 2 - rows * side - line.height), width: box.width, align: .center, color: pen.ink, opacity: m.see)
        }
        if unit != 1 || !Self.isWhole(items) {
            pen.label(L("cada ponto vale \(Self.plain(unit))"), in: CGRect(x: home.midX, y: home.minY - 8 * m.u, width: home.width / 2, height: m.label),
                      size: m.label * 0.72, align: .trailing, opacity: m.see)
        }
    }

    private static func isWhole(_ items: [PresentationItem]) -> Bool {
        items.allSatisfy { (PresentationNumber.measure($0.value)?.value).map { $0 == $0.rounded() } ?? false }
    }

    static func plain(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...4)).locale(InterfaceLanguage.current.locale))
    }
}

// MARK: - Números

/// Numbers of the same measure stand on blocks as tall as they are. Numbers of different measures cannot be compared, so
/// each of them gets a disc of the same size.
final class PresentationFigures: PresentationDrawing {
    private var rise: [PresentationWeight]
    private let heights: [CGFloat]
    /// A comparison needs all its values from the first sentence. Single numbers come one at a time.
    private var isWhole: Bool { theme.nature == .comparacao }
    private func isLit(_ index: Int, _ m: PresentationMoment) -> Bool { isWhole ? index == theme.largest : m.isOpen ? index == m.item : index == items.count - 1 }

    override init(_ theme: PresentationTheme) {
        rise = theme.items.map { _ in PresentationWeight(0, 120, 13) }
        let values = theme.items.map { PresentationNumber.measure($0.value)?.value ?? 0 }
        let top = values.max() ?? 0
        heights = theme.isComparable && top > 0 ? values.map { CGFloat(max(0.02, $0 / top)) } : theme.items.map { _ in 0.5 }
        super.init(theme)
    }

    override func step(_ m: PresentationMoment) {
        for index in rise.indices {
            rise[index].to = !m.isOpen || isWhole || index <= m.item ? 1 : 0
            rise[index].step(m.dt, still: m.still)
        }
    }

    private func discs(_ pen: PresentationPen, _ m: PresentationMoment) {
        let count = items.count, names = m.label * 2.6
        func disc(_ index: Int, in area: CGRect, _ under: CGFloat) -> (center: CGPoint, radius: CGFloat) {
            let box = column(index, of: count, in: area), radius = min(box.width * 0.46, (area.height - under) / 2, 230 * m.u)
            return (CGPoint(x: box.midX, y: area.minY + (area.height - under) / 2), radius)
        }
        let homes = items.indices.map { disc($0, in: m.home, names) }, inner = (homes.first?.radius ?? 0) * 1.62
        let figure = pen.letters.paragraphs(items.map(\.value), size: min(170 * m.u * m.layout.large, inner * 0.6), least: 15, weight: .heavy,
                                            box: CGSize(width: inner, height: inner * 0.72), leading: 1)
        for index in items.indices {
            let now = disc(index, in: m.area, names * m.open), current = isLit(index, m), on = rise[index].x
            // What is still to come is already there, quiet.
            pen.faded(0.14).circle(now.center, now.radius, pen.ink)
            pen.circle(now.center, now.radius * max(0, on), current ? pen.lite : pen.ink)
            guard m.see > 0 else { continue }
            let home = homes[index], shown = m.see * presentationRamp(on, 0.5, 0.95), box = column(index, of: count, in: m.home)
            pen.paragraph(figure[index], at: CGPoint(x: home.center.x - inner / 2, y: home.center.y - figure[index].height / 2), width: inner, align: .center,
                          color: (current ? pen.surface.onLite : pen.surface.onInk).color, opacity: shown)
            pen.label(items[index].label, in: CGRect(x: box.minX + 6, y: home.center.y + home.radius + m.label * 0.5, width: box.width - 12, height: names - m.label * 0.5),
                      size: m.label * 1.1, vertical: 0, opacity: shown)
        }
    }

    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        guard theme.isComparable else { return discs(pen, m) }
        let count = items.count, home = m.home, t = m.open
        let names = m.label * 2.3, gap = home.width / CGFloat(count)
        let figure = pen.letters.paragraphs(items.map(\.value), size: min(150 * m.u * m.layout.large, home.height * 0.34), least: 15, weight: .heavy,
                                            box: CGSize(width: gap * 0.92, height: home.height * 0.36))
        let tall = figure.map(\.height).max() ?? 0
        let room = max(20, home.height - names - tall - 10 * m.u)
        let area = CGRect(x: m.area.minX, y: m.area.minY, width: m.area.width, height: m.area.height - names * t)
        let full = presentationLerp(m.area.height, room, t)
        for index in items.indices {
            let box = column(index, of: count, in: area)
            let height = max(0, full * heights[index] * rise[index].x)
            let block = CGRect(x: box.minX + box.width * 0.07, y: area.maxY - height, width: box.width * 0.86, height: height)
            let current = isLit(index, m)
            pen.fill(Path(roundedRect: block, cornerRadius: min(18 * m.u, height / 2)), current ? pen.lite : pen.ink)
            guard m.see > 0 else { continue }
            let fixed = column(index, of: count, in: home), shown = m.see * presentationRamp(rise[index].x, 0.4, 0.95)
            pen.paragraph(figure[index], at: CGPoint(x: fixed.minX, y: home.maxY - names - room * heights[index] - figure[index].height - 4 * m.u),
                          width: fixed.width, align: .center, color: pen.ink, opacity: shown)
            pen.label(items[index].label, in: CGRect(x: fixed.minX + 6, y: home.maxY - names + 8 * m.u, width: fixed.width - 12, height: names - 8 * m.u),
                      size: m.label, vertical: 0, opacity: shown)
        }
    }
}

// MARK: - Causa e efeito

/// One thing falls on the next one. The row stops where the sentence is.
final class PresentationDominoes: PresentationDrawing {
    private let pieces = 7
    private var fall: CGFloat = 0
    private var shown: [PresentationWeight]

    override init(_ theme: PresentationTheme) {
        shown = theme.items.map { _ in PresentationWeight(0, 60, 15) }
        super.init(theme)
    }

    private func goal(_ m: PresentationMoment) -> CGFloat {
        guard m.isOpen else { return CGFloat(pieces) }
        let share = items.count > 1 ? CGFloat(max(0, m.item)) / CGFloat(items.count - 1) : 1
        return (2 + (CGFloat(pieces) - 2) * share).rounded()
    }

    override func step(_ m: PresentationMoment) {
        let goal = goal(m)
        if m.still { fall = goal } else if m.isOpen, m.age < 0.7 { fall = 0 } else { fall += presentationClamp(goal - fall, -m.dt * 9, m.dt * 4.6) }
        for index in shown.indices {
            shown[index].to = m.isOpen && index <= m.item ? 1 : 0
            shown[index].step(m.dt, still: m.still)
        }
    }

    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let names = m.label * 2.6, t = m.open, n = pieces
        let area = CGRect(x: m.area.minX, y: m.area.minY, width: m.area.width, height: m.area.height - names * t)
        let height = min(area.height * 0.86, area.width * 0.24, 340 * m.u)
        let left = area.minX + 30 * m.u + height * 0.1, right = area.maxX - height - 10 * m.u
        let step = (right - left) / CGFloat(n - 1), wide = min(60 * m.u, step * 0.42), y = area.maxY - 4 * m.u
        let degrees = { (x: CGFloat) in x * 180 / .pi }
        let flat = degrees(acos(min(1, wide / step))), lean = degrees(asin(presentationClamp((step - wide) / height)))
        var angles = Array(repeating: CGFloat(0), count: n + 1)
        for index in stride(from: n - 1, through: 0, by: -1) {
            let own = 90 * pow(presentationClamp(fall - CGFloat(index)), 1.8)
            angles[index] = index == n - 1 ? own : min(own, presentationLerp(lean, flat, presentationClamp(angles[index + 1] / flat)))
        }
        for index in 0..<n {
            let foot = CGPoint(x: left + CGFloat(index) * step, y: y)
            let body = Path(roundedRect: CGRect(x: -wide, y: -height, width: wide, height: height), cornerRadius: MiniBoxTheme.Radius.control * m.u)
                .applying(CGAffineTransform(translationX: foot.x, y: foot.y).rotated(by: angles[index] * .pi / 180))
            pen.fill(body, index % 3 == 0 ? pen.lite : pen.ink, line: 4 * m.u)
        }
        var ground = Path()
        ground.move(to: CGPoint(x: left - wide - 14 * m.u, y: y + 5 * m.u))
        ground.addLine(to: CGPoint(x: right + height + 10 * m.u, y: y + 5 * m.u))
        pen.stroke(ground, pen.ink, 6 * m.u)
        guard m.see > 0 else { return }
        for index in items.indices {
            let box = column(index, of: items.count, in: m.home)
            pen.label(items[index].label, in: CGRect(x: box.minX + 8, y: m.home.maxY - names + 16 * m.u, width: box.width - 16, height: names - 16 * m.u), size: m.label,
                      align: index == 0 ? .leading : index == items.count - 1 ? .trailing : .center, vertical: 0, opacity: m.see * shown[index].x)
        }
    }
}

// MARK: - Passos e datas

/// Stops on a road. Each one is checked when its sentence comes.
final class PresentationPath: PresentationDrawing {
    private var done: [PresentationWeight]
    private var walker: PresentationWeight
    private var isDates: Bool { theme.nature == .tempo }

    override init(_ theme: PresentationTheme) {
        done = theme.items.map { _ in PresentationWeight(0, 150, 15) }
        walker = PresentationWeight(0, 40, 12)
        super.init(theme)
    }

    override func step(_ m: PresentationMoment) {
        walker.to = CGFloat(max(0, m.item))
        walker.step(m.dt, still: m.still)
        for index in done.indices {
            done[index].to = m.isOpen && index <= m.item ? 1 : 0
            done[index].step(m.dt, still: m.still)
        }
    }

    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let count = items.count, t = m.open, names = m.label * 2.6
        let area = CGRect(x: m.area.minX, y: m.area.minY, width: m.area.width, height: m.area.height - names * t)
        func reach(_ area: CGRect) -> CGFloat { min(area.height * 0.36, area.width / CGFloat(count) * 0.36, 120 * m.u) }
        let radius = reach(area)
        let centers = items.indices.map { CGPoint(x: column($0, of: count, in: area).midX, y: area.midY) }
        var road = Path()
        road.move(to: centers[0])
        road.addLine(to: centers[count - 1])
        pen.stroke(road, pen.ink, radius * 0.2)
        for index in items.indices {
            let on = presentationClamp(done[index].x)
            pen.circle(centers[index], radius * (1 + 0.1 * sin(on * .pi)), on > 0.5 ? pen.lite : pen.ink, line: radius * 0.13)
            let numbers = m.isOpen ? m.see : t < 0.02 ? 1 : 0
            if on < 0.5 {
                pen.label("\(index + 1)", in: CGRect(x: centers[index].x - radius, y: centers[index].y - radius, width: 2 * radius, height: 2 * radius),
                          size: radius * 0.9, weight: .bold, color: pen.surface.onInk.color, opacity: (1 - on * 2) * numbers)
            } else if isDates {
                pen.circle(centers[index], radius * 0.36 * (on - 0.5) * 2, pen.ink)
            } else {
                var check = Path()
                check.move(to: CGPoint(x: -0.4, y: 0.03)); check.addLine(to: CGPoint(x: -0.11, y: 0.34)); check.addLine(to: CGPoint(x: 0.43, y: -0.3))
                pen.stroke(check.trimmedPath(from: 0, to: min(1, (on - 0.5) * 2))
                    .applying(CGAffineTransform(translationX: centers[index].x, y: centers[index].y).scaledBy(x: radius, y: radius)), pen.surface.onLite.color, radius * 0.2)
            }
        }
        guard m.see > 0 else { return }
        // Close under the stops, at their place in the open window.
        let low = m.home.minY + (m.home.height - names) / 2 + reach(CGRect(x: 0, y: 0, width: m.home.width, height: m.home.height - names)) * 1.1 + m.label * 0.7
        for index in items.indices {
            let box = column(index, of: count, in: m.home), words = isDates && !items[index].value.isEmpty ? items[index].value : items[index].label
            pen.label(words, in: CGRect(x: box.minX + 8, y: low, width: box.width - 16, height: names), size: m.label * 1.1, vertical: 0, opacity: m.see)
        }
    }
}

// MARK: - Opções

/// One road that opens into the options. A ball goes to the one the sentence is about.
final class PresentationFork: PresentationDrawing {
    private var chosen: [PresentationWeight]

    override init(_ theme: PresentationTheme) {
        chosen = theme.items.map { _ in PresentationWeight(0, 80, 15) }
        super.init(theme)
    }

    override func step(_ m: PresentationMoment) {
        for index in chosen.indices {
            chosen[index].to = m.isOpen && index == m.item && m.beat <= items.count ? 1 : 0
            chosen[index].step(m.dt, still: m.still)
        }
    }

    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let count = items.count, t = m.open, names = m.label * 3.6
        let area = CGRect(x: m.area.minX, y: m.area.minY + (names + 16 * m.u) * t, width: m.area.width, height: m.area.height - (names + 16 * m.u) * t)
        let wide = min(38 * m.u, area.width / CGFloat(count) * 0.16, area.height * 0.2)
        let start = CGPoint(x: area.midX, y: area.maxY - wide / 2), split = CGPoint(x: area.midX, y: presentationLerp(area.maxY, area.minY, 0.3))
        let ends = items.indices.map { CGPoint(x: column($0, of: count, in: area).midX, y: area.minY + wide / 2) }
        func curve(_ index: Int) -> Path {
            var path = Path()
            path.move(to: start)
            path.addLine(to: split)
            let middle = (split.y + ends[index].y) / 2
            path.addCurve(to: ends[index], control1: CGPoint(x: split.x, y: middle), control2: CGPoint(x: ends[index].x, y: middle))
            return path
        }
        for index in items.indices { pen.stroke(curve(index), pen.ink, wide) }
        for index in items.indices where chosen[index].x > 0.01 {
            pen.stroke(curve(index).trimmedPath(from: 0, to: presentationClamp(chosen[index].x)), pen.lite, wide * 0.62)
        }
        // While nothing is chosen the ball tries every road.
        if !m.still, !m.isOpen || m.item < 0 {
            let turn = (m.now * 0.36).truncatingRemainder(dividingBy: CGFloat(count)), index = min(count - 1, Int(turn)), part = turn - CGFloat(index)
            let ahead = curve(index).trimmedPath(from: 0, to: max(0.001, presentationRamp(part, 0.04, 0.8)))
            if let at = ahead.currentPoint { pen.circle(at, wide * 0.3 * (1 - presentationRamp(part, 0.86, 1)), pen.fill) }
        }
        guard m.see > 0 else { return }
        let values = items.contains { !$0.value.isEmpty }
        for index in items.indices {
            let box = column(index, of: count, in: m.home).insetBy(dx: 8, dy: 0)
            pen.label(items[index].label, in: CGRect(x: box.minX, y: box.minY, width: box.width, height: names * (values ? 0.5 : 1)), size: m.label, vertical: 1, opacity: m.see)
            if values { pen.label(items[index].value, in: CGRect(x: box.minX, y: box.minY + names * 0.52, width: box.width, height: names * 0.48), size: m.label * 1.55, weight: .bold, opacity: m.see) }
        }
    }
}

// MARK: - Ideia

/// The parts of one thing. They come together as they are explained.
final class PresentationWhole: PresentationDrawing {
    private var near: [PresentationWeight]

    override init(_ theme: PresentationTheme) {
        near = (0..<max(1, theme.items.count)).map { _ in PresentationWeight(0, 80, 12) }
        super.init(theme)
    }

    override func step(_ m: PresentationMoment) {
        for index in near.indices {
            near[index].to = theme.items.isEmpty || m.isOpen && index <= m.item ? 1 : 0
            near[index].step(m.dt, still: m.still)
        }
    }

    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let count = near.count, center = CGPoint(x: m.area.midX, y: m.area.midY)
        let breath = m.still ? 0 : sin(m.now * 1.2) * 0.012
        let radius = min(m.area.height * 0.4, m.area.width * 0.22) * (1 + breath)
        guard count > 1 else {
            pen.circle(center, radius, pen.lite, line: 6 * m.u)
            pen.circle(center, radius * 0.45 * near[0].x, pen.ink)
            return
        }
        let turn = 2 * CGFloat.pi / CGFloat(count)
        for index in 0..<count {
            let middle = -CGFloat.pi / 2 + turn * (CGFloat(index) + 0.5), out = radius * 0.24 * (1 - near[index].x)
            let tip = CGPoint(x: center.x + cos(middle) * out, y: center.y + sin(middle) * out)
            var slice = Path()
            slice.move(to: tip)
            slice.addArc(center: tip, radius: radius, startAngle: .radians(middle - turn / 2), endAngle: .radians(middle + turn / 2), clockwise: false)
            slice.closeSubpath()
            let current = m.isOpen ? index == m.item : index == 0
            pen.fill(slice, current ? pen.lite : pen.ink, line: 5 * m.u, lineColor: pen.fill)
        }
        guard m.see > 0 else { return }
        let home = m.home, reach = min(home.height * 0.4, home.width * 0.22) * 1.3, mid = CGPoint(x: home.midX, y: home.midY)
        for index in items.indices {
            let middle = -CGFloat.pi / 2 + turn * (CGFloat(index) + 0.5), right = cos(middle) >= -0.01
            let high = min(home.height / CGFloat((count + 1) / 2) * 0.9, m.label * 3.2)
            let x = mid.x + (right ? max(reach * 0.5, cos(middle) * reach) : min(-reach * 0.5, cos(middle) * reach)), y = mid.y + sin(middle) * reach
            let box = CGRect(x: right ? x : home.minX, y: presentationClamp(y - high / 2, home.minY, home.maxY - high), width: right ? home.maxX - x : x - home.minX, height: high)
            pen.label(items[index].label, in: box, size: m.label * 1.35, weight: .bold, align: right ? .leading : .trailing, opacity: m.see * presentationRamp(near[index].x, 0.3, 0.9))
        }
    }
}

// MARK: - Lista

/// One strip for each thing. The one being read is lit.
final class PresentationStrips: PresentationDrawing {
    private var length: [PresentationWeight]

    override init(_ theme: PresentationTheme) {
        length = theme.items.map { _ in PresentationWeight(0, 90, 17) }
        super.init(theme)
    }

    override func step(_ m: PresentationMoment) {
        for index in length.indices {
            length[index].to = !m.isOpen || index <= m.item ? 1 : 0
            length[index].step(m.dt, still: m.still)
        }
    }

    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let count = CGFloat(items.count)
        func strip(_ index: Int, in area: CGRect, _ part: CGFloat) -> CGRect {
            let step = min(area.height / count, 200 * m.u * presentationLerp(0.65, m.layout.large, m.open)), high = step * 0.82
            let top = area.minY + max(0, area.height - step * count) * presentationLerp(0.5, 0.12, m.open)
            // A closed window shows no words, so its strips have different lengths.
            let full = area.width * presentationLerp(0.55 + 0.45 * Self.noise(index, 5), 1, m.open)
            return CGRect(x: area.minX, y: top + step * CGFloat(index), width: high + (full - high) * part, height: high)
        }
        for index in items.indices {
            let part = presentationClamp(length[index].x), box = strip(index, in: m.area, part), current = m.isOpen ? index == m.item : index == 0
            pen.faded(max(0.16, min(1, part * 6))).fill(Path(roundedRect: box, cornerRadius: min(26 * m.u, box.height / 2)), current ? pen.lite : pen.ink)
            guard m.see > 0 else { continue }
            let home = strip(index, in: m.home, 1).insetBy(dx: 30 * m.u, dy: 4), color = (current ? pen.surface.onLite : pen.surface.onInk).color
            let shown = m.see * presentationRamp(part, 0.7, 1), both = !items[index].value.isEmpty
            pen.label(items[index].label, in: CGRect(x: home.minX, y: home.minY, width: home.width * (both ? 0.6 : 1), height: home.height), size: max(m.label * 1.15, min(m.label * 1.8, home.height * 0.36)),
                      align: .leading, color: color, opacity: shown)
            if both {
                pen.label(items[index].value, in: CGRect(x: home.minX + home.width * 0.62, y: home.minY, width: home.width * 0.38, height: home.height), size: max(m.label * 1.3, min(m.label * 2.1, home.height * 0.42)),
                          weight: .bold, align: .trailing, color: color, opacity: shown)
            }
        }
    }
}
