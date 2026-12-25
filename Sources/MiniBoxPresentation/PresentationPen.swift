import AppKit
import MiniBoxCore
import SwiftUI

func presentationLerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
func presentationClamp(_ x: CGFloat, _ low: CGFloat = 0, _ high: CGFloat = 1) -> CGFloat { min(high, max(low, x)) }
/// Smooth from 0 to 1 while `x` goes from `a` to `b`.
func presentationRamp(_ x: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
    let t = presentationClamp((x - a) / (b - a))
    return t * t * (3 - 2 * t)
}

/// A value that follows its target with weight. Without motion it is already there.
struct PresentationWeight {
    var x: CGFloat
    var to: CGFloat
    var v: CGFloat = 0
    var stiffness: CGFloat = 90
    var friction: CGFloat = 17

    init(_ x: CGFloat, _ stiffness: CGFloat = 90, _ friction: CGFloat = 17) {
        self.x = x; to = x; self.stiffness = stiffness; self.friction = friction
    }

    mutating func step(_ dt: CGFloat, still: Bool) {
        guard !still else { x = to; v = 0; return }
        for _ in 0..<2 {
            let half = dt / 2
            v += (stiffness * (to - x) - friction * v) * half
            x += v * half
        }
        if abs(x - to) < 0.0004, abs(v) < 0.0004 { x = to; v = 0 }
    }
}

/// Draws flat shapes and text that was measured before.
@MainActor
struct PresentationPen {
    var context: GraphicsContext
    let letters: PresentationLetters
    let palette: MiniBoxTheme.PresentationPalette
    let surface: MiniBoxTheme.PresentationPalette.Surface

    var ink: Color { surface.ink.color }
    var lite: Color { surface.lite.color }
    var fill: Color { surface.fill.color }

    func on(_ surface: MiniBoxTheme.PresentationPalette.Surface) -> PresentationPen {
        PresentationPen(context: context, letters: letters, palette: palette, surface: surface)
    }

    func faded(_ opacity: CGFloat) -> PresentationPen {
        var copy = self
        copy.context.opacity *= opacity
        return copy
    }

    func clipped(_ path: Path) -> PresentationPen {
        var copy = self
        copy.context.clip(to: path)
        return copy
    }

    func fill(_ path: Path, _ color: Color, line: CGFloat = 0, lineColor: Color? = nil) {
        context.fill(path, with: .color(color))
        if line > 0 { context.stroke(path, with: .color(lineColor ?? ink), lineWidth: line) }
    }

    func stroke(_ path: Path, _ color: Color, _ width: CGFloat, dash: [CGFloat] = []) {
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
    }

    func circle(_ center: CGPoint, _ radius: CGFloat, _ color: Color, line: CGFloat = 0, lineColor: Color? = nil) {
        guard radius > 0.05 else { return }
        fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)), color, line: line, lineColor: lineColor)
    }

    // MARK: Text

    private func word(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: Color, at point: CGPoint, opacity: CGFloat) {
        guard opacity > 0.004 else { return }
        var layer = context
        layer.opacity *= opacity
        layer.draw(Text(text).font(Font(letters.font(size, weight) as CTFont)).tracking(PresentationLetters.tracking(size)).foregroundStyle(color),
                   at: point, anchor: .leading)
    }

    enum Align { case leading, center, trailing }

    /// `reveal` is how visible each word is, and `grow` how far the underline has come.
    func paragraph(_ paragraph: PresentationLetters.Paragraph, at origin: CGPoint, width: CGFloat? = nil, align: Align = .leading, color: Color,
                   underline: Color? = nil, grow: CGFloat = 1, opacity: CGFloat = 1, reveal: (Int) -> CGFloat = { _ in 1 }) {
        let box = width ?? paragraph.width
        func left(_ line: Int) -> CGFloat {
            switch align {
            case .leading: origin.x
            case .center: origin.x + (box - paragraph.widths[line]) / 2
            case .trailing: origin.x + box - paragraph.widths[line]
            }
        }
        if let underline, grow > 0 {
            for mark in paragraph.marks {
                let thick = max(3, paragraph.size * 0.1)
                let y = origin.y + CGFloat(mark.line) * paragraph.lineHeight + paragraph.lineHeight / 2 + paragraph.size * 0.42
                var layer = context
                layer.opacity *= opacity
                layer.fill(Path(CGRect(x: left(mark.line) + mark.x, y: y, width: mark.width * grow, height: thick)), with: .color(underline))
            }
        }
        for (index, item) in paragraph.words.enumerated() {
            word(item.text, paragraph.size, paragraph.weight, color,
                 at: CGPoint(x: left(item.line) + item.x, y: origin.y + (CGFloat(item.line) + 0.5) * paragraph.lineHeight), opacity: opacity * reveal(index))
        }
    }

    /// A short text inside a box: it gets smaller until it fits, and never breaks a word.
    func label(_ text: String, in box: CGRect, size: CGFloat, weight: NSFont.Weight = .semibold, align: Align = .center, vertical: CGFloat = 0.5,
               color: Color? = nil, opacity: CGFloat = 1) {
        guard opacity > 0.004, !text.isEmpty, box.width > 4, box.height > 4 else { return }
        let made = letters.paragraph(text, size: size, weight: weight, box: box.size)
        paragraph(made, at: CGPoint(x: box.minX, y: box.minY + (box.height - made.height) * vertical), width: box.width, align: align,
                  color: color ?? ink, opacity: opacity)
    }
}
