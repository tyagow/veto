import CoreGraphics

/// How deep the reader is: one sentence, all the subjects, one subject, the original words.
enum PresentationLayer: Int, CaseIterable, Comparable, Sendable {
    case essence, windows, theme, original
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// The controls at the bottom of the screen.
enum PresentationButton: Hashable, Sendable {
    case back, go, source, reading, library, another, answer, all
}

/// Where everything goes on one display. Pure math. Nothing here depends on the sentence on screen, so a new sentence
/// cannot move anything.
struct PresentationLayout: Equatable {
    let size: CGSize
    /// One design point: the drawings were made on 1600 × 1000.
    private(set) var u: CGFloat
    /// The corner of a window or of an idea.
    var corner: CGFloat { 38 * u }
    let text: CGFloat
    let spacing: CGFloat
    let control: CGFloat
    let margin: CGFloat
    let bar: CGRect
    let body: CGRect
    /// The tools stand a little above the edge. Zero in a window of their own, where they fill it.
    private let lift: CGFloat
    /// Caption beside the drawing, for very wide displays.
    let isWide: Bool
    /// The space around the drawing. In the window of one subject there is less of it.
    private let air: CGFloat

    init(size: CGSize, style: PresentationStyle) {
        self.size = size
        text = style.text
        spacing = style.spacing
        u = max(min(size.width / 1_600, size.height / 1_000), min(size.width, size.height) / 1_150, style.least)
        margin = (style.border * u * (0.7 + 0.3 * spacing)).rounded()
        control = style.control
        let height = style.tools == .elsewhere ? 0 : (54 * u * control).rounded()
        lift = style.tools == .inside ? (12 * u).rounded() : 0
        bar = CGRect(x: margin, y: size.height - height - lift, width: size.width - 2 * margin, height: height)
        air = min(1, style.border / 56) * u * spacing
        body = CGRect(x: margin, y: margin, width: size.width - 2 * margin, height: bar.minY - 34 * air - margin)
        isWide = size.width > size.height * 1.9
    }

    /// The same measures for a drawing that is only a part of the screen.
    func part(_ factor: CGFloat) -> PresentationLayout {
        var copy = self
        copy.u *= factor
        return copy
    }

    /// The one piece all the tools are on, as wide as the page. On the page it has the same color, so it is not seen;
    /// over a subject it is a rounded bar.
    var strip: CGRect { lift == 0 ? CGRect(x: 0, y: bar.minY, width: size.width, height: bar.height) : bar.insetBy(dx: -bar.height * 0.3, dy: 0) }
    /// The button that closes the stage. It sits with the other controls, so nothing lies over what is read.
    var close: CGRect { CGRect(x: bar.minX - bar.height * 0.3, y: bar.minY, width: bar.height, height: bar.height) }
    /// Where the rest of the bar starts.
    var controlsStart: CGFloat { close.maxX + 4 * u }

    /// Large letters grow less than small ones.
    var large: CGFloat { pow(text, 0.62) }
    var label: CGFloat { 30 * u * min(text, 2.1) }
    var captionSize: CGFloat { 86 * u * large }

    // MARK: A subject

    func caption(_ template: PresentationTemplate) -> CGRect {
        let free = body.width * 0.92
        if isWide {
            let width = min(free, body.width * 0.38)
            return CGRect(x: margin, y: margin, width: width, height: body.height)
        }
        // The belt leaves the upper left corner free, so the sentence may go deeper there.
        let diagonal = template == .machine && size.width > size.height
        return CGRect(x: margin, y: margin, width: diagonal ? min(free, size.width * 0.47) : free, height: diagonal ? size.height * 0.25 : body.height * 0.4)
    }

