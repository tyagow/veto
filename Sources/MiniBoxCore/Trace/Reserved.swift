import SwiftUI

package struct VetoReserved<Variant: View>: View {
    let count: Int
    let selected: Int
    let alignment: Alignment
    let variant: (Int) -> Variant

    package init(_ count: Int, selected: Int, alignment: Alignment = .topLeading, @ViewBuilder variant: @escaping (Int) -> Variant) {
        self.count = count
        self.selected = selected
        self.alignment = alignment
        self.variant = variant
    }

    package var body: some View {
        ZStack(alignment: alignment) {
            ForEach(0..<count, id: \.self) { i in
                variant(i).opacity(i == selected ? 1 : 0)
                    .allowsHitTesting(i == selected).accessibilityHidden(i != selected)
            }
        }
    }
}
