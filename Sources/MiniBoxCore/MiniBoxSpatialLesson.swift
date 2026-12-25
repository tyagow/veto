import SwiftUI

/// Teaches ✌️ in the middle of the hand strip until the first time it works. It says what the camera sees now, so a
/// pose that is almost right does not look like a broken camera.
struct SpatialLesson: Equatable, Sendable {
    enum Step: Int, Equatable, Sendable {
        case hand, fingers, others, steady, lean, done

        var title: String {
            switch self {
            case .hand: L("Mostre a mão para a câmera")
            case .fingers: L("Levante dois dedos")
            case .others: L("Quase: feche os outros dedos")
            case .steady: L("Isso. Segure parado um instante")
            case .lean: L("Agora mova um pouco para o lado")
            case .done: L("Pronto. É assim que se anda")
            }
        }

        /// Which of the three marks are lit: the hand, the fingers, the move.
        var marks: Int {
            switch self {
            case .hand: 0
            case .fingers, .others, .steady: 1
            case .lean: 2
            case .done: 3
            }
        }
    }

    static let help = L("A fileira segue a ponta dos dedos. Um dedo de distância anda 1 item. Parou, parou.")
    /// A step must last this long before the words change, so that a doubtful frame does not make them flicker.
    static let calm = 0.3

    private(set) var step = Step.hand
    private var next = Step.hand
    private var since = 0.0

    static func seen(_ hand: SpatialHandSample?, _ phase: SpatialSteering.Phase) -> Step {
        switch phase {
        case .moving: return .done
        case .still, .held: return .lean
        case .off: break
        }
        guard let hand else { return .hand }
        if hand.twoFingers != nil { return .steady }
        return hand.raisedFingers != nil ? .others : .fingers
    }

    /// Returns true once: when the hand moved the choice for the first time.
    mutating func observe(_ hand: SpatialHandSample?, _ phase: SpatialSteering.Phase, at time: Double) -> Bool {
        guard step != .done else { return false }
        let seen = Self.seen(hand, phase)
        if seen != next { next = seen; since = time }
        guard seen != step, seen.rawValue >= Step.lean.rawValue || time - since >= Self.calm else { return false }
        step = seen
        return seen == .done
    }
}

struct SpatialLessonView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let step: SpatialLesson.Step
    let steering: SpatialSteering.Reading
    /// Tests draw one moment.
    var moment: Double?

    private typealias Orb = MiniBoxTheme.FloatingOrb
    private var scale: CGFloat { min(1.40, 1.0 + max(0, metrics.text - 1.0) * 0.88) }

    var body: some View {
        HStack(spacing: metrics.space(22)) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || moment != nil)) { context in
                let pose = pose(at: moment ?? context.date.timeIntervalSinceReferenceDate)
                Canvas { pen, size in Self.draw(pen, size, pose, tint: tint) }
            }
            .frame(width: 168 * scale, height: 128 * scale)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: metrics.space(8)) {
                Text(step.title)
                    .font(metrics.font(21, weight: .bold))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(SpatialLesson.help)
                    .font(metrics.font(13, weight: .medium))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: metrics.space(6)) {
                    ForEach(0..<3, id: \.self) { index in
                        Capsule()
                            .fill(index < step.marks ? tint : Orb.satelliteSurface)
                            .frame(width: 34 * scale, height: 6 * scale)
                    }
                }
                .accessibilityHidden(true)
            }
            .frame(width: 350 * scale, alignment: .leading)
        }
        .padding(.horizontal, metrics.space(16))
        .padding(.vertical, metrics.space(8))
        .accessibilityElement(children: .combine)
    }

    private var tint: Color { step == .done ? MiniBoxTheme.signalGreen : Orb.causticCyan }

    struct Pose: Equatable {
        /// 0 is a closed hand, 1 has the two fingers up.
        var rise = 1.0
        /// From -1 (left) to 1 (right).
        var lean = 0.0
    }

    /// The small hand shows the movement. When the camera already follows the person's hand, it moves with it.
    private func pose(at time: Double) -> Pose {
        if steering.phase != .off { return Pose(lean: steering.x) }
        return reduceMotion ? Pose(lean: 0.7) : Self.demonstration(at: time)
    }

    static let cycle = 5.0

    static func demonstration(at time: Double) -> Pose {
        let t = time.truncatingRemainder(dividingBy: cycle)
        func ease(_ from: Double, _ to: Double) -> Double {
            let p = max(0, min(1, (t - from) / (to - from)))
            return p * p * (3 - 2 * p)
        }
        return Pose(rise: ease(0.2, 0.6) - ease(4.6, 5), lean: ease(1.3, 1.8) - 2 * ease(2.5, 3.2) + ease(3.9, 4.3))
    }

    private static func draw(_ pen: GraphicsContext, _ size: CGSize, _ pose: Pose, tint: Color) {
        let unit = min(size.width / 168, size.height / 128)
        var pen = pen
        pen.scaleBy(x: unit, y: unit)
        // Where the hand can go. The side it moves to is lit.
        for side in [-1.0, 1.0] {
            let isLit = pose.lean * side > 0.3
            var arrow = Path()
            arrow.move(to: CGPoint(x: 84 + side * 62, y: 52))
            arrow.addLine(to: CGPoint(x: 84 + side * 74, y: 64))
            arrow.addLine(to: CGPoint(x: 84 + side * 62, y: 76))
            pen.stroke(arrow, with: .color(isLit ? tint : Orb.orbitTrack.opacity(0.55)), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
        }
        // A small move of the whole hand, with a little of the wrist in it.
        pen.translateBy(x: 84 + pose.lean * 18, y: 120)
        pen.rotate(by: .degrees(pose.lean * 5))
        pen.scaleBy(x: 0.88, y: 0.88)
        let skin = GraphicsContext.Shading.color(MiniBoxTheme.VetoGlass.primary), line = GraphicsContext.Shading.color(Orb.deckBottom)
        func finger(_ from: CGPoint, _ to: CGPoint, width: CGFloat) {
            var path = Path()
            path.move(to: from)
            path.addLine(to: to)
            pen.stroke(path, with: line, style: StrokeStyle(lineWidth: width + 4, lineCap: .round))
            pen.stroke(path, with: skin, style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        let rise = CGFloat(pose.rise)
        finger(CGPoint(x: -13, y: -44), CGPoint(x: -13 - 7 * rise, y: -52 - 46 * rise), width: 14)
        finger(CGPoint(x: 3, y: -46), CGPoint(x: 3 + 5 * rise, y: -54 - 50 * rise), width: 14)
        let palm = Path(CGRect(x: -6, y: -38, width: 14, height: 18))
        pen.fill(palm, with: skin)
        pen.stroke(palm, with: skin, style: StrokeStyle(lineWidth: 32, lineJoin: .round))
        finger(CGPoint(x: 10, y: -48), CGPoint(x: 10, y: -34), width: 11)
        finger(CGPoint(x: 21, y: -44), CGPoint(x: 21, y: -32), width: 10)
        finger(CGPoint(x: -18, y: -24), CGPoint(x: 5, y: -32), width: 12)
    }
}