    /// `used` is the height of the tallest sentence of the subject, the same for all of them.
    func drawing(_ template: PresentationTemplate, used: CGFloat) -> CGRect {
        switch template {
        case .worlds: return CGRect(origin: .zero, size: size)
        case .reason, .next, .page: return body
        // Above the bar, so its words and the small windows never share a place.
        case .machine where size.width > size.height && !isWide: return CGRect(x: 0, y: 0, width: size.width, height: bar.minY)
        case .wheel, .sentence, .machine:
            if isWide {
                let left = body.minX + body.width * 0.38 + 60 * u
                return CGRect(x: left, y: body.minY, width: body.maxX - left, height: body.height)
            }
            let top = body.minY + used + 40 * air, room = max(120 * u, body.maxY - top)
            // On a display taller than wide a drawing keeps its shape and stays near its sentence.
            let high = size.height > size.width ? min(room, body.width * 1.2) : room
            return CGRect(x: body.minX, y: top + (room - high) * 0.35, width: body.width, height: high)
        }
    }

    /// The original text covers the drawing and leaves the sentence where it is.
    func paper(used: CGFloat) -> CGRect {
        // Nothing above it: the drawing had the words, so the paper takes the whole body.
        guard used > 0 else { return body }
        if isWide { return drawing(.sentence, used: 0) }
        let top = body.minY + used + 26 * u * spacing
        return CGRect(x: body.minX, y: top, width: body.width, height: max(120 * u, body.maxY - top))
    }

    // MARK: All subjects

