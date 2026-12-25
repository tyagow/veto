import AppKit
import MiniBoxSharedCore
import Observation
import SwiftUI

private typealias Calm = MiniBoxTheme.Calm
private typealias Obsidian = MiniBoxTheme.Obsidian

// MARK: - Spatial Orbit Observable Model (60–120fps Damped Springs)

public enum SpatialDockLayer: String, CaseIterable, Equatable, Sendable {
    case veto
    case mac
}

@MainActor @Observable
public final class MiniBoxSpatialOrbitModel {
    public struct TileMotion: Equatable, Sendable {
        public var scale: CGFloat = 0.72
        public var scaleVelocity: CGFloat = 0
        public var magneticOffset: CGSize = .zero
        public var offsetVelocity: CGSize = .zero
        public var glow: CGFloat = 0
        public var glowVelocity: CGFloat = 0

        public init() {}
    }

    public var actions: [MiniBoxCenterAction] = []
    public var vetoActions: [MiniBoxCenterAction] = []
    public var macActions: [MiniBoxCenterAction] = []
    public var activeLayer: SpatialDockLayer = .veto {
        didSet {
            guard activeLayer != oldValue else { return }
            applyActiveLayerActions()
        }
    }
    public var launcherMode: SpatialLauncherMode = .handSwipeMenu
    public var handSwipeSensitivity: Double = 0.50
    public var focusedIndex: Int?
    public var confirmedIndex: Int?
    public var pointerVector: CGPoint = .zero
    public var smoothedVector: CGPoint = .zero
    public var dwellProgress: Double = 0
    public var swipeProgress: Double = 0
    public var displayedSwipeProgress: Double = 0
    public var handRailPosition: Double = 0.5
    public var displayedRailPosition: Double = 0.5
    public var pinchAperture: Double = 1.0
    public var handNormalizedX: Double = 0.5
    public var lastSwipeDirection: Int = 0
    public var swipeFlashUntil: Double = 0
    public var carouselOffset: Double = 0
    public var confirmFlashProgress: Double = 0
    public var openProgress: Double = 0
    public var modality: SpatialModality = .none
    public var hasPupils: Bool = false
    public var cameraStatus: SpatialCameraStatus = .idle
    public var isHoldMode: Bool = true
    public var isCalibratingNeutral: Bool = false
    public var recenteredFlashUntil: Double = 0
    public var isPinched: Bool = false
    public var handDetected: Bool = false
    public var isPinchArmed: Bool = false
    public var pinchProgress: Double = 0
    public var pinchTargetLocked: Bool = false
    public var dismissProgress: Double = 0
    public var steering = SpatialSteering.Reading()
    /// Nil when ✌️ already worked once. It stays until the strip closes, so that nothing on it changes place.
    var lesson: SpatialLesson?
    /// Place of the light behind the chosen item, in items. It slides; the names never move.
    public var lightPosition: Double = 0
    /// The light goes with the hand before the choice moves, so that the hand feels the answer at once.
    @ObservationIgnored var leanSign = 1.0
    /// The room on the monitor. On a narrow one with large text, the items get closer, so that none is cut.
    @ObservationIgnored var availableWidth = CGFloat.infinity
    static let largestLean = 0.32
    var lightLean: Double {
        guard steering.phase == .still || steering.phase == .moving else { return 0 }
        return max(-1, min(1, steering.x * leanSign)) * Self.largestLean
    }
    public var activeGestureLabel: String? = nil
    public var lastActionFlashID: String? = nil
    public var confidence: Float = 0
    public var hotkeyLabel: String = "⌥⇧G"
    public var isOpen: Bool = false
    public var tileMotions: [TileMotion] = []

    @ObservationIgnored public var onPick: (Int) -> Void = { _ in }
    @ObservationIgnored public var onDismiss: () -> Void = {}
    @ObservationIgnored public var onAdjustSensitivity: (Double) -> Void = { _ in }
    @ObservationIgnored public var onHoverIndex: (Int) -> Void = { _ in }
    @ObservationIgnored public var onStepSelection: (Int) -> Void = { _ in }
    @ObservationIgnored public var onToggleLayer: (@MainActor () -> Void)? = nil

    public init() {}

    public func prepare(
        actions: [MiniBoxCenterAction],
        macActions: [MiniBoxCenterAction] = [],
        initialLayer: SpatialDockLayer = .veto,
        isHoldMode: Bool,
        hotkeyLabel: String,
        launcherMode: SpatialLauncherMode = .handSwipeMenu,
        handSwipeSensitivity: Double = 0.50
    ) {
        self.vetoActions = actions
        self.macActions = macActions
        let targetLayer: SpatialDockLayer = (initialLayer == .mac && !macActions.isEmpty) ? .mac : .veto
        let initialList = targetLayer == .mac ? macActions : actions
        self.actions = initialList
        self.activeLayer = targetLayer
        self.launcherMode = launcherMode
        self.handSwipeSensitivity = handSwipeSensitivity
        let startSlot = (launcherMode == .handSwipeMenu && !initialList.isEmpty) ? (initialList.count / 2) : 0
        let startRail = initialList.count > 1 ? Double(startSlot) / Double(initialList.count - 1) : 0.5
        self.focusedIndex = (launcherMode == .handSwipeMenu && !initialList.isEmpty) ? startSlot : nil
        self.confirmedIndex = nil
        self.pointerVector = .zero
        self.smoothedVector = .zero
        self.dwellProgress = 0
        self.swipeProgress = 0
        self.displayedSwipeProgress = 0
        self.handRailPosition = startRail
        self.displayedRailPosition = startRail
        self.pinchAperture = 1.0
        self.handNormalizedX = 0.5
        self.lastSwipeDirection = 0
        self.swipeFlashUntil = 0
        self.carouselOffset = 0
        self.confirmFlashProgress = 0
        self.openProgress = 0.01
        self.modality = .none
        self.hasPupils = false
        self.isHoldMode = isHoldMode
        self.isCalibratingNeutral = (launcherMode == .gazeOrbit)
        self.recenteredFlashUntil = 0
        self.isPinched = false
        self.handDetected = false
        self.isPinchArmed = false
        self.pinchProgress = 0
        self.pinchTargetLocked = false
        self.dismissProgress = 0
        self.steering = SpatialSteering.Reading()
        self.lightPosition = Double(startSlot)
        self.activeGestureLabel = nil
        self.lastActionFlashID = nil
        self.confidence = 0
        self.hotkeyLabel = hotkeyLabel
        self.isOpen = true
        self.tileMotions = Array(repeating: TileMotion(), count: initialList.count)
    }

    private func applyActiveLayerActions() {
        let target = activeLayer == .mac ? macActions : vetoActions
        guard !target.isEmpty else { return }
        actions = target
        let startSlot = (launcherMode == .handSwipeMenu && !target.isEmpty) ? (target.count / 2) : 0
        let resolvedFocus: Int?
        if launcherMode == .handSwipeMenu {
            resolvedFocus = target.isEmpty ? nil : startSlot
        } else {
            resolvedFocus = focusedIndex.map { max(0, min(target.count - 1, $0)) }
        }
        focusedIndex = resolvedFocus
        confirmedIndex = nil
        lastActionFlashID = nil
        confirmFlashProgress = 0
        if let resolvedFocus, target.count > 1 {
            let rail = Double(resolvedFocus) / Double(target.count - 1)
            handRailPosition = rail
            displayedRailPosition = rail
        } else {
            handRailPosition = 0.5
            displayedRailPosition = 0.5
        }
        lightPosition = Double(resolvedFocus ?? 0)
        tileMotions = Array(repeating: TileMotion(), count: target.count)
    }

