import SwiftUI

package struct VetoMark: Shape {
    package init() {}

    package func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 1, y: 4))
        p.addLines([CGPoint(x: 6, y: 4), CGPoint(x: 12, y: 15), CGPoint(x: 9.5, y: 20)])
        p.closeSubpath()
        p.move(to: CGPoint(x: 12, y: 12))
        p.addLines([CGPoint(x: 16, y: 4), CGPoint(x: 22, y: 4), CGPoint(x: 14, y: 20), CGPoint(x: 11, y: 15)])
        p.closeSubpath()
        return p.applying(.init(scaleX: rect.width / 24, y: rect.height / 24))
    }
}

package struct VetoContextHeader: View {
    @Environment(\.vetoLayout) private var layout
    private let name: String
    private let context: [(String, String)]
    private let back: Bool
    private let close: () -> Void

    package init(_ name: String, context: [(String, String)] = [], back: Bool = false, close: @escaping () -> Void) {
        self.name = name
        self.context = context
        self.back = back
        self.close = close
    }

    private var brand: some View {
        HStack(spacing: 12) {
            VetoMark().fill(VetoTrace.mint.color).frame(width: 30, height: 30)
            VetoText("Veto", role: .brand)
            Divider().frame(height: 22).overlay(VetoTrace.label.color.opacity(0.25))
            VetoText(name, role: .brand, weight: .regular).foregroundStyle(VetoTrace.label.color)
        }
    }

    private var details: some View {
        // Short facts stand together. Only long ones share the whole width in equal parts.
        ViewThatFits(in: .horizontal) {
            if context.count > 1 { fields(context.count).fixedSize(horizontal: true, vertical: false) }
            // Beside the name of a small window there is only room for the first one.
            if layout?.stacksFacts == false, layout?.header.width ?? 0 <= 1250 { fields(1) } else { fields(context.count) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fields(_ count: Int) -> some View {
        HStack(alignment: .top, spacing: 28) {
            ForEach(0..<min(context.count, count, 3), id: \.self) { i in
                if context[i].0.allSatisfy(\.isWhitespace) {
                    // A fact that may still come keeps its part of the width, so a long one before it never wraps again.
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        VetoText(context[i].0, role: .label).foregroundStyle(VetoTrace.label.color)
                        VetoText(context[i].1.isEmpty ? " " : context[i].1, role: .value)
                            .lineLimit(2).help(context[i].1)
                    }
                }
            }
        }
    }

    package var body: some View {
        let stacked = layout?.stacksFacts ?? true
        VStack(spacing: 4) {
            HStack(spacing: 28) {
                brand
                if stacked { Spacer(minLength: 0) } else { details }
                Button(action: close) {
                    VetoReserved(2, selected: back ? 1 : 0) { i in
                        let title = Text(Image(systemName: i == 1 ? "chevron.left" : "xmark")) + Text("  esc")
                        VetoText(title, role: .caption, id: "close.\(i)").frame(minHeight: 44)
                    }
                }.buttonStyle(.plain).accessibilityLabel(back ? L("Voltar") : L("Fechar")).keyboardShortcut(.cancelAction).fixedSize()
            }
            if stacked && !context.isEmpty { details }
        }
        .lineLimit(1)
        .padding(.horizontal, layout?.inset ?? 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(VetoTrace.onChrome.color)
        .background(VetoTrace.chrome.color)
        .overlay(alignment: .bottom) { Color.white.opacity(0.1).frame(height: 1) }
        // Two clicks on the header: the whole display, and back to the window. The small sheets have only one size.
        .miniBoxWindowDragHandle(zoomOnDoubleClick: layout?.form == .cheia)
    }
}
