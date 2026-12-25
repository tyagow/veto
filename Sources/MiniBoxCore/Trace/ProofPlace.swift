import SwiftUI

extension EnvironmentValues {
    @Entry var vetoProofActive = true
}

package struct VetoProofPlace<Content: View>: View {
    @Environment(\.vetoLayout) private var layout
    @Environment(\.colorScheme) private var scheme
    private var motion = VetoMotion()
    private let count: Int
    private let selected: Int?
    private let proof: (Int?) -> Content

    package init(count: Int, selected: Int?, @ViewBuilder proof: @escaping (Int?) -> Content) {
        self.count = count
        self.selected = selected
        self.proof = proof
    }

    package var body: some View {
        let inset: CGFloat = layout?.form == .cheia ? 24 : 16
        GeometryReader { proxy in
            VetoReserved(count + 1, selected: (selected ?? -1) + 1) { index in
                VetoScroll("proof.\(index)") {
                    VStack(alignment: .leading, spacing: 16) {
                        proof(index == 0 ? nil : index - 1)
                    }
                    .frame(maxWidth: .infinity, minHeight: max(0, proxy.size.height - 2 * inset), alignment: .topLeading)
                    .padding(inset)
                    .environment(\.vetoProofActive, index == (selected ?? -1) + 1)
                }
                // Only the incoming proof animates. Fading both would layer two paragraphs.
                .opacity(index == (selected ?? -1) + 1 ? 1 : 0.65)
                .animation(motion.animation, value: selected)
            }
        }.background(VetoTrace.palette(scheme).place.color)
    }
}

package struct VetoQuote: View {
    @Environment(\.colorScheme) private var scheme
    private let text: String
    private let marks: [Range<String.Index>]
    private let origin: String

    package init(_ text: String, marks: [Range<String.Index>] = [], origin: String = "") {
        self.text = text
        self.marks = marks
        self.origin = origin
    }

    private var highlighted: AttributedString {
        var result = AttributedString(text)
        for range in marks {
            if let r = Range(range, in: result) {
                result[r].backgroundColor = VetoTrace.palette(scheme).mark.color
                result[r].foregroundColor = VetoTrace.onMark.color
            }
        }
        return result
    }

    package var body: some View {
        let p = VetoTrace.palette(scheme)
        VStack(alignment: .leading, spacing: 8) {
            p.rule.color.frame(height: 1)
            if !origin.isEmpty { VetoText(origin, role: .caption).foregroundStyle(p.quiet.color) }
            VetoText(Text(highlighted), role: .body, id: "quote", source: text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
