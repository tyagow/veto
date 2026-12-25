import SwiftUI

package struct VetoSheet<Left: View, Place: View>: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme
    @Environment(\.vetoProbe) private var probe
    private let form: VetoSheetForm
    private let header: VetoContextHeader
    private let footer: VetoFooter
    private let singleColumn: Bool
    private let original: AnyView?
    private let left: (VetoSheetLayout) -> Left
    private let place: (VetoSheetLayout) -> Place

    package init(_ form: VetoSheetForm, header: VetoContextHeader, footer: VetoFooter,
                 singleColumn: Bool = false, original: AnyView? = nil, @ViewBuilder left: @escaping (VetoSheetLayout) -> Left,
                 @ViewBuilder place: @escaping (VetoSheetLayout) -> Place) {
        self.form = form
        self.header = header
        self.footer = footer
        self.original = original
        self.singleColumn = singleColumn
        self.left = left
        self.place = place
    }

    package var body: some View {
        let palette = VetoTrace.palette(scheme)
        GeometryReader { proxy in
            let m = VetoSheetLayout(size: proxy.size, form: form, text: metrics.text, singleColumn: singleColumn)
            ZStack(alignment: .topLeading) {
                palette.background.color
                header.region(.header, m.header)
                left(m).region(.left, m.left)
                if !m.place.isEmpty {
                    place(m).background(palette.place.color)
                        .clipShape(RoundedRectangle(cornerRadius: VetoTrace.sheetRadius))
                        .overlay { RoundedRectangle(cornerRadius: VetoTrace.sheetRadius).strokeBorder(palette.rule.color).allowsHitTesting(false) }
                        .region(.place, m.place)
                }
                if let rect = m.original {
                    original.region(.original, rect)
                }
                footer.region(.footer, m.footer)
            }
            .foregroundStyle(palette.ink.color)
            .tint(palette.focus.color)
            .environment(\.vetoLayout, m)
            .overlay { if form != .cheia { Rectangle().strokeBorder(palette.rule.color, lineWidth: 1).allowsHitTesting(false) } }
            .vetoMeasurements(probe)
        }
    }
}

private extension View {
    func region(_ region: VetoRegion, _ rect: CGRect) -> some View {
        environment(\.vetoRegion, region)
            .frame(width: rect.width, height: rect.height, alignment: .topLeading)
            .vetoProbe("area", region: region)
            .position(x: rect.midX, y: rect.midY)
    }
}

package struct VetoScroll<Content: View>: View {
    @Environment(\.vetoRegion) private var region
    private let id: String
    private let content: Content
    package init(_ id: String, @ViewBuilder content: () -> Content) {
        self.id = id
        self.content = content()
    }

    package var body: some View {
        ScrollView {
            content.frame(maxWidth: .infinity, alignment: .leading)
        }.vetoScrollViewport("\(region).\(id)", region: region)
    }
}
