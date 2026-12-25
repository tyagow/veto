import SwiftUI

struct MiniBoxCenterTraceDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    let model: MiniBoxCenterModel
    var still: () -> Bool = { false }

    var body: some View {
        // Under the pointer the two colors change places, at once, and stay so while the card is open. Nothing grows or glows.
        dot
            .animation(reduced || still() ? nil : .easeOut(duration: 0.1), value: awake)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.buttonName)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.onPress() }
            .accessibilityAction(named: L("Mais ações")) { model.onExpandAccessible() }
    }

    private var awake: Bool { model.isHoveringDot || model.isOpen }

    private var dot: some View {
        let ground = awake ? VetoTrace.chrome.color : VetoTrace.mint.color, ink = awake ? VetoTrace.mint.color : VetoTrace.onMark.color
        return ZStack {
            Circle().fill(ground)
                .overlay { Circle().strokeBorder(awake ? VetoTrace.mint.color : VetoTrace.chrome.color, lineWidth: 3) }
            let active = model.status?.kind == .transcribing || model.working
            if model.flash == .success {
                Image(systemName: "checkmark").resizable().scaledToFit().frame(width: 23, height: 23)
                    .foregroundStyle(ink)
            } else {
                VetoMark().fill(ink).frame(width: 31, height: 31)
            }
            if active {
                if reduced || still() {
                    Circle().strokeBorder(ink, lineWidth: 2).padding(6)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
                        let phase = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                        Circle().trim(from: 0, to: 0.34).stroke(ink, style: .init(lineWidth: 3, lineCap: .round))
                            .padding(7).rotationEffect(.degrees(360 * phase))
                    }
                }
            }
        }
        .frame(width: 52, height: 52)
        .frame(width: 60, height: 60)
    }
}

struct MiniBoxCenterTraceStatus: View {
    let model: MiniBoxCenterModel

    var body: some View {
        if let status = model.status {
            HStack(spacing: 16) {
                VetoText(status.label, role: .secondary).lineLimit(2)
                if let action = status.actions.first {
                    Button(action: action.perform) {
                        let title = Text(verbatim: action.title).underline(color: VetoTrace.mint.color)
                        VetoText(title,
                                 role: .secondary, id: "status", weight: .semibold)
                            .frame(minHeight: 44).fixedSize()
                    }.buttonStyle(.plain)
                }
            }
            .foregroundStyle(VetoTrace.onChrome.color)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(VetoTrace.chrome.color)
        }
    }
}
