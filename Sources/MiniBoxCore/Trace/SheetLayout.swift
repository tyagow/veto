import SwiftUI

package enum VetoSheetForm: CaseIterable, Sendable {
    case cheia, meia, pequena

    /// The input excludes the Dock and menu bar. A compact sheet leaves the source visible.
    package func size(on screen: CGSize, text: CGFloat) -> CGSize {
        if self == .cheia { return screen }
        let portrait = screen.width <= 1250 && screen.height > screen.width
        let beside = screen.width - (screen.width >= 2000 ? 800 : 560) - 42
        let width = portrait ? screen.width - 28 : max(screen.width / 2, beside)
        let height = portrait ? screen.height / 2 - 28 : screen.height - 28
        if self == .meia { return CGSize(width: width, height: height) }
        return CGSize(width: min(width, (portrait ? 680 : 600) * text), height: min(height, 540 * text))
    }
}

package struct VetoSheetLayout: Equatable, Sendable {
    package let form: VetoSheetForm
    package let header, left, place, footer: CGRect
    package let original: CGRect?
    package let unit, rowHeight: CGFloat
    package let wide: Bool
    /// The space at the sides of the page.
    package let inset: CGFloat
    /// The facts of the header stand under its name, not beside it.
    package let stacksFacts: Bool
    package let lineSlots: Int

    package init(size: CGSize, form: VetoSheetForm, text: CGFloat, singleColumn: Bool = false) {
        self.form = form
        let w = size.width, h = size.height, scale = max(1, text)
        let full = form == .cheia, vertical = full && h > w && w <= 1250
        wide = w > 1.9 * h
        // A window that a person made small keeps its room for the text.
        let short = full && !vertical && h < 700 * scale
        stacksFacts = !full || vertical
        unit = max(min(w / 1600, h / 1000), min(w, h) / 1150)
        let top = full && !vertical ? (short ? 64 : 84) * scale : 34 + max(44, 28.6 * scale) + 42.9 * scale
        let bottom = (short ? 64 : full ? 78 : 72) * scale
        header = CGRect(x: 0, y: 0, width: w, height: top)
        footer = CGRect(x: 0, y: h - bottom, width: w, height: bottom)
        inset = full && !short ? 44 : 28
        let y = top + (short ? 16 : full ? 30 : form == .meia ? 22 : 18)
        let height = max(0, h - bottom - y - (short ? 12 : full ? 26 : form == .meia ? 18 : 14))
        let width = max(0, w - 2 * inset)
        if form == .pequena || singleColumn {
            left = CGRect(x: inset, y: y, width: width, height: height)
            place = .zero
            original = nil
        } else if vertical {
            let first = max(0, height - 26) / 2.02
            left = CGRect(x: inset, y: y, width: width, height: first)
            place = CGRect(x: inset, y: left.maxY + 26, width: width, height: first * 1.02)
            original = nil
        } else {
            let gap: CGFloat = full ? 44 : 30
            let third = w >= 2000
            let ratio: CGFloat = third ? 1 / 2.5 : full ? 1.22 / 2.22 : 1.36 / 2.36
            left = CGRect(x: inset, y: y, width: (width - gap) * ratio, height: height)
            let rest = width - left.width - gap
            place = CGRect(x: left.maxX + gap, y: y, width: third ? (rest - 14) / 2 : rest, height: height)
            original = third ? place.offsetBy(dx: place.width + 14, dy: 0) : nil
        }
        let metrics = MiniBoxScaleMetrics().scaledText(by: scale)
        let phrase = VetoTextRole.phrase.points(form: form, metrics: metrics, unit: unit)
        let support = VetoTextRole.support.points(form: form, metrics: metrics, unit: unit)
        rowHeight = ceil(2 * 1.12 * phrase + 1.35 * support)
        lineSlots = min(5, Int((left.height + 12) / (rowHeight + 12)))
    }
}