    /// Advances critically-damped orbital tile & circular carousel springs at display link cadence (up to 120Hz).
    public func stepPhysics(dt rawDt: Double, reduceMotion: Bool) {
        let dt = CGFloat(max(1.0 / 240.0, min(1.0 / 20.0, rawDt)))
        let count = max(1, actions.count)
        let targetFocus = Double(focusedIndex ?? 0)
        if reduceMotion {
            carouselOffset = targetFocus
            lightPosition = targetFocus + lightLean
            displayedSwipeProgress = swipeProgress
            displayedRailPosition = handRailPosition
            openProgress = isOpen ? 1 : 0
            smoothedVector = pointerVector
            if tileMotions.count != actions.count {
                tileMotions = Array(repeating: TileMotion(), count: actions.count)
            }
            for idx in actions.indices {
                let isFocused = (focusedIndex == idx)
                let hasFocus = (focusedIndex != nil)
                var m = TileMotion()
                m.scale = isFocused ? 1.07 : (hasFocus ? 0.96 : 1.0)
                m.glow = isFocused ? 1.0 : 0
                m.magneticOffset = .zero
                tileMotions[idx] = m
            }
            return
        }

        let openGoal: Double = isOpen ? 1.0 : 0.0
        openProgress += (openGoal - openProgress) * min(1.0, Double(dt) * 18.0)

        // Quick enough for 6 items per second, without a jump.
        let lightGoal = targetFocus + lightLean
        lightPosition += (lightGoal - lightPosition) * min(1.0, Double(dt) * 34.0)
        if abs(lightGoal - lightPosition) < 0.002 { lightPosition = lightGoal }

        let n = Double(count)
        var delta = (targetFocus - carouselOffset).truncatingRemainder(dividingBy: n)
        if delta > n * 0.5 { delta -= n }
        if delta < -n * 0.5 { delta += n }
        if abs(delta) < 0.002 {
            carouselOffset = targetFocus
        } else {
            var updated = (carouselOffset + delta * min(1.0, Double(dt) * 16.0)).truncatingRemainder(dividingBy: n)
            if updated < 0 { updated += n }
            carouselOffset = updated
        }

        displayedSwipeProgress += (swipeProgress - displayedSwipeProgress) * min(1.0, Double(dt) * 24.0)
        displayedRailPosition += (handRailPosition - displayedRailPosition) * min(1.0, Double(dt) * 26.0)

        let vecBlend = min(CGFloat(1.0), dt * 20.0)
        smoothedVector = CGPoint(
            x: smoothedVector.x + (pointerVector.x - smoothedVector.x) * vecBlend,
            y: smoothedVector.y + (pointerVector.y - smoothedVector.y) * vecBlend
        )

        if confirmedIndex != nil || lastActionFlashID != nil {
            confirmFlashProgress = min(1.0, confirmFlashProgress + Double(dt) * 8.5)
        } else {
            confirmFlashProgress = 0
        }

        if tileMotions.count != actions.count {
            tileMotions = Array(repeating: TileMotion(), count: actions.count)
        }

        let omega: CGFloat = 22.0
        let zeta: CGFloat = 0.84
        let hasFocus = (focusedIndex != nil)

        for idx in actions.indices {
            let isFocused = (focusedIndex == idx)
            let isConfirmed = (confirmedIndex == idx) || (lastActionFlashID == actions[idx].id)
            let pinchCompress = isFocused && !isConfirmed && pinchProgress > 0.15
                ? CGFloat(min(1.0, pinchProgress)) * 0.06
                : 0
            let targetScale: CGFloat = isConfirmed ? 1.16 : (isFocused ? (1.09 - pinchCompress) : (hasFocus ? 0.95 : 1.0))
            let targetGlow: CGFloat = isConfirmed || isFocused ? 1.0 : 0.0
            let magFactor: CGFloat = isFocused ? 5.5 : 0.0
            let targetOffset = CGSize(
                width: max(-7, min(7, smoothedVector.x * magFactor)),
                height: max(-7, min(7, -smoothedVector.y * magFactor))
            )

            var m = tileMotions[idx]
            let aScale = omega * omega * (targetScale - m.scale) - 2.0 * zeta * omega * m.scaleVelocity
            m.scaleVelocity += aScale * dt
            m.scale += m.scaleVelocity * dt

            let aGlow = omega * omega * (targetGlow - m.glow) - 2.0 * zeta * omega * m.glowVelocity
            m.glowVelocity += aGlow * dt
            m.glow = max(0, min(1.2, m.glow + m.glowVelocity * dt))

            let aOffX = omega * omega * (targetOffset.width - m.magneticOffset.width) - 2.0 * zeta * omega * m.offsetVelocity.width
            let aOffY = omega * omega * (targetOffset.height - m.magneticOffset.height) - 2.0 * zeta * omega * m.offsetVelocity.height
            m.offsetVelocity.width += aOffX * dt
            m.offsetVelocity.height += aOffY * dt
            m.magneticOffset.width += m.offsetVelocity.width * dt
            m.magneticOffset.height += m.offsetVelocity.height * dt

            tileMotions[idx] = m
        }
    }
}

// MARK: - Apple-Vision-Pro-Tier Radial Spatial Orbit View

