import SwiftUI

/// How the waiting drawings move. Tests stand still, or stop at one instant to film a sequence.
package enum VetoWaitMotion: Equatable, Sendable { case live, still, at(TimeInterval) }

package extension EnvironmentValues {
    @Entry var vetoWait: VetoWaitMotion = .live
    /// A closed window keeps its views: what moves in them would still use the processor.
    @Entry var vetoIsHidden = false
}

/// Gives its content the time in seconds, or nothing when it must stand still. Only what is drawn changes, never a size.
package struct VetoTicking<Content: View>: View {
    @Environment(\.vetoWait) private var wait
    @Environment(\.vetoIsHidden) private var isHidden
    private var motion = VetoMotion()
    private let content: (TimeInterval?) -> Content

    package init(@ViewBuilder content: @escaping (TimeInterval?) -> Content) { self.content = content }

    package var body: some View {
        if case .at(let time) = wait {
            content(time)
        } else if wait == .still || motion.animation == nil {
            content(nil)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: isHidden)) { tick in content(tick.date.timeIntervalSinceReferenceDate) }
        }
    }
}

enum VetoWave {
    /// From 0 to 1, again and again. A later `order` starts a little after the one before it.
    static func phase(_ time: TimeInterval, period: Double, order: Int = 0) -> Double {
        let turn = time / period - Double(order) * 0.09
        return turn - turn.rounded(.down)
    }

    /// One soft light that crosses from left to right and rests before it comes back.
    static func light(_ base: Color, _ glow: Color, _ time: TimeInterval?, order: Int = 0, period: Double = 2) -> LinearGradient {
        let middle = time.map { -0.5 + 2.4 * phase($0, period: period, order: order) } ?? -2
        return LinearGradient(colors: [base, glow, base], startPoint: UnitPoint(x: middle - 0.4, y: 0.5), endPoint: UnitPoint(x: middle + 0.4, y: 0.5))
    }
}

/// The mark of Veto, drawn again and again by a line of light.
package struct VetoLiveMark: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    private let size: CGFloat
    package init(_ size: CGFloat = 20) { self.size = size }

    package var body: some View {
        let color = VetoTrace.palette(scheme).focus.color, side = size * metrics.text
        VetoTicking { time in
            let stroke = StrokeStyle(lineWidth: max(1.6, side * 0.055), lineCap: .round, lineJoin: .round)
            let head = time.map { VetoWave.phase($0, period: 1.8) } ?? 1
            let breath = time.map { 0.5 + 0.5 * sin($0 * 2 * .pi / 1.8) } ?? 0.5
            ZStack {
                VetoMark().fill(color.opacity(0.16 + 0.2 * breath))
                VetoMark().stroke(color.opacity(0.3), style: stroke)
                if time != nil {
                    VetoMark().trim(from: max(0, head - 0.3), to: head).stroke(color, style: stroke)
                    if head < 0.3 { VetoMark().trim(from: 0.7 + head, to: 1).stroke(color, style: stroke) }
                } else {
                    VetoMark().stroke(color, style: stroke)
                }
            }
        }
        .frame(width: side, height: side).accessibilityHidden(true)
    }
}

/// Words that say what is happening now, with the light passing over them.
package struct VetoLiveText: View {
    @Environment(\.colorScheme) private var scheme
    private let text: String
    private let role: VetoTextRole
    private let id: String
    package init(_ text: String, role: VetoTextRole, id: String) {
        self.text = text
        self.role = role
        self.id = id
    }

    package var body: some View {
        let palette = VetoTrace.palette(scheme), loud = role == .phrase || role == .title
        VetoTicking { time in
            VetoText(text, role: role, id: id)
                .foregroundStyle(VetoWave.light(loud ? palette.ink.color : palette.quiet.color, loud ? palette.focus.color : palette.ink.color, time))
        }
    }
}

/// The small form: the mark and what is happening now, on one line.
package struct VetoBusy: View {
    private let text: String
    private let role: VetoTextRole
    private let id: String
    private let speed: VetoSpeedLabel?
    /// `speed` is for the lines where an AI writes.
    package init(_ text: String, role: VetoTextRole = .support, id: String, speed: VetoSpeedLabel? = nil) {
        self.text = text
        self.role = role
        self.id = id
        self.speed = speed
    }

    package var body: some View {
        HStack(spacing: role == .phrase ? 18 : 12) {
            VetoLiveMark(role == .phrase ? 44 : role == .title ? 28 : 22)
            VetoLiveText(text, role: role, id: id).fixedSize(horizontal: false, vertical: true)
            speed
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.updatesFrequently)
    }
}