    /// Full rows, the first with the fewest windows: what matters most is largest.
    func tiles(_ count: Int) -> [CGRect] {
        guard count > 0 else { return [] }
        let gap = 18 * u * spacing
        let area = CGRect(x: body.minX, y: body.minY, width: body.width, height: body.height)
        let columnsMax = max(1, Int((area.width + gap) / (min(area.width, 300 * u * text) + gap)))
        var best: (rows: Int, score: CGFloat)?
        for rows in 1...count {
            let columns = (count + rows - 1) / rows
            guard columns <= columnsMax else { continue }
            let width = (area.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
            let height = (area.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
            // A window lower than its title and a drawing is worse than any shape.
            let score = abs(log(width / height / 1.35)) + max(0, 190 * u * text - height) / (60 * u)
            if best == nil || score < best!.score { best = (rows, score) }
        }
        let rows = best?.rows ?? count
        let height = (area.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
        // With more than one row the important one is also taller.
        let first = rows > 1 ? height * (rows == 2 ? 1.16 : 1.1) : height
        let rest = rows > 1 ? (area.height - first - gap * CGFloat(rows - 1)) / CGFloat(rows - 1) : height
        var frames: [CGRect] = [], y = area.minY
        for row in 0..<rows {
            let inRow = count / rows + (row >= rows - count % rows ? 1 : 0)
            // Two windows in the first row: the first subject gets more room.
            let shares: [CGFloat] = inRow == 2 && row == 0 && count > 2 ? [0.56, 0.44] : Array(repeating: 1 / CGFloat(inRow), count: inRow)
            let tall = row == 0 ? first : rest, free = area.width - gap * CGFloat(inRow - 1)
            var x = area.minX
            for share in shares {
                frames.append(CGRect(x: x, y: y, width: free * share, height: tall))
                x += free * share + gap
            }
            y += tall + gap
        }
        return frames
    }

    /// Where the drawing sits in a closed window: under the title, or beside it in a low window.
    func miniature(in tile: CGSize) -> CGRect {
        let pad = 24 * u
        if tile.width > tile.height * 2.1 {
            return CGRect(x: tile.width * 0.56, y: pad, width: tile.width * 0.44 - pad - 52 * u, height: tile.height - 2 * pad)
        }
        return CGRect(x: pad, y: tile.height * 0.46, width: tile.width - 2 * pad, height: tile.height * 0.54 - pad)
    }

    /// The title of a closed window.
    func title(in tile: CGSize) -> CGRect {
        let pad = 26 * u
        let beside = tile.width > tile.height * 2.1
        return CGRect(x: pad, y: pad, width: (beside ? tile.width * 0.56 : tile.width) - 2 * pad - (beside ? 0 : 44 * u), height: (beside ? tile.height : tile.height * 0.46) - pad * 1.4)
    }

    // MARK: Controls

    struct Controls: Equatable {
        var buttons: [PresentationButton: CGRect] = [:]
        /// The other subjects, small, while one is open.
        var others: [CGRect] = []
    }

    /// `widths` are the buttons wanted and how wide their words are. What does not fit leaves in this order:
    /// the small windows, then the library, another form, reading. The others always stay, the answer among them.
    func controls(_ widths: [(PresentationButton, CGFloat)], others: Int) -> Controls {
        let gap = 6 * u
        var shown = widths
        func total() -> CGFloat { shown.reduce(0) { $0 + $1.1 + gap } - gap }
        for optional in [PresentationButton.library, .another, .reading, .all] where total() > bar.maxX - controlsStart { shown.removeAll { $0.0 == optional } }
        var out = Controls(), right = bar.maxX, left = controlsStart
        for (button, width) in shown where button == .back {
            out.buttons[button] = CGRect(x: left, y: bar.minY, width: width, height: bar.height)
            left += width + gap
        }
        for (button, width) in shown.filter({ $0.0 != .back }).reversed() {
            right -= width
            out.buttons[button] = CGRect(x: right, y: bar.minY, width: width, height: bar.height)
            right -= gap
        }
        let side = (bar.height * 0.62).rounded(), step = side + gap
        if others > 0, left + gap + CGFloat(others) * step < right {
            out.others = (0..<others).map { CGRect(x: left + gap + CGFloat($0) * step, y: bar.midY - side / 2, width: side, height: side) }
        }
        return out
    }

    // MARK: The last slide

    struct Closing: Equatable {
        /// What to do, and why.
        var words = CGRect.zero
        var options: [CGRect] = []
        /// The page with the words to copy, and where they go in it.
        var sheet = CGRect.zero, text = CGRect.zero
        var copy = CGRect.zero
        var write: CGRect?
    }

    /// `options` are the ways to answer. The widths are those of the two buttons.
    func closing(options: Int, copy: CGFloat, write: CGFloat?) -> Closing {
        var out = Closing()
        let isTall = size.height > size.width, gap = 70 * u, wide = min(body.width, 1_560 * u * pow(text, 0.4))
        let area = isWide ? CGRect(x: body.midX - wide / 2, y: body.minY, width: wide, height: body.height) : body
        let left: CGRect
        if isTall {
            left = CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height * 0.5)
            out.sheet = CGRect(x: area.minX, y: left.maxY + gap / 2, width: area.width, height: area.height * 0.5 - gap / 2)
        } else {
            left = CGRect(x: area.minX, y: area.minY, width: area.width * 0.46, height: area.height)
            out.sheet = CGRect(x: left.maxX + gap, y: area.minY, width: area.width - left.width - gap, height: area.height)
        }
        let row = label * (text > 1.45 ? 2 : 3.1), space = 10 * u, all = CGFloat(options) * (row + space) - (options > 0 ? space : 0)
        out.options = (0..<options).map { CGRect(x: left.minX, y: left.maxY - all + CGFloat($0) * (row + space), width: left.width, height: row) }
        out.words = CGRect(x: left.minX, y: left.minY, width: left.width, height: left.height - (options > 0 ? all + 36 * u : 0))
        let pad = 40 * u, high = max(44, 58 * u * control), inside = out.sheet.insetBy(dx: pad, dy: pad)
        // The button that finishes is always at the right corner. With little room the two stand one over the other.
        let stacks = write.map { $0 + copy + space > inside.width } ?? false
        if let write { out.write = CGRect(x: inside.maxX - min(write, inside.width), y: inside.maxY - high, width: min(write, inside.width), height: high) }
        let right = write == nil || stacks ? inside.maxX : inside.maxX - write! - space
        out.copy = CGRect(x: right - min(copy, inside.width), y: inside.maxY - high - (stacks ? high + space : 0), width: min(copy, inside.width), height: high)
        out.text = CGRect(x: inside.minX, y: inside.minY, width: inside.width, height: out.copy.minY - 20 * u - inside.minY)
        return out
    }
}