public struct MiniBoxSpatialOrbitView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public let model: MiniBoxSpatialOrbitModel

    public init(model: MiniBoxSpatialOrbitModel) {
        self.model = model
    }

    private var scaleFactor: CGFloat {
        min(1.36, 1.0 + max(0, metrics.text - 1.0) * 0.72)
    }

    private var canvasSide: CGFloat { 564 * scaleFactor }
    private var orbitRadius: CGFloat { 184 * scaleFactor }
    private var hubDiameter: CGFloat { 148 * scaleFactor }
    private var orbSide: CGFloat { 52 * scaleFactor }

    public var body: some View {
        let center = CGPoint(x: canvasSide / 2, y: canvasSide / 2)
        let focusedAction: MiniBoxCenterAction? = model.focusedIndex.flatMap {
            model.actions.indices.contains($0) ? model.actions[$0] : nil
        }
        let activeAccent: Color = focusedAction?.color ?? Calm.accentInk.color
        let vecMag = min(1.0, hypot(model.smoothedVector.x, model.smoothedVector.y))
        let beamAngleRadians = atan2(model.smoothedVector.x, model.smoothedVector.y)

        VStack(spacing: metrics.space(12)) {
            if !model.macActions.isEmpty || model.dismissProgress > 0.02 {
                HStack(spacing: metrics.space(10)) {
                    if !model.macActions.isEmpty {
                        orbitLayerPills
                    }
                    if model.dismissProgress > 0.02 {
                        orbitGestureChargePill
                    }
                }
            }

            ZStack {
                // 1. Translucent obsidian optical field + sector dividers
                orbitBackdrop(
                    center: center,
                    activeAccent: activeAccent,
                    beamAngleRadians: beamAngleRadians,
                    vectorMagnitude: vecMag
                )

                // 2. Optical beam + luminous reticle connection stopping cleanly at the focused orb rim
                if let focused = model.focusedIndex, model.actions.indices.contains(focused) {
                    let targetCenter = slotPoint(index: focused, count: model.actions.count, center: center)
                    let dx = targetCenter.x - center.x
                    let dy = targetCenter.y - center.y
                    let dist = max(1, hypot(dx, dy))
                    let stopInset = orbSide * 0.5 + 8 * scaleFactor
                    let rimTarget = CGPoint(
                        x: targetCenter.x - (dx / dist) * stopInset,
                        y: targetCenter.y - (dy / dist) * stopInset
                    )
                    opticalBeam(
                        from: reticlePosition(center: center),
                        to: rimTarget,
                        color: activeAccent
                    )
                }

                // 3. Central Dead-Zone Optical Hub
                centerHub(center: center, focusedAction: focusedAction, accent: activeAccent)

                // 4. Radial Orbital Tiles with Specular Rims, 3D Tilt & Dwell Ring
                ForEach(Array(model.actions.enumerated()), id: \.element.id) { index, action in
                    let point = slotPoint(index: index, count: model.actions.count, center: center)
                    orbitalTile(action, index: index, center: center)
                        .position(point)
                        .zIndex(model.focusedIndex == index || model.confirmedIndex == index ? 4 : 1)
                }
            }
            .frame(width: canvasSide, height: canvasSide)
            .scaleEffect(reduceMotion ? 1.0 : (0.90 + 0.10 * model.openProgress))
            .opacity(max(0.05, model.openProgress))

            // 5. Discreet bottom sensor confidence + mode micro-pill
            sensorFooterPill
        }
        .padding(metrics.space(14))
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Backdrop & Specular Optical Sweep

    private func orbitBackdrop(
        center: CGPoint,
        activeAccent: Color,
        beamAngleRadians: Double,
        vectorMagnitude: Double
    ) -> some View {
        let fieldDiameter = orbitRadius * 2 + 154 * scaleFactor
        let count = max(1, model.actions.count)
        let angleDeg = beamAngleRadians * 180.0 / Double.pi - 90.0

        return ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Calm.canvas.color.opacity(0.92),
                            Obsidian.elevated.opacity(0.86),
                            Calm.canvas.color.opacity(0.82),
                        ],
                        center: .center,
                        startRadius: hubDiameter * 0.25,
                        endRadius: fieldDiameter * 0.52
                    )
                )
                .frame(width: fieldDiameter, height: fieldDiameter)
                .overlay(
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.24), Calm.hairline.color.opacity(0.75), .white.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.0
                    )
                )
                .shadow(color: .black.opacity(0.55), radius: 22 * scaleFactor, y: 8 * scaleFactor)

            if vectorMagnitude > 0.12 {
                Circle()
                    .trim(from: 0, to: 1)
                    .stroke(
                        AngularGradient(
                            gradient: Gradient(stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: activeAccent.opacity(0.0), location: 0.40),
                                .init(color: activeAccent.opacity(0.38 * vectorMagnitude), location: 0.50),
                                .init(color: activeAccent.opacity(0.0), location: 0.60),
                                .init(color: .clear, location: 1.0),
                            ]),
                            center: .center,
                            angle: .degrees(angleDeg + 180.0)
                        ),
                        lineWidth: 3.0 * scaleFactor
                    )
                    .frame(width: fieldDiameter - 4 * scaleFactor, height: fieldDiameter - 4 * scaleFactor)
                    .blur(radius: 1.5 * scaleFactor)
            }

            // Concentric guide rings & subtle sector ticks
            Circle()
                .strokeBorder(Calm.hairline.color.opacity(0.45), style: StrokeStyle(lineWidth: 0.85, dash: [3, 5]))
                .frame(width: orbitRadius * 2, height: orbitRadius * 2)

            Circle()
                .strokeBorder(
                    Calm.hairline.color.opacity(model.focusedIndex == nil ? 0.65 : 0.35),
                    lineWidth: 1.0
                )
                .frame(width: hubDiameter, height: hubDiameter)

            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let innerR = hubDiameter * 0.54
                let outerR = orbitRadius - 38 * scaleFactor
                let sectorStep = (2.0 * Double.pi) / Double(count)
                for idx in 0..<count {
                    let boundaryAngle = Double(idx) * sectorStep + sectorStep * 0.5
                    let dx = sin(boundaryAngle)
                    let dy = -cos(boundaryAngle)
                    var path = Path()
                    path.move(to: CGPoint(x: c.x + CGFloat(dx) * innerR, y: c.y + CGFloat(dy) * innerR))
                    path.addLine(to: CGPoint(x: c.x + CGFloat(dx) * outerR, y: c.y + CGFloat(dy) * outerR))
                    ctx.stroke(path, with: .color(Calm.hairline.color.opacity(0.32)), lineWidth: 0.75)
                }
            }
            .frame(width: fieldDiameter, height: fieldDiameter)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func opticalBeam(from start: CGPoint, to end: CGPoint, color: Color) -> some View {
        let mid = CGPoint(x: (start.x + end.x) * 0.5, y: (start.y + end.y) * 0.5)
        let path = Path { p in
            p.move(to: start)
            p.addQuadCurve(to: end, control: mid)
        }
        return ZStack {
            path
                .stroke(color.opacity(0.28), style: StrokeStyle(lineWidth: 6 * scaleFactor, lineCap: .round))
                .blur(radius: 3.5 * scaleFactor)
            path
                .stroke(
                    LinearGradient(colors: [color.opacity(0.35), color.opacity(0.88), .white.opacity(0.92)], startPoint: .leading, endPoint: .trailing),
                    style: StrokeStyle(lineWidth: 1.8 * scaleFactor, lineCap: .round)
                )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Center Dead-Zone Optical Hub

    private func centerHub(center: CGPoint, focusedAction: MiniBoxCenterAction?, accent: Color) -> some View {
        let reticle = reticlePosition(center: center)
        let reticleMag = hypot(model.smoothedVector.x, model.smoothedVector.y)
        let showReticle = model.focusedIndex != nil || reticleMag >= 0.18
        let showHubDirectionGlow = model.modality != .none && !showReticle
        let retTint: Color = model.modality == .hand
            ? (model.isPinched ? .white : MiniBoxTheme.signalGreen)
            : Calm.accentInk.color

        return ZStack {
            if showHubDirectionGlow {
                Circle()
                    .strokeBorder(retTint.opacity(0.32), lineWidth: 1.5 * scaleFactor)
                    .frame(width: hubDiameter, height: hubDiameter)
                    .position(center)
            }
            if showReticle {
                Circle()
                    .fill(retTint.opacity(0.26))
                    .frame(width: 22 * scaleFactor, height: 22 * scaleFactor)
                    .blur(radius: 3.5 * scaleFactor)
                    .position(reticle)

                Circle()
                    .fill(retTint)
                    .frame(width: (model.isPinched ? 9.5 : 7.5) * scaleFactor, height: (model.isPinched ? 9.5 : 7.5) * scaleFactor)
                    .overlay(Circle().strokeBorder(.white.opacity(0.88), lineWidth: 0.9))
                    .position(reticle)
            }

            VStack(spacing: metrics.space(3)) {
                if CACurrentMediaTime() < model.recenteredFlashUntil && focusedAction == nil {
                    Text(L("Centro zerado"))
                        .font(metrics.font(12, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.signalGreen)
                        .lineLimit(1)
                } else if model.isCalibratingNeutral {
                    ProgressView().controlSize(.mini)
                    Text(L("Centralizando…"))
                        .font(metrics.font(12, weight: .medium))
                        .foregroundStyle(Calm.secondary.color)
                        .lineLimit(1)
                } else if let action = focusedAction {
                    let cue = centerConfirmCue(for: action, accent: accent)
                    Text(action.title)
                        .font(metrics.font(13.5, weight: .semibold))
                        .foregroundStyle(Calm.primary.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    HStack(spacing: metrics.space(4)) {
                        if cue.showPinchIcon {
                            Image(systemName: "hand.pinch.fill")
                                .font(metrics.iconFont(10.5, weight: .semibold))
                        }
                        Text(cue.label)
                            .font(metrics.font(11, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                    .foregroundStyle(cue.tint)
                    .padding(.horizontal, metrics.space(8))
                    .padding(.vertical, metrics.space(2))
                    .background(cue.tint.opacity(0.14), in: Capsule())
                } else if model.modality == .gaze {
                    Text(model.isPinchArmed ? L("Olhe uma opção") : L("Olhe para destacar"))
                        .font(metrics.font(12, weight: .medium))
                        .foregroundStyle(Calm.secondary.color)
                        .lineLimit(1)
                    Text(L("Pinça confirma · Espaço zera"))
                        .font(metrics.font(10.5))
                        .foregroundStyle(Calm.tertiary.color)
                        .lineLimit(1)
                } else if model.modality == .hand {
                    Text(L("Mão ativa"))
                        .font(metrics.font(12, weight: .medium))
                        .foregroundStyle(Calm.secondary.color)
                        .lineLimit(1)
                    Text(L("Mova e faça pinça"))
                        .font(metrics.font(10.5))
                        .foregroundStyle(Calm.tertiary.color)
                        .lineLimit(1)
                } else if model.cameraStatus.isUsable || model.cameraStatus == .idle {
                    Text(L("Procurando rosto…"))
                        .font(metrics.font(12, weight: .medium))
                        .foregroundStyle(Calm.secondary.color)
                        .lineLimit(1)
                    Text(L("Olhe para a câmera"))
                        .font(metrics.font(10.5))
                        .foregroundStyle(Calm.tertiary.color)
                        .lineLimit(1)
                } else {
                    Text(L("Use o mouse"))
                        .font(metrics.font(12, weight: .medium))
                        .foregroundStyle(Calm.secondary.color)
                        .lineLimit(1)
                    Text(L("ou teclado"))
                        .font(metrics.font(11))
                        .foregroundStyle(Calm.tertiary.color)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: hubDiameter * 0.86)
            .multilineTextAlignment(.center)
        }
        .frame(width: canvasSide, height: canvasSide)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func centerConfirmCue(for _: MiniBoxCenterAction, accent: Color) -> (label: String, tint: Color, showPinchIcon: Bool) {
        if model.confirmedIndex != nil { return (L("Abrindo…"), accent, false) }
        if model.dismissProgress > 0.05 { return (L("Fechando…"), MiniBoxTheme.signalAmber, false) }
        if !model.cameraStatus.isUsable { return (L("Clique ou ↩"), accent, false) }
        if model.pinchProgress >= 0.20 { return (L("Confirmando…"), MiniBoxTheme.signalGreen, true) }
        if model.isPinchArmed { return (L("Faça pinça"), MiniBoxTheme.signalGreen, true) }
        if model.handDetected { return (L("Abra e pince"), Calm.warning.color, true) }
        if model.modality == .hand { return (L("Pinça p/ abrir"), MiniBoxTheme.signalGreen, true) }
        if model.isHoldMode { return (L("Solte \(model.hotkeyLabel)"), accent, false) }
        if model.dwellProgress > 0.05 { return (L("Fixando…"), accent, false) }
        return (L("Pinça p/ abrir"), accent, true)
    }

    // MARK: - Orbital Node Tile

    private func orbitalTile(_ action: MiniBoxCenterAction, index: Int, center: CGPoint) -> some View {
        let motion = model.tileMotions.indices.contains(index) ? model.tileMotions[index] : MiniBoxSpatialOrbitModel.TileMotion()
        let isFocused = (model.focusedIndex == index)
        let isConfirmed = (model.confirmedIndex == index)
        let orbSide = self.orbSide
        let ringSide: CGFloat = orbSide + 12 * scaleFactor

        let nx = Double(model.smoothedVector.x)
        let ny = Double(model.smoothedVector.y)
        let tiltDeg = (!reduceMotion && isFocused) ? min(10.0, hypot(nx, ny) * 8.0) : 0.0

        return Button {
            model.onPick(index)
        } label: {
            // Keep the orb's geometric center aligned with `slotPoint` while floating the pill caption below it.
            ZStack {
                if isConfirmed && !reduceMotion {
                    Circle()
                        .stroke(action.color.opacity(max(0, 1.0 - model.confirmFlashProgress)), lineWidth: 2.5 * scaleFactor)
                        .frame(width: ringSide, height: ringSide)
                        .scaleEffect(1.0 + model.confirmFlashProgress * 0.65)
                }

                if isFocused && (model.pinchProgress > 0.04 || model.dwellProgress > 0.02 || isConfirmed) {
                    let pinchRingActive = model.pinchProgress > 0.04
                    let ringProgress = isConfirmed ? 1.0 : min(1.0, pinchRingActive ? model.pinchProgress : model.dwellProgress)
                    let ringColor = pinchRingActive ? MiniBoxTheme.signalGreen : action.color
                    Circle()
                        .stroke(ringColor.opacity(0.24), lineWidth: 2.5 * scaleFactor)
                        .frame(width: ringSide, height: ringSide)
                    Circle()
                        .trim(from: 0, to: ringProgress)
                        .stroke(
                            LinearGradient(
                                colors: [.white, ringColor],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            style: StrokeStyle(lineWidth: 2.8 * scaleFactor, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: ringSide, height: ringSide)
                        .shadow(color: ringColor.opacity(0.75), radius: 5 * scaleFactor)
                }

                Circle()
                    .fill(isFocused || isConfirmed ? action.color : Calm.surface.color)
                    .frame(width: orbSide, height: orbSide)
                    .overlay(
                        Circle().strokeBorder(
                            LinearGradient(
                                colors: isFocused || isConfirmed
                                    ? [.white.opacity(0.92), action.color]
                                    : [.white.opacity(0.22), action.color.opacity(0.35)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: (isFocused ? 1.6 : 1.0) * scaleFactor
                        )
                    )
                    .shadow(
                        color: isFocused ? action.color.opacity(0.55) : .black.opacity(0.35),
                        radius: (isFocused ? 14 : 6) * scaleFactor,
                        y: (isFocused ? 0 : 2) * scaleFactor
                    )

                Image(systemName: action.symbol)
                    .font(metrics.iconFont(18, weight: .semibold))
                    .foregroundStyle(isFocused || isConfirmed ? Obsidian.darkInk : action.color)
            }
            .frame(width: orbSide, height: orbSide)
            .overlay(alignment: .topTrailing) {
                if action.badge > 0 {
                    Text(action.badge > 99 ? "99+" : "\(action.badge)")
                        .font(metrics.font(10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Obsidian.darkInk)
                        .padding(.horizontal, metrics.space(5))
                        .frame(minWidth: 18 * scaleFactor, minHeight: 18 * scaleFactor)
                        .background(isFocused ? Color.white : action.color, in: Capsule())
                        .offset(x: 4 * scaleFactor, y: -3 * scaleFactor)
                }
            }
            .overlay(alignment: .top) {
                Text(action.title)
                    .font(metrics.font(isFocused ? 12.5 : 11.5, weight: isFocused ? .semibold : .medium))
                    .foregroundStyle(isFocused ? Calm.primary.color : Calm.secondary.color)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, metrics.space(8))
                    .padding(.vertical, metrics.space(2.5))
                    .background(
                        isFocused ? Calm.raised.color : Calm.canvas.color.opacity(0.92),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            isFocused ? action.color.opacity(0.65) : Calm.hairline.color.opacity(0.85),
                            lineWidth: 0.75
                        )
                    )
                    .offset(y: orbSide + metrics.space(5))
            }
            .scaleEffect(motion.scale)
            .opacity(model.focusedIndex != nil && !isFocused && !isConfirmed ? 0.80 : 1.0)
            .offset(motion.magneticOffset)
            .rotation3DEffect(
                .degrees(tiltDeg),
                axis: (x: -ny, y: nx, z: 0),
                perspective: 0.55
            )
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: isFocused)
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(
            name: action.title,
            shortcut: action.key == "\0" ? nil : String(action.key).uppercased()
        )
        .accessibilityHint(action.detail)
    }

    // MARK: - Orbit Layer Pills & Gesture Charge Pill

    private var orbitLayerPills: some View {
        HStack(spacing: metrics.space(4)) {
            orbitLayerButton(title: MiniBoxHost.name, layer: .veto, activeTint: FloatingOrb.causticCyan)
            orbitLayerButton(title: "Mac", layer: .mac, activeTint: MiniBoxTheme.signalGreen)
        }
        .padding(metrics.space(3))
        .background(Calm.canvas.color.opacity(0.92), in: Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(Calm.hairline.color, lineWidth: 0.75))
    }

    private func orbitLayerButton(title: String, layer: SpatialDockLayer, activeTint: Color) -> some View {
        let isSelected = (model.activeLayer == layer)
        return Button {
            if model.activeLayer != layer {
                model.onToggleLayer?()
            }
        } label: {
            Text(title)
                .font(metrics.font(11, weight: isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? Obsidian.darkInk : Calm.secondary.color)
                .padding(.horizontal, metrics.space(10))
                .padding(.vertical, metrics.space(4))
                .background(isSelected ? activeTint : Color.clear, in: Capsule(style: .circular))
                .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: model.activeLayer)
        .accessibilityLabel(L("Camada \(title)"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var orbitGestureChargePill: some View {
        let progress = max(0.0, min(1.0, model.dismissProgress))
        let tint = MiniBoxTheme.signalAmber
        let label = model.activeGestureLabel ?? L("Fechando…")

        return HStack(spacing: metrics.space(8)) {
            Text(label)
                .font(metrics.font(11, weight: .semibold))
                .foregroundStyle(tint)
                .lineLimit(1)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .circular)
                        .fill(Calm.surface.color)
                    Capsule(style: .circular)
                        .fill(tint)
                        .frame(width: max(4, geo.size.width * CGFloat(progress)))
                }
            }
            .frame(width: 72 * scaleFactor, height: 5 * scaleFactor)
        }
        .padding(.horizontal, metrics.space(10))
        .padding(.vertical, metrics.space(5))
        .background(Calm.canvas.color.opacity(0.92), in: Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(tint.opacity(0.45), lineWidth: 0.75))
    }

    // MARK: - Discreet Sensor Status Footer Pill

    private var sensorFooterPill: some View {
        let sensorText: String
        let dotColor: Color
        if let fallback = model.cameraStatus.fallbackHintPTBR {
            sensorText = fallback
            dotColor = Calm.warning.color
        } else if model.dismissProgress > 0.05 {
            sensorText = L("Fechando… (\(Int((model.dismissProgress * 100).rounded()))%)")
            dotColor = MiniBoxTheme.signalAmber
        } else {
            if model.pinchProgress >= 0.20 {
                sensorText = L("Pinça confirmando… (\(Int((model.pinchProgress * 100).rounded()))%)")
                dotColor = MiniBoxTheme.signalGreen
            } else if model.isPinchArmed {
                sensorText = L("Mão pronta · Faça pinça para abrir")
                dotColor = MiniBoxTheme.signalGreen
            } else if model.handDetected {
                sensorText = L("Abra um pouco os dedos e faça pinça")
                dotColor = Calm.warning.color
            } else {
                switch model.modality {
                case .hand:
                    sensorText = model.isPinched ? L("Mão · Pinça confirmada") : L("Mão · Pinça para abrir")
                    dotColor = MiniBoxTheme.signalGreen
                case .gaze:
                    let modePrefix = model.hasPupils ? L("Olhos") : L("Cabeça")
                    if model.isHoldMode {
                        sensorText = L("\(modePrefix) · Solte \(model.hotkeyLabel) ou pince")
                    } else if model.dwellProgress > 0 {
                        sensorText = L("\(modePrefix) · Fixe (\(Int((model.dwellProgress * 100).rounded()))%)")
                    } else {
                        sensorText = L("\(modePrefix) destacando · Faça pinça para abrir")
                    }
                    dotColor = Calm.accentInk.color
                case .none:
                    if case .warming = model.cameraStatus {
                        sensorText = L("Ativando sensor espacial…")
                        dotColor = Calm.accentInk.color
                    } else {
                        sensorText = L("Mover ✋ · Pinça 👌 · Fechar ✊/↓")
                        dotColor = Calm.tertiary.color
                    }
                }
            }
        }

        return HStack(spacing: metrics.space(8)) {
            Circle()
                .fill(dotColor)
                .frame(width: 7 * scaleFactor, height: 7 * scaleFactor)

            Text(sensorText)
                .font(metrics.font(11.5, weight: .medium))
                .foregroundStyle(Calm.secondary.color)
                .lineLimit(1)

            Calm.hairline.color.frame(width: 1, height: 11 * scaleFactor)

            Text("Esc")
                .font(metrics.font(10.5, weight: .medium, design: .rounded))
                .foregroundStyle(Calm.tertiary.color)
        }
        .padding(.horizontal, metrics.space(12))
        .padding(.vertical, metrics.space(5))
        .background(Calm.canvas.color.opacity(0.92), in: Capsule())
        .overlay(Capsule().strokeBorder(Calm.hairline.color, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.35), radius: 8 * scaleFactor, y: 3 * scaleFactor)
        .allowsHitTesting(false)
    }

    // MARK: - Orbit Geometry

    private func slotPoint(index: Int, count: Int, center: CGPoint) -> CGPoint {
        let safeCount = max(1, count)
        let angle = (Double(index) / Double(safeCount)) * 2.0 * Double.pi
        return CGPoint(
            x: center.x + CGFloat(sin(angle)) * orbitRadius,
            y: center.y - CGFloat(cos(angle)) * orbitRadius
        )
    }

    private func reticlePosition(center: CGPoint) -> CGPoint {
        let maxTravel = orbitRadius * 0.58
        let vx = Double(model.smoothedVector.x)
        let vy = Double(model.smoothedVector.y)
        let mag = hypot(vx, vy)
        let clampScale = mag > 1.0 ? (1.0 / mag) : 1.0
        return CGPoint(
            x: center.x + CGFloat(vx * clampScale) * maxTravel,
            y: center.y - CGFloat(vy * clampScale) * maxTravel
        )
    }
}

// MARK: - Launcher Switcher (Hand Swipe Carousel Default vs Gaze Orbit)

public struct MiniBoxSpatialLauncherView: View {
    public let model: MiniBoxSpatialOrbitModel

    public init(model: MiniBoxSpatialOrbitModel) {
        self.model = model
    }

    public var body: some View {
        if model.launcherMode == .handSwipeMenu {
            MiniBoxSpatialHandMenuView(model: model)
        } else {
            MiniBoxSpatialOrbitView(model: model)
        }
    }
}

// MARK: - VisionOS-Grade Horizontal Magnetic Hand Dock + Pinch Confirm View

private typealias FloatingOrb = MiniBoxTheme.FloatingOrb
private typealias GlassShell = MiniBoxTheme.GlassShell

public struct MiniBoxSpatialHandMenuView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public let model: MiniBoxSpatialOrbitModel

    public init(model: MiniBoxSpatialOrbitModel) {
        self.model = model
    }

    private var scaleFactor: CGFloat {
        min(1.40, 1.0 + max(0, metrics.text - 1.0) * 0.88)
    }

    private var cardWidth: CGFloat {
        let count = CGFloat(max(1, model.actions.count))
        let room = model.availableWidth - metrics.space(32) - metrics.space(24) - (count - 1) * cardSpacing
        return max(40, min(82 * scaleFactor, room / count))
    }
    private var cardHeight: CGFloat { 104 * scaleFactor }
    private var cardSpacing: CGFloat { metrics.space(6) }
    private var orbSide: CGFloat { 42 * scaleFactor }
    private var activePreset: HandSwipeSensitivityPreset {
        HandSwipeSensitivityPreset.nearest(to: model.handSwipeSensitivity)
    }

    private func railSpanWidth(for count: Int) -> CGFloat {
        guard count > 1 else { return cardWidth }
        return CGFloat(count - 1) * (cardWidth + cardSpacing)
    }

    private func dockWidth(for count: Int) -> CGFloat {
        let safeCount = max(1, count)
        let rowW = CGFloat(safeCount) * cardWidth + CGFloat(max(0, safeCount - 1)) * cardSpacing
        return min(max(660 * scaleFactor, rowW + metrics.space(32)), model.availableWidth - metrics.space(24))
    }

    public var body: some View {
        let count = model.actions.count
        let focusedAction: MiniBoxCenterAction? = model.focusedIndex.flatMap {
            model.actions.indices.contains($0) ? model.actions[$0] : nil
        }
        let accent: Color = focusedAction?.color ?? FloatingOrb.causticCyan

        VStack(spacing: metrics.space(10)) {
            headerRow(count: count)

            if let lesson = model.lesson { SpatialLessonView(step: lesson.step, steering: model.steering) }

            dockRow(count: count)

            opticalHandRail(count: count, focusedAction: focusedAction)

            footerRail(count: count)
        }
        .padding(.horizontal, metrics.space(16))
        .padding(.vertical, metrics.space(14))
        .frame(width: dockWidth(for: count))
        .background {
            stageBackdrop(accent: accent)
        }
        .clipShape(RoundedRectangle(cornerRadius: FloatingOrb.deckRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: FloatingOrb.deckRadius, style: .continuous)
                .strokeBorder(GlassShell.specularRim, lineWidth: 0.9)
                .opacity(0.65)
                .allowsHitTesting(false)
        }
        .shadow(color: Obsidian.void.opacity(0.65), radius: 26 * scaleFactor, y: 10 * scaleFactor)
        .opacity(max(0.05, model.openProgress))
        .padding(metrics.space(12))
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Stage Backdrop

    private func stageBackdrop(accent: Color) -> some View {
        let edgeCenter: UnitPoint = model.displayedRailPosition < 0.35 ? .leading : (model.displayedRailPosition > 0.65 ? .trailing : .center)

        return ZStack {
            MiniBoxGlassBackdrop(.window)

            LinearGradient(
                colors: [
                    FloatingOrb.deckTop.opacity(0.76),
                    FloatingOrb.deckBottom.opacity(0.66),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    accent.opacity(0.18),
                    FloatingOrb.coreMid.opacity(0.08),
                    Color.clear,
                ],
                center: .center,
                startRadius: 20,
                endRadius: 340 * scaleFactor
            )

            if model.handDetected {
                RadialGradient(
                    colors: [FloatingOrb.causticCyan.opacity(0.12), Color.clear],
                    center: edgeCenter,
                    startRadius: 8,
                    endRadius: 220 * scaleFactor
                )
            }
        }
    }

    // MARK: - Top Header Strip + Live Pinch Aperture Glyph

    private func headerRow(count: Int) -> some View {
        let status = headerStatus
        let displayIndex = (model.focusedIndex ?? 0) + 1

        return HStack(spacing: metrics.space(8)) {
            HStack(spacing: metrics.space(7)) {
                if model.handDetected {
                    pinchApertureGlyph(tint: status.dot)
                } else {
                    Circle()
                        .fill(status.dot)
                        .frame(width: 7.5 * scaleFactor, height: 7.5 * scaleFactor)
                        .shadow(color: status.dot.opacity(0.6), radius: 4)
                }

                Text(status.label)
                    .font(metrics.font(12, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, metrics.space(10))
            .padding(.vertical, metrics.space(5))
            .background(FloatingOrb.satelliteSurface.opacity(0.86), in: Capsule(style: .circular))
            .overlay(Capsule(style: .circular).strokeBorder(status.dot.opacity(0.32), lineWidth: 0.75))

            Spacer(minLength: metrics.space(8))

            if !model.macActions.isEmpty {
                layerSwitcherPills
            }

            if count > 0 {
                Text("\(displayIndex) / \(count)")
                    .font(metrics.font(11, weight: .bold, design: .monospaced))
                    .foregroundStyle(FloatingOrb.causticCyan)
                    .padding(.horizontal, metrics.space(8))
                    .padding(.vertical, metrics.space(4))
                    .background(FloatingOrb.satelliteSurface.opacity(0.86), in: Capsule(style: .circular))
            }

            Text("\(model.hotkeyLabel) · Tab · Esc")
                .font(metrics.font(10.5, weight: .medium, design: .rounded))
                .foregroundStyle(Calm.tertiary.color)
                .padding(.horizontal, metrics.space(8))
                .padding(.vertical, metrics.space(4))
                .background(FloatingOrb.satelliteSurface.opacity(0.65), in: Capsule(style: .circular))
        }
    }

    private var layerSwitcherPills: some View {
        HStack(spacing: metrics.space(3)) {
            layerPillButton(title: MiniBoxHost.name, layer: .veto, activeTint: FloatingOrb.causticCyan)
            layerPillButton(title: "Mac", layer: .mac, activeTint: MiniBoxTheme.signalGreen)
        }
        .padding(metrics.space(2.5))
        .background(FloatingOrb.satelliteSurface.opacity(0.86), in: Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(Calm.hairline.color.opacity(0.55), lineWidth: 0.7))
    }

    private func layerPillButton(title: String, layer: SpatialDockLayer, activeTint: Color) -> some View {
        let isSelected = (model.activeLayer == layer)
        return Button {
            if model.activeLayer != layer {
                model.onToggleLayer?()
            }
        } label: {
            Text(title)
                .font(metrics.font(10.5, weight: isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? Obsidian.darkInk : MiniBoxTheme.VetoGlass.secondary)
                .padding(.horizontal, metrics.space(9))
                .padding(.vertical, metrics.space(3.5))
                .background(isSelected ? activeTint : Color.clear, in: Capsule(style: .circular))
                .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: model.activeLayer)
        .accessibilityLabel(L("Camada \(title)"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func pinchApertureGlyph(tint: Color) -> some View {
        let gap = CGFloat(1.5 + 8.5 * max(0.0, min(1.0, model.pinchAperture))) * scaleFactor
        let dotSide = 4.5 * scaleFactor
        return HStack(spacing: gap) {
            Circle()
                .fill(tint)
                .frame(width: dotSide, height: dotSide)
            Circle()
                .fill(tint)
                .frame(width: dotSide, height: dotSide)
        }
        .padding(.horizontal, metrics.space(2))
        .shadow(color: tint.opacity(0.65), radius: 3)
        .accessibilityHidden(true)
    }

    private var headerStatus: (label: String, dot: Color) {
        if model.confirmedIndex != nil {
            return (L("Abrindo seleção…"), MiniBoxTheme.signalGreen)
        }
        if model.dismissProgress > 0.05 {
            return (L("Fechando… (\(Int((model.dismissProgress * 100).rounded()))%)"), MiniBoxTheme.signalAmber)
        }
        if let fallback = model.cameraStatus.fallbackHintPTBR {
            return (fallback, Calm.warning.color)
        }
        if model.pinchProgress >= 0.22 {
            return (L("Confirmando pinça… (\(Int((model.pinchProgress * 100).rounded()))%)"), MiniBoxTheme.signalGreen)
        }
        if model.isPinchArmed {
            return (L("Pronto · Pinça firme para abrir"), MiniBoxTheme.signalGreen)
        }
        if model.handDetected {
            // The lesson asks for two fingers: the same strip must not ask for an open hand.
            return (model.lesson == nil ? L("Mão na câmera · Abra os dedos") : L("Mão na câmera"), FloatingOrb.causticCyan)
        }
        if case .warming = model.cameraStatus {
            return (L("Ativando câmera…"), FloatingOrb.causticCyan)
        }
        if model.cameraStatus.isUsable {
            return (L("Mostre a mão para a câmera"), FloatingOrb.causticCyan)
        }
        return (L("Use ← / → ou clique na opção"), Calm.secondary.color)
    }

    // MARK: - Single-Row VisionOS Magnetic Dock (All Icons Visible)

    private func dockRow(count: Int) -> some View {
        let index = model.focusedIndex.flatMap { model.actions.indices.contains($0) ? $0 : nil }
        let tint = index.map { model.actions[$0].color } ?? FloatingOrb.causticCyan
        return ZStack(alignment: .topLeading) {
            if index != nil {
                chosenLight(tint: tint)
                    .offset(x: CGFloat(model.lightPosition) * (cardWidth + cardSpacing))
            }
            HStack(spacing: cardSpacing) {
                ForEach(Array(model.actions.enumerated()), id: \.element.id) { index, action in
                    dockCard(action, index: index)
                }
            }
        }
        .padding(.top, metrics.space(8))
        .padding(.bottom, metrics.space(4))
        .frame(maxWidth: .infinity)
    }

    /// One light behind the row shows the choice. The names and the icons keep their place and their size.
    private func chosenLight(tint: Color) -> some View {
        let isConfirming = model.pinchProgress >= 0.22 || model.confirmedIndex != nil
        let shape = RoundedRectangle(cornerRadius: FloatingOrb.carouselCardRadius, style: .continuous)
        return shape
            .fill(LinearGradient(colors: [tint.opacity(0.34), tint.opacity(0.12)], startPoint: .top, endPoint: .bottom))
            .overlay(shape.strokeBorder(isConfirming ? MiniBoxTheme.signalGreen : tint.opacity(0.85), lineWidth: 1.6))
            .frame(width: cardWidth, height: cardHeight)
            .shadow(color: tint.opacity(0.35), radius: 12 * scaleFactor, y: 4 * scaleFactor)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func dockCard(_ action: MiniBoxCenterAction, index: Int) -> some View {
        let isFocused = (model.focusedIndex == index)
        let isConfirmed = (model.confirmedIndex == index) || (model.lastActionFlashID == action.id)
        let ringActive = isFocused && (model.pinchProgress >= 0.05 || isConfirmed)
        let ringProgress = isConfirmed ? 1.0 : min(1.0, model.pinchProgress)
        let ringSide = orbSide + 10 * scaleFactor

        return Button {
            model.onPick(index)
        } label: {
            VStack(spacing: metrics.space(6)) {
                ZStack {
                    if isConfirmed && !reduceMotion {
                        Circle()
                            .stroke(MiniBoxTheme.signalGreen.opacity(max(0, 1.0 - model.confirmFlashProgress)), lineWidth: 2.4 * scaleFactor)
                            .frame(width: ringSide, height: ringSide)
                            .scaleEffect(1.0 + model.confirmFlashProgress * 0.55)
                    }
                    if ringActive {
                        Circle()
                            .stroke(MiniBoxTheme.signalGreen.opacity(0.24), lineWidth: 2.4 * scaleFactor)
                            .frame(width: ringSide, height: ringSide)
                        Circle()
                            .trim(from: 0, to: ringProgress)
                            .stroke(MiniBoxTheme.signalGreen, style: StrokeStyle(lineWidth: 2.8 * scaleFactor, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: ringSide, height: ringSide)
                    }
                    Circle()
                        .fill(isFocused || isConfirmed ? action.color : FloatingOrb.satelliteSurface)
                        .frame(width: orbSide, height: orbSide)
                        .overlay(Circle().strokeBorder(action.color.opacity(isFocused ? 1 : 0.32), lineWidth: 1))
                    Image(systemName: action.symbol)
                        .font(metrics.iconFont(16, weight: .semibold))
                        .foregroundStyle(isFocused || isConfirmed ? Obsidian.darkInk : action.color)
                }
                .frame(width: orbSide + 12 * scaleFactor, height: orbSide + 12 * scaleFactor)

                Text(action.title)
                    .font(metrics.font(11, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(height: metrics.space(16))
                    .padding(.horizontal, metrics.space(5))
            }
            .frame(width: cardWidth, height: cardHeight)
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                if action.badge > 0 {
                    Text(action.badge > 99 ? "99+" : "\(action.badge)")
                        .font(metrics.font(9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Obsidian.darkInk)
                        .padding(.horizontal, metrics.space(4))
                        .frame(minWidth: 16 * scaleFactor, minHeight: 16 * scaleFactor)
                        .background(isFocused ? .white : action.color, in: Capsule(style: .circular))
                        .padding(metrics.space(5))
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                model.onHoverIndex(index)
            }
        }
        .accessibilityLabel(action.title)
        .accessibilityHint(action.detail)
        .accessibilityAddTraits(isFocused ? .isSelected : [])
    }

    // MARK: - Live Optical Hand Rail & Focused Caption

    private func opticalHandRail(count: Int, focusedAction: MiniBoxCenterAction?) -> some View {
        let spanWidth = railSpanWidth(for: count)
        let clampedU = max(0.0, min(1.0, model.displayedRailPosition))
        let beadOffsetX = (CGFloat(clampedU) - 0.5) * spanWidth
        let beadColor: Color = (model.pinchProgress >= 0.22 || model.isPinchArmed)
            ? MiniBoxTheme.signalGreen
            : FloatingOrb.causticCyan

        return VStack(spacing: metrics.space(7)) {
            ZStack {
                Capsule(style: .circular)
                    .fill(FloatingOrb.satelliteSurface.opacity(0.92))
                    .frame(width: spanWidth, height: 6 * scaleFactor)
                    .overlay(
                        Capsule(style: .circular)
                            .strokeBorder(Calm.hairline.color.opacity(0.55), lineWidth: 0.6)
                    )

                if count > 1 {
                    ForEach(0..<count, id: \.self) { idx in
                        let slotU = Double(idx) / Double(count - 1)
                        let slotX = (CGFloat(slotU) - 0.5) * spanWidth
                        let isSlotFocused = (model.focusedIndex == idx)
                        let slotAccent = model.actions[idx].color
                        Circle()
                            .fill(isSlotFocused ? slotAccent : Calm.tertiary.color.opacity(0.45))
                            .frame(width: 5 * scaleFactor, height: 5 * scaleFactor)
                            .offset(x: slotX)
                    }
                }

                if model.handDetected, model.steering.phase == .off {
                    Circle()
                        .fill(beadColor.opacity(0.28))
                        .frame(width: 22 * scaleFactor, height: 22 * scaleFactor)
                        .blur(radius: 3.5 * scaleFactor)
                        .offset(x: beadOffsetX)

                    Circle()
                        .fill(beadColor)
                        .frame(width: 10.5 * scaleFactor, height: 10.5 * scaleFactor)
                        .overlay(Circle().strokeBorder(.white.opacity(0.92), lineWidth: 1.2))
                        .shadow(color: beadColor.opacity(0.80), radius: 5)
                        .offset(x: beadOffsetX)
                }
            }
            .frame(width: spanWidth + 24 * scaleFactor, height: 18 * scaleFactor)
            .accessibilityHidden(true)

            if let focusedAction {
                HStack(spacing: metrics.space(6)) {
                    Circle()
                        .fill(focusedAction.color)
                        .frame(width: 6 * scaleFactor, height: 6 * scaleFactor)
                    Text(focusedAction.title)
                        .font(metrics.font(11.5, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.VetoGlass.primary)
                        .lineLimit(1)
                    if !focusedAction.detail.isEmpty {
                        Text("· \(focusedAction.detail)")
                            .font(metrics.font(11, weight: .regular))
                            .foregroundStyle(MiniBoxTheme.VetoGlass.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    // MARK: - Steering Sign (two fingers hold the row)

    /// Direction and state at one fixed place.
    private var steeringSign: some View {
        let reading = model.steering
        let tint = Self.steeringTint(reading.phase)
        let side = 44 * scaleFactor
        let travel = side * 0.5 - 7 * scaleFactor
        return HStack(spacing: metrics.space(10)) {
            ZStack {
                Circle().fill(FloatingOrb.satelliteSurface)
                Circle().strokeBorder(tint.opacity(reading.phase == .off ? 0.35 : 0.9), lineWidth: 1.6)
                Circle()
                    .strokeBorder(Calm.tertiary.color.opacity(0.5), lineWidth: 0.8)
                    .frame(width: travel * 0.48 + 8 * scaleFactor, height: travel * 0.48 + 8 * scaleFactor)
                if reading.phase != .off {
                    Circle()
                        .fill(tint)
                        .frame(width: 11 * scaleFactor, height: 11 * scaleFactor)
                        .offset(x: CGFloat(reading.x) * travel, y: CGFloat(-reading.y) * travel)
                }
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(Self.steeringWord(reading))
                    .font(metrics.font(12.5, weight: .bold))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.primary)
                Text(Self.steeringDetail(reading, handDetected: model.handDetected))
                    .font(metrics.font(11, weight: .medium))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.secondary)
                    .monospacedDigit()
            }
            .lineLimit(1)
            .frame(width: 178 * scaleFactor, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    static func steeringTint(_ phase: SpatialSteering.Phase) -> Color {
        switch phase {
        case .off, .held: Calm.secondary.color
        case .still: MiniBoxTheme.signalGreen
        case .moving: MiniBoxTheme.signalAmber
        }
    }

    static func steeringWord(_ reading: SpatialSteering.Reading) -> String {
        switch reading.phase {
        case .off: L("Direção desligada")
        case .held: L("Em pausa")
        case .still: L("Parado")
        case .moving:
            switch reading.axis {
            case .vertical: reading.sign > 0 ? L("Para cima") : L("Para baixo")
            case .horizontal: reading.sign > 0 ? L("Para a direita") : L("Para a esquerda")
            case nil: L("Seguindo a mão")
            }
        }
    }

    static func steeringDetail(_ reading: SpatialSteering.Reading, handDetected: Bool) -> String {
        switch reading.phase {
        case .off: handDetected ? L("Levante dois dedos ✌️") : L("Sem mão na câmera")
        case .held: L("O item está seguro")
        case .still: L("Mova um pouco para andar")
        case .moving: L("A escolha segue a mão")
        }
    }

    // MARK: - Footer Navigation Cue & Sensitivity Presets

    private func footerRail(count: Int) -> some View {
        let presets = HandSwipeSensitivityPreset.allCases
        let currentIndex = presets.firstIndex(of: activePreset) ?? 2

        return HStack(spacing: metrics.space(10)) {
            steeringSign

            Spacer(minLength: metrics.space(6))

            Text(count > 0 ? L("✋ acompanha · 👌 abre · ✊ fecha") : "")
                .font(metrics.font(11, weight: .medium))
                .foregroundStyle(Calm.secondary.color)
                .lineLimit(1)

            Spacer(minLength: metrics.space(6))

            HStack(spacing: metrics.space(4)) {
                Text(L("Alcance"))
                    .font(metrics.font(11, weight: .medium))
                    .foregroundStyle(Calm.secondary.color)
                    .fixedSize()

                Button {
                    let prev = max(0, currentIndex - 1)
                    model.onAdjustSensitivity(presets[prev].sensitivityValue)
                } label: {
                    Text("−")
                        .font(metrics.font(12, weight: .bold))
                        .foregroundStyle(currentIndex > 0 ? MiniBoxTheme.VetoGlass.primary : Calm.tertiary.color)
                        .frame(width: 28 * scaleFactor, height: 28 * scaleFactor)
                        .background(Circle().fill(FloatingOrb.satelliteSurface))
                        .overlay(Circle().strokeBorder(Calm.hairline.color.opacity(0.65), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .disabled(currentIndex <= 0)
                .miniBoxIconLabel(name: L("Aumentar amplitude de movimento"), shortcut: "-")

                Text(activePreset.shortLabel)
                    .font(metrics.font(11, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.VetoGlass.primary)
                    .lineLimit(1)
                    .frame(width: 58 * scaleFactor)

                Button {
                    let next = min(presets.count - 1, currentIndex + 1)
                    model.onAdjustSensitivity(presets[next].sensitivityValue)
                } label: {
                    Text("+")
                        .font(metrics.font(12, weight: .bold))
                        .foregroundStyle(currentIndex < presets.count - 1 ? MiniBoxTheme.VetoGlass.primary : Calm.tertiary.color)
                        .frame(width: 28 * scaleFactor, height: 28 * scaleFactor)
                        .background(Circle().fill(FloatingOrb.satelliteSurface))
                        .overlay(Circle().strokeBorder(Calm.hairline.color.opacity(0.65), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .disabled(currentIndex >= presets.count - 1)
                .miniBoxIconLabel(name: L("Encurtar alcance do movimento"), shortcut: "+")
            }
        }
    }
}