/// The steps of a task that takes a while. Each one is real: it is done only when its result has arrived.
package struct VetoWaitSteps: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    @State private var started = Date()
    private let steps: [String]
    private let current: Int
    private var motion = VetoMotion()

    package init(_ steps: [String], current: Int) {
        self.steps = steps
        self.current = current
    }

    package var body: some View {
        TimelineView(.periodic(from: started, by: 1)) { tick in
            let seconds = Int(tick.date.timeIntervalSince(started))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { items(seconds, beside: true) }.fixedSize()
                VStack(alignment: .leading, spacing: 10) { items(seconds, beside: false) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(steps.indices.contains(current) ? L("Passo \(current + 1) de \(steps.count): \(steps[current])") : "")
    }

    @ViewBuilder private func items(_ seconds: Int, beside: Bool) -> some View {
        let palette = VetoTrace.palette(scheme)
        ForEach(steps.indices, id: \.self) { index in
            if beside && index > 0 {
                Capsule().fill(index <= current ? palette.focus.color : palette.rule.color).frame(width: 36, height: 2)
                    .animation(motion.animation, value: current)
            }
            HStack(spacing: 10) {
                dot(index)
                VetoText(steps[index], role: .item, id: "wait.step.\(index)")
                    .foregroundStyle(index == current ? palette.ink.color : palette.quiet.color)
            }
        }
        // A short wait needs no clock. A long one must show that it is alive. Its place at the end is kept from the start.
        VetoText("\(seconds) s", role: .item, id: "wait.seconds").monospacedDigit().foregroundStyle(palette.focus.color)
            .frame(minWidth: 64 * metrics.text, alignment: .leading).opacity(seconds >= 3 ? 1 : 0)
    }

    private func dot(_ index: Int) -> some View {
        let palette = VetoTrace.palette(scheme), side = 20 * metrics.text
        return ZStack {
            if index < current {
                Image(systemName: "checkmark").vetoIcon(15, weight: .bold).foregroundStyle(palette.focus.color).transition(.scale.combined(with: .opacity))
            } else if index == current {
                VetoTicking { time in
                    let wave = time.map { VetoWave.phase($0, period: 1.5) } ?? 0.5
                    ZStack {
                        Circle().strokeBorder(palette.focus.color.opacity(1 - wave), lineWidth: 2).scaleEffect(0.45 + 0.55 * wave)
                        Circle().fill(palette.focus.color).scaleEffect(0.45)
                    }
                }
            } else {
                Circle().strokeBorder(palette.bars.color, lineWidth: 1.5).scaleEffect(0.5)
            }
        }
        .frame(width: side, height: side).animation(motion.animation, value: current)
    }
}

/// One line of what will arrive.
package struct VetoGhost: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    private let width, height: CGFloat?
    private let order: Int
    private let radius: CGFloat
    package init(width: CGFloat? = nil, height: CGFloat? = 14, order: Int = 0, radius: CGFloat = MiniBoxTheme.Radius.small) {
        self.width = width
        self.height = height
        self.order = order
        self.radius = radius
    }

    package var body: some View {
        let palette = VetoTrace.palette(scheme)
        VetoTicking { time in
            RoundedRectangle(cornerRadius: radius)
                .fill(palette.rule.color)
                .overlay { RoundedRectangle(cornerRadius: radius).fill(VetoWave.light(.clear, palette.focus.color.opacity(0.5), time, order: order)) }
        }
        .frame(maxWidth: width.map { $0 * metrics.text } ?? .infinity)
        .frame(height: height.map { $0 * metrics.text }).accessibilityHidden(true)
    }
}

/// A paragraph of what will arrive. Its last line is short, as in real text.
package struct VetoGhostLines: View {
    private let count, order: Int
    private static let widths: [CGFloat] = [680, 620, 660, 560]
    package init(_ count: Int = 3, order: Int = 0) {
        self.count = count
        self.order = order
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(0..<count, id: \.self) { index in
                VetoGhost(width: index == count - 1 ? 340 : Self.widths[index % 4], order: order + index)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A drawing that is being made: its boxes and the lines between them.
package struct VetoGhostDrawing: View {
    package init() {}
    package var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { index in
                if index > 0 { VetoGhost(width: 48, height: 3, order: index * 2 - 1) }
                VetoGhost(width: 150, height: 64, order: index * 2, radius: VetoTrace.sheetRadius)
            }
        }
    }
}

/// What has just arrived rises softly into its place, one after another. It keeps its place in the layout from the start.
private struct VetoArrive: ViewModifier {
    @Environment(\.vetoWait) private var wait
    private var motion = VetoMotion()
    @State private var isNew: Bool
    private let order: Int
    private let step: Double

    init(order: Int, isNew: Bool, step: Double) {
        self.order = order
        self.step = step
        _isNew = State(initialValue: isNew)
    }

    func body(content: Content) -> some View {
        let hidden = isNew && wait == .live && motion.animation != nil
        content.opacity(hidden ? 0 : 1).offset(y: hidden ? 14 : 0)
            .onAppear {
                guard isNew else { return }
                withAnimation(motion.animation == nil ? nil : .smooth(duration: step * 6).delay(Double(min(order, 8)) * step)) { isNew = false }
            }
    }
}

package extension View {
    func vetoArrive(_ order: Int = 0, isNew: Bool = true, step: Double = 0.07) -> some View {
        modifier(VetoArrive(order: order, isNew: isNew, step: step))
    }
}
