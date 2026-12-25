import SwiftUI

/// Gives its content the text of an answer at an even pace while an AI writes it. The second value is true while words still come.
package struct VetoWriting<Content: View>: View {
    /// It changes with each frame, and nothing else has to know.
    @MainActor private final class Hand {
        var pen: VetoPen?
        var last: TimeInterval?
        var isDone = false
    }
    @Environment(\.vetoWait) private var wait
    @Environment(\.vetoIsHidden) private var isHidden
    @State private var hand = Hand()
    /// The last words still come out after the model stops.
    @State private var isFinishing = false
    private var motion = VetoMotion()
    private let text: String
    private let isWriting: Bool
    private let content: (String, Bool) -> Content

    package init(_ text: String, isWriting: Bool, @ViewBuilder content: @escaping (String, Bool) -> Content) {
        self.text = text
        self.isWriting = isWriting
        self.content = content
    }

    package var body: some View {
        Group {
            if wait != .live || motion.animation == nil || !(isWriting || isFinishing) {
                content(text, false)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: isHidden)) { tick in
                    content(write(at: tick.date.timeIntervalSinceReferenceDate), true)
                }
            }
        }
        .onChange(of: isWriting, initial: true) { old, new in
            if new { isFinishing = true } else if old { hand.isDone = false }
        }
        .task(id: isWriting) {
            guard !isWriting, isFinishing else { return }
            for _ in 0..<40 where !hand.isDone { try? await Task.sleep(for: .milliseconds(50)) }
            guard !Task.isCancelled else { return }
            isFinishing = false
            hand.pen = nil
        }
    }

    private func write(at time: TimeInterval) -> String {
        // An answer that was already on its way when the window opened is shown up to here, not written again.
        var pen = hand.pen ?? VetoPen(at: text.count > 400 ? text.count : 0)
        let shown = pen.write(text, by: hand.last.map { min(max(time - $0, 0), 0.25) } ?? 1.0 / 30)
        hand.pen = pen
        hand.last = time
        hand.isDone = pen.isDone(text)
        return shown
    }
}

/// How fast the AI writes, small and quiet. Without a value it shows what is being written now, and nothing when it stops.
package struct VetoSpeedLabel: View {
    @Environment(\.colorScheme) private var scheme
    private let speed: MiniBoxTokenSpeed?
    private let isOwn: Bool
    package init() { speed = nil; isOwn = false }
    package init(_ speed: MiniBoxTokenSpeed?) { self.speed = speed; isOwn = true }

    package var body: some View {
        if let speed = isOwn ? speed : MiniBoxTokenPulse.shared.now {
            VetoText(speed.label, role: .label, id: "speed").monospacedDigit().lineLimit(1).fixedSize()
                .foregroundStyle(VetoTrace.palette(scheme).quiet.color)
                .miniBoxTooltip(speed.isMeasured ? L("Velocidade da IA, medida pelo servidor") : L("Velocidade da IA, estimada pelo texto que chega"))
                .transition(.opacity)
        }
    }
}
