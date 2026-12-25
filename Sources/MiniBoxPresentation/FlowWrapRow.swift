import MiniBoxCore
import SwiftUI

package struct FlowWrapRow: Layout {
    /// Where a row narrower than the bounds sits.
    package enum RowAlignment { case leading, center }

    var spacing: CGFloat = MiniBoxTheme.Space.s2
    /// The Chat reads from the left edge, so its rows start there; the Estúdio's chip rows stay centered.
    var alignment: RowAlignment = .center

    package init(spacing: CGFloat = MiniBoxTheme.Space.s2, alignment: RowAlignment = .center) {
        self.spacing = spacing
        self.alignment = alignment
    }

    /// The x where a row of `rowWidth` starts inside bounds that begin at `minX` and are `width` wide.
    package static func rowStart(rowWidth: CGFloat, minX: CGFloat, width: CGFloat, alignment: RowAlignment) -> CGFloat {
        switch alignment {
        case .leading: minX
        case .center: minX + max(0, (width - rowWidth) / 2)
        }
    }

    package func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 520
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var widestRow: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.init(width: maxWidth, height: nil))
            if rowWidth > 0 && rowWidth + spacing + size.width > maxWidth {
                widestRow = max(widestRow, rowWidth)
                totalHeight += rowHeight + spacing
                rowWidth = size.width
                rowHeight = size.height
            } else {
                rowWidth = rowWidth > 0 ? rowWidth + spacing + size.width : size.width
                rowHeight = max(rowHeight, size.height)
            }
        }
        widestRow = max(widestRow, rowWidth)
        totalHeight += rowHeight
        return CGSize(width: min(maxWidth, widestRow), height: totalHeight)
    }

    package func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var rows: [[(LayoutSubview, CGSize)]] = [[]]
        var currentWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.init(width: bounds.width, height: nil))
            if !rows[rows.count - 1].isEmpty && currentWidth + spacing + size.width > bounds.width {
                rows.append([(subview, size)])
                currentWidth = size.width
            } else {
                rows[rows.count - 1].append((subview, size))
                currentWidth = currentWidth > 0 ? currentWidth + spacing + size.width : size.width
            }
        }

        var y = bounds.minY
        for row in rows {
            let rowTotalWidth = row.reduce(CGFloat(0)) { $0 + $1.1.width } + CGFloat(max(0, row.count - 1)) * spacing
            let rowMaxHeight = row.map(\.1.height).max() ?? 0
            var x = Self.rowStart(rowWidth: rowTotalWidth, minX: bounds.minX, width: bounds.width, alignment: alignment)
            for (subview, size) in row {
                subview.place(
                    at: CGPoint(x: x, y: y + (rowMaxHeight - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += rowMaxHeight + spacing
        }
    }
}
