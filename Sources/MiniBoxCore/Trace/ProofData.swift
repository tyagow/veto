import SwiftUI

package struct VetoBars: View {
    @Environment(\.colorScheme) private var scheme
    package struct Bar: Sendable {
        let label, value: String
        let fraction: CGFloat
        package init(_ label: String, value: String, fraction: CGFloat) {
            self.label = label
            self.value = value
            self.fraction = fraction
        }
    }
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.vetoProofActive) private var active
    let bars: [Bar]
    package init(_ bars: [Bar]) { self.bars = bars }

    package var body: some View {
        let palette = VetoTrace.palette(scheme)
        if bars.count == 2 {
            HStack(alignment: .top, spacing: 16) {
                ForEach(bars.indices, id: \.self) { i in
                    let bar = bars[i]
                    VStack(spacing: 10) {
                        VetoText(bar.value, role: .item, weight: .semibold).monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                        RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.small)
                            .fill(i == 0 ? palette.bars.color : palette.focus.color)
                            .frame(maxWidth: 160).frame(height: max(1, 136 * bar.fraction))
                            .scaleEffect(y: active ? 1 : 0.25, anchor: .bottom)
                    }
                    .frame(maxWidth: .infinity, minHeight: 136 + 40 * metrics.text, alignment: .bottom)
                }
            }
            HStack(alignment: .top, spacing: 16) {
                ForEach(bars.indices, id: \.self) { i in
                    VetoText(bars[i].label, role: .caption)
                        .foregroundStyle(palette.quiet.color).frame(maxWidth: .infinity)
                }
            }
        } else {
            horizontal(palette)
        }
    }

    private func horizontal(_ palette: VetoTrace.Palette) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(bars.indices, id: \.self) { i in
                let bar = bars[i]
                HStack {
                    VetoText(bar.label, role: .caption)
                    Spacer()
                    VetoText(bar.value, role: .item, weight: .semibold)
                }
                GeometryReader { g in
                    (i == 0 ? palette.bars.color : palette.focus.color).frame(width: g.size.width * bar.fraction)
                        .scaleEffect(x: active ? 1 : 0.25, anchor: .leading)
                }.frame(height: 16)
            }
        }
    }
}

package struct VetoDays: View {
    let days: [(String, String)]
    package init(_ days: [(String, String)]) { self.days = days }
    package var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(days.indices, id: \.self) { i in
                VStack(alignment: .leading) {
                    VetoText(days[i].0, role: .caption)
                    Rectangle().frame(height: 3).overlay(alignment: .leading) { Circle().frame(width: 10, height: 10) }
                    VetoText(days[i].1, role: .item)
                }
            }
        }
    }
}

package struct VetoTable: View {
    @Environment(\.colorScheme) private var scheme
    let rows: [[String]]
    package init(_ rows: [[String]]) { self.rows = rows }
    package var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            ForEach(rows.indices, id: \.self) { i in
                GridRow {
                    ForEach(rows[i].indices, id: \.self) { j in
                        VetoText(rows[i][j], role: .item, weight: i == 0 ? .semibold : .regular)
                    }
                }
                VetoTrace.palette(scheme).rule.color.frame(height: 1).gridCellUnsizedAxes(.horizontal)
            }
        }
    }
}

package struct VetoItems: View {
    let items: [(String, String)]
    package init(_ items: [(String, String)]) { self.items = items }
    package var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(items.indices, id: \.self) { i in
                HStack(alignment: .firstTextBaseline) {
                    VetoText(items[i].0, role: .caption)
                    Spacer()
                    VetoText(items[i].1, role: .item, weight: .semibold)
                }
            }
        }
    }
}
