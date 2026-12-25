import SwiftUI

@MainActor @Observable
package final class VetoBridgeClock {
    package internal(set) var bridge = 0.0
    @ObservationIgnored private var task: Task<Void, Never>?

    package init() {}
    package func start(still: Bool) {
        task?.cancel()
        guard !still && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            bridge = 1
            return
        }
        bridge = 0
        task = Task { [weak self] in
            let start = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                self?.bridge = min(1, elapsed / VetoTrace.duration)
                if elapsed >= VetoTrace.duration { return }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
}

package struct VetoLine: View {
    package enum State { case normal, on, waiting, refused, chosen }
    @Environment(\.vetoLayout) private var layout
    @Environment(\.vetoRegion) private var region
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    private let phrase, support, id: String
    private let isVeto: Bool
    private let prominent: Bool
    @SwiftUI.State private var hover = false // "State" alone is the enum above
    private var motion = VetoMotion()
    private let listMinimum: CGFloat?
    private let state: State
    private let bridge: Double
    private let action: () -> Void

    package init(_ phrase: String, support: String, id: String, isVeto: Bool = false, prominent: Bool = false, listMinimum: CGFloat? = nil,
                 state: State = .normal, bridge: Double = 1, action: @escaping () -> Void) {
        self.phrase = phrase
        self.support = support
        self.id = id
        self.isVeto = isVeto
        self.prominent = prominent
        self.listMinimum = listMinimum
        self.state = state
        self.bridge = bridge
        self.action = action
    }

    package var body: some View {
        let p = VetoTrace.palette(scheme)
        let scale = metrics.text
        let waiting = state == .waiting
        let grown: Double = 0.3 + 0.7 * (1 - pow(1 - bridge, 3))
        Button(action: action) {
            let words = Text(verbatim: phrase)
            let active = state == .on || state == .chosen
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 12) {
                    if isVeto { Image(systemName: "sparkles").foregroundStyle(p.focus.color) }
                    VetoText(words, role: prominent ? .phrase : .title, id: id + ".phrase", source: phrase)
                        .lineLimit(region == .place || listMinimum != nil ? nil : 2).layoutPriority(1)
                        .foregroundStyle(state == .refused ? p.quiet.color : p.ink.color)
                    Spacer(minLength: 0)
                    Image(systemName: state == .chosen ? "checkmark" : "chevron.right")
                        .foregroundStyle(active ? p.focus.color : p.quiet.color)
                        .offset(x: hover && motion.animation != nil ? 3 : 0)
                }
                .layoutPriority(1)
                if !support.isEmpty {
                    // A one-line title leaves room for a second line of context. Longer
                    // explanations are already available in full in the selected proof.
                    ViewThatFits(in: .vertical) {
                        VetoText(support, role: .support, id: id + ".support")
                            .fixedSize(horizontal: false, vertical: true)
                        VetoText(L("Ver detalhes"), role: .caption, id: id + ".details")
                    }
                    .foregroundStyle(p.quiet.color).help(support)
                }
            }
            .padding(.horizontal, 14)
            .opacity(waiting ? 0 : 1)
            .overlay(alignment: .leading) {
                if waiting {
                    // The width is already the final one, so the text size does not apply to it again.
                    VetoGhost(order: Int(id.suffix(1)) ?? 0).frame(width: (layout?.left.width ?? 200) * 0.68)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .frame(minHeight: listMinimum.map { $0 * scale }, alignment: .topLeading)
            .frame(height: listMinimum != nil || region == .place ? nil : layout?.rowHeight, alignment: .leading)
            .background(p.focus.color.opacity(active ? 0.09 : hover ? 0.055 : 0), in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
            .overlay(alignment: .leading) {
                if active {
                    Capsule().fill(p.focus.color).frame(width: 3)
                        .scaleEffect(x: 1, y: CGFloat(grown))
                        .padding(.vertical, 8)
                }
            }
            .animation(motion.animation, value: hover)
            .onHover { hover = $0 }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).multilineTextAlignment(.leading)
        .disabled(waiting)
        .accessibilityLabel(waiting ? L("Lendo") : phrase + " " + support)
        .accessibilityAddTraits(state == .on ? .isSelected : [])
    }
}
