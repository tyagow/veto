import SwiftUI

package struct VetoAction {
    let titles: [String]
    let index: Int
    let perform: () -> Void
    package init(_ title: String, perform: @escaping () -> Void) {
        self.init([title], index: 0, perform: perform)
    }
    package init(_ titles: [String], index: Int, perform: @escaping () -> Void) {
        self.titles = titles
        self.index = index
        self.perform = perform
    }
}

package struct VetoFooter: View {
    @Environment(\.vetoLayout) private var layout
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    private let primary: VetoAction?
    private let secondary: [VetoAction]
    private let note: String
    private let isBusy: Bool
    private let speed: VetoSpeedLabel
    private let more: VetoAction?
    private let menu: AnyView?

    package init(_ primary: VetoAction?, secondary: [VetoAction] = [], note: String = "", isBusy: Bool = false, speed: VetoSpeedLabel = VetoSpeedLabel(),
                 more: VetoAction? = nil, menu: AnyView? = nil) {
        self.primary = primary
        self.secondary = secondary
        self.note = note
        self.isBusy = isBusy
        self.speed = speed
        self.more = more
        self.menu = menu
    }

    private func button(_ action: VetoAction, primary: Bool = false) -> some View {
        let palette = VetoTrace.palette(scheme)
        return Button(action: action.perform) {
            VetoReserved(action.titles.count, selected: action.index, alignment: primary ? .center : .topLeading) { index in
                let title = Text(verbatim: action.titles[index])
                VetoText(title,
                         role: primary ? .primary : .secondary, id: "button.\(action.titles[0]).\(index)")
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, primary ? 18 * metrics.text : 4)
            .frame(minWidth: 44, minHeight: primary ? 52 * metrics.text : 44)
            .foregroundStyle(primary ? palette.onAction.color : palette.ink.color)
            .background(primary ? palette.action.color : .clear, in: RoundedRectangle(cornerRadius: VetoTrace.buttonRadius))
            .contentShape(Rectangle())
        }.buttonStyle(VetoPress())
    }

    package var body: some View {
        let full = layout?.form == .cheia
        HStack(spacing: full ? 16 : 8) {
            if let menu { menu }
            ForEach(0..<min(secondary.count, 3), id: \.self) { i in button(secondary[i]) }
            Spacer(minLength: 0)
            if isBusy && !note.isEmpty {
                VetoBusy(note, role: .caption, id: "note." + note, speed: speed).lineLimit(2).layoutPriority(-1)
            } else if isBusy {
                speed
            } else if !note.isEmpty {
                VetoText(note, role: .caption, id: "note." + note).foregroundStyle(VetoTrace.palette(scheme).quiet.color)
                    .lineLimit(2).multilineTextAlignment(.trailing).layoutPriority(-1)
            }
            if let more { button(more) }
            if let primary { button(primary, primary: true).keyboardShortcut(.defaultAction).layoutPriority(2) }
        }
        .lineLimit(1)
        .padding(.horizontal, layout?.inset ?? 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(scheme == .dark ? VetoTrace.chrome.color : VetoTrace.palette(scheme).place.color)
        .overlay(alignment: .top) { Rectangle().fill(VetoTrace.palette(scheme).rule.color).frame(height: 1) }
    }
}

package struct VetoPress: ButtonStyle {
    private var motion = VetoMotion()
    @State private var hover = false

    package init() {}
    package func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(hover ? 0.08 : 0), in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
            .brightness(configuration.isPressed ? -0.08 : hover ? 0.045 : 0)
            .scaleEffect(configuration.isPressed && motion.animation != nil ? 0.975 : 1)
            .animation(motion.animation, value: configuration.isPressed)
            .animation(motion.animation, value: hover)
            .onHover { hover = $0 }
    }
}
