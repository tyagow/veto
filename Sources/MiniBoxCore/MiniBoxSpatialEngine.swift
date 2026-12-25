import CoreGraphics
import Foundation

// MARK: - Adaptive One-Euro Filter (Casiez et al., CHI 2012)

/// Low-pass velocity-adaptive filter that eliminates resting micro-jitter
/// while maintaining minimal lag during fast saccades or hand swings.
public struct SpatialOneEuroFilter1D: Equatable, Sendable {
    public var minCutoff: Double
    public var beta: Double
    public var dCutoff: Double

    private var xPrev: Double?
    private var dxPrev: Double = 0
    private var tPrev: Double?

    public init(minCutoff: Double = 1.0, beta: Double = 0.4, dCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
    }

    public mutating func reset() {
        xPrev = nil
        dxPrev = 0
        tPrev = nil
    }

    public mutating func filter(value: Double, timestamp: Double) -> Double {
        guard let previousX = xPrev, let previousT = tPrev else {
            xPrev = value
            dxPrev = 0
            tPrev = timestamp
            return value
        }

        let dt = max(1.0 / 240.0, min(1.0 / 10.0, timestamp - previousT))
        tPrev = timestamp

        let alphaD = Self.smoothingAlpha(cutoff: dCutoff, dt: dt)
        let dx = (value - previousX) / dt
        let dxHat = alphaD * dx + (1.0 - alphaD) * dxPrev
        dxPrev = dxHat

        let cutoff = minCutoff + beta * abs(dxHat)
        let alphaX = Self.smoothingAlpha(cutoff: cutoff, dt: dt)
        let xHat = alphaX * value + (1.0 - alphaX) * previousX
        xPrev = xHat
        return xHat
    }

    private static func smoothingAlpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2.0 * Double.pi * max(0.01, cutoff))
        return 1.0 / (1.0 + tau / dt)
    }
}

public struct SpatialOneEuroFilter2D: Equatable, Sendable {
    public var xFilter: SpatialOneEuroFilter1D
    public var yFilter: SpatialOneEuroFilter1D

    public static let gazePreset = SpatialOneEuroFilter2D(minCutoff: 1.35, beta: 0.55, dCutoff: 1.0)
    public static let handPreset = SpatialOneEuroFilter2D(minCutoff: 1.9, beta: 0.72, dCutoff: 1.0)

    public init(minCutoff: Double = 1.0, beta: Double = 0.4, dCutoff: Double = 1.0) {
        self.xFilter = SpatialOneEuroFilter1D(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
        self.yFilter = SpatialOneEuroFilter1D(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
    }

    public mutating func reset() {
        xFilter.reset()
        yFilter.reset()
    }

    public mutating func filter(_ point: CGPoint, timestamp: Double) -> CGPoint {
        CGPoint(
            x: xFilter.filter(value: Double(point.x), timestamp: timestamp),
            y: yFilter.filter(value: Double(point.y), timestamp: timestamp)
        )
    }
}

// MARK: - Calibration & Tuning Config

public struct SpatialDisplayCalibration: Codable, Equatable, Sendable {
    public var displayID: String
    public var neutralYaw: Double
    public var neutralPitch: Double
    public var neutralIrisX: Double
    public var neutralIrisY: Double
    public var gainX: Double
    public var gainY: Double

    public init(
        displayID: String,
        neutralYaw: Double = 0,
        neutralPitch: Double = 0,
        neutralIrisX: Double = 0,
        neutralIrisY: Double = 0,
        gainX: Double = 1.0,
        gainY: Double = 1.0
    ) {
        self.displayID = displayID
        self.neutralYaw = neutralYaw
        self.neutralPitch = neutralPitch
        self.neutralIrisX = neutralIrisX
        self.neutralIrisY = neutralIrisY
        self.gainX = gainX
        self.gainY = gainY
    }
}

public enum SpatialLauncherMode: String, Codable, CaseIterable, Equatable, Sendable {
    case handSwipeMenu = "hand_swipe_menu"
    case gazeOrbit = "gaze_orbit"

    public var displayName: String {
        switch self {
        case .handSwipeMenu: return L("Menu por Mão (Swipe + Pinça)")
        case .gazeOrbit: return L("Órbita por Olhar + Pinça")
        }
    }

    public var shortLabel: String {
        switch self {
        case .handSwipeMenu: return L("Menu por Mão")
        case .gazeOrbit: return L("Órbita por Olhar")
        }
    }
}

public enum HandSwipeSensitivityPreset: Int, CaseIterable, Identifiable, Equatable, Sendable {
    case wide = 1       // Amplo
    case firm = 2       // Firme
    case medium = 3     // Médio (default)
    case agile = 4      // Ágil
    case light = 5      // Sensível

    public var id: Int { rawValue }

    public var sensitivityValue: Double {
        switch self {
        case .wide: return 0.15
        case .firm: return 0.32
        case .medium: return 0.50
        case .agile: return 0.70
        case .light: return 0.88
        }
    }

    public var shortLabel: String {
        switch self {
        case .wide: return L("Amplo")
        case .firm: return L("Firme")
        case .medium: return L("Médio")
        case .agile: return L("Ágil")
        case .light: return L("Sensível")
        }
    }

    public var detail: String {
        switch self {
        case .wide: return L("Movimento amplo e bem preciso")
        case .firm: return L("Deslize firme e controlado")
        case .medium: return L("Deslize médio equilibrado")
        case .agile: return L("Alcance curto e ágil")
        case .light: return L("Pulso curto e super rápido")
        }
    }

    public static func nearest(to value: Double) -> HandSwipeSensitivityPreset {
        allCases.min(by: { abs($0.sensitivityValue - value) < abs($1.sensitivityValue - value) }) ?? .medium
    }
}

public struct HandSwipeThresholds: Equatable, Sendable {
    /// Horizontal camera travel span (`0.24 ... 0.66`) mapped end-to-end across all dock slots.
    public let railSpanX: Double
    /// How far the hand goes for one item, in palms. A palm is about 10 cm.
    public let palmsPerItem: Double
    /// Horizontal travel in palm-scale units (legacy metric preserved for telemetry compatibility).
    public let displacement: Double
    /// Peak horizontal velocity in palm-scale units per second.
    public let minPeakVelocity: Double
    public let windowSeconds: Double
    public let refractorySeconds: Double
    public let returnGuardSeconds: Double
    public let returnGuardMultiplier: Double

    public static func forSensitivity(_ raw: Double) -> HandSwipeThresholds {
        let s = max(0.0, min(1.0, raw))
        return HandSwipeThresholds(
            railSpanX: max(0.24, min(0.66, 0.64 - 0.40 * s)),
            palmsPerItem: 0.36 - 0.20 * s,
            displacement: 0.96 - 0.56 * s,
            minPeakVelocity: 2.40 - 1.40 * s,
            windowSeconds: 0.36,
            refractorySeconds: 0.28 - 0.06 * s,
            returnGuardSeconds: 0.55,
            returnGuardMultiplier: 1.90
        )
    }

    /// The whole row is a few centimetres per item, never the width of the picture: crossing it must not move the arm.
    /// The size of a hand is read mostly up and down, and the picture is 16:9, so it is smaller across.
    public func railSpan(items: Int, palm: Double) -> Double {
        min(railSpanX, max(0.10, Double(max(1, items - 1)) * palmsPerItem * palm * 9 / 16))
    }

    /// Maps one comfortable full-width lateral sweep span in camera X (`0.24 ... 0.64`) to sensitivity `0.05 ... 0.95`.
    public static func sensitivityForMeasuredSpan(spanX: Double) -> Double {
        let clampedSpan = max(0.24, min(0.64, spanX))
        let s = (0.64 - clampedSpan) / 0.40
        return max(0.05, min(0.95, s))
    }

    /// Computes a comfortable sensitivity preset value from one measured natural swipe peak (in palm widths).
    public static func sensitivityForMeasuredSwipe(peakPalms: Double) -> Double {
        let clampedPeak = max(0.45, min(1.80, peakPalms))
        let targetDisp = max(0.40, min(0.95, clampedPeak * 0.72))
        let s = (0.96 - targetDisp) / 0.56
        return max(0.05, min(0.95, s))
    }
}

public struct MiniBoxSpatialConfig: Codable, Equatable, Sendable {
    public static let storageKey = "minibox.spatial.config.v5"
    public static let legacyV4StorageKey = "minibox.spatial.config.v4"
    public static let legacyV3StorageKey = "minibox.spatial.config.v3"
    public static let legacyV2StorageKey = "minibox.spatial.config.v2"
    public static let legacyStorageKey = "minibox.spatial.config.v1"

    public var enabledForCenterShortcut: Bool
    public var launcherMode: SpatialLauncherMode
    public var handSwipeSensitivity: Double
    public var invertHandSwipeX: Bool
    public var gazeSensitivity: Double
    public var handSensitivity: Double
    public var deadZoneRadius: Double
    public var angularHysteresisDegrees: Double
    public var dwellDurationMs: Int
    public var holdReleaseEnabled: Bool
    public var pinchEnterRatio: Double
    public var pinchReleaseRatio: Double
    public var preferBuiltInCamera: Bool
    public var horizontalSign: Double
    public var verticalSign: Double
    public var calibrationsByDisplayID: [String: SpatialDisplayCalibration]

    private enum CodingKeys: String, CodingKey {
        case enabledForCenterShortcut
        case launcherMode
        case handSwipeSensitivity
        case invertHandSwipeX
        case gazeSensitivity
        case handSensitivity
        case deadZoneRadius
        case angularHysteresisDegrees
        case dwellDurationMs
        case holdReleaseEnabled
        case pinchEnterRatio
        case pinchReleaseRatio
        case preferBuiltInCamera
        case horizontalSign
        case verticalSign
        case calibrationsByDisplayID
    }

    public init(
        enabledForCenterShortcut: Bool = false,
        launcherMode: SpatialLauncherMode = .handSwipeMenu,
        handSwipeSensitivity: Double = 0.50,
        invertHandSwipeX: Bool = false,
        gazeSensitivity: Double = 1.0,
        handSensitivity: Double = 1.0,
        deadZoneRadius: Double = 0.16,
        angularHysteresisDegrees: Double = 7.0,
        dwellDurationMs: Int = 0,
        holdReleaseEnabled: Bool = false,
        pinchEnterRatio: Double = 0.28,
        pinchReleaseRatio: Double = 0.48,
        preferBuiltInCamera: Bool = true,
        horizontalSign: Double = 1.0,
        verticalSign: Double = 1.0,
        calibrationsByDisplayID: [String: SpatialDisplayCalibration] = [:]
    ) {
        self.enabledForCenterShortcut = enabledForCenterShortcut
        self.launcherMode = launcherMode
        self.handSwipeSensitivity = min(1.0, max(0.0, handSwipeSensitivity))
        self.invertHandSwipeX = invertHandSwipeX
        self.gazeSensitivity = min(2.2, max(0.4, gazeSensitivity))
        self.handSensitivity = min(2.2, max(0.4, handSensitivity))
        self.deadZoneRadius = min(0.45, max(0.10, deadZoneRadius))
        self.angularHysteresisDegrees = min(18.0, max(2.0, angularHysteresisDegrees))
        self.dwellDurationMs = dwellDurationMs == 0 ? 0 : min(1200, max(250, dwellDurationMs))
        self.holdReleaseEnabled = holdReleaseEnabled
        self.pinchEnterRatio = min(0.50, max(0.14, pinchEnterRatio))
        self.pinchReleaseRatio = max(self.pinchEnterRatio + 0.08, min(0.75, pinchReleaseRatio))
        self.preferBuiltInCamera = preferBuiltInCamera
        self.horizontalSign = horizontalSign >= 0 ? 1.0 : -1.0
        self.verticalSign = verticalSign >= 0 ? 1.0 : -1.0
        self.calibrationsByDisplayID = calibrationsByDisplayID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            enabledForCenterShortcut: try c.decodeIfPresent(Bool.self, forKey: .enabledForCenterShortcut) ?? false,
            launcherMode: try c.decodeIfPresent(SpatialLauncherMode.self, forKey: .launcherMode) ?? .handSwipeMenu,
            handSwipeSensitivity: try c.decodeIfPresent(Double.self, forKey: .handSwipeSensitivity) ?? 0.50,
            invertHandSwipeX: try c.decodeIfPresent(Bool.self, forKey: .invertHandSwipeX) ?? false,
            gazeSensitivity: try c.decodeIfPresent(Double.self, forKey: .gazeSensitivity) ?? 1.0,
            handSensitivity: try c.decodeIfPresent(Double.self, forKey: .handSensitivity) ?? 1.0,
            deadZoneRadius: try c.decodeIfPresent(Double.self, forKey: .deadZoneRadius) ?? 0.16,
            angularHysteresisDegrees: try c.decodeIfPresent(Double.self, forKey: .angularHysteresisDegrees) ?? 7.0,
            dwellDurationMs: try c.decodeIfPresent(Int.self, forKey: .dwellDurationMs) ?? 0,
            holdReleaseEnabled: try c.decodeIfPresent(Bool.self, forKey: .holdReleaseEnabled) ?? false,
            pinchEnterRatio: try c.decodeIfPresent(Double.self, forKey: .pinchEnterRatio) ?? 0.28,
            pinchReleaseRatio: try c.decodeIfPresent(Double.self, forKey: .pinchReleaseRatio) ?? 0.48,
            preferBuiltInCamera: try c.decodeIfPresent(Bool.self, forKey: .preferBuiltInCamera) ?? true,
            horizontalSign: try c.decodeIfPresent(Double.self, forKey: .horizontalSign) ?? 1.0,
            verticalSign: try c.decodeIfPresent(Double.self, forKey: .verticalSign) ?? 1.0,
            calibrationsByDisplayID: try c.decodeIfPresent([String: SpatialDisplayCalibration].self, forKey: .calibrationsByDisplayID) ?? [:]
        )
    }

    public static func load(from defaults: UserDefaults = .standard) -> MiniBoxSpatialConfig {
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(MiniBoxSpatialConfig.self, from: data) {
            return decoded
        }
        if let v4Data = defaults.data(forKey: legacyV4StorageKey),
           let v4 = try? JSONDecoder().decode(MiniBoxSpatialConfig.self, from: v4Data) {
            var migrated = v4
            migrated.launcherMode = .handSwipeMenu
            migrated.handSwipeSensitivity = 0.50
            migrated.pinchEnterRatio = 0.28
            migrated.pinchReleaseRatio = 0.48
            migrated.save(to: defaults)
            return migrated
        }
        if let v3Data = defaults.data(forKey: legacyV3StorageKey),
           let v3 = try? JSONDecoder().decode(MiniBoxSpatialConfig.self, from: v3Data) {
            var migrated = v3
            migrated.launcherMode = .handSwipeMenu
            migrated.handSwipeSensitivity = 0.50
            migrated.invertHandSwipeX = false
            migrated.pinchEnterRatio = 0.28
            migrated.pinchReleaseRatio = 0.48
            migrated.save(to: defaults)
            return migrated
        }
        if let legacyData = defaults.data(forKey: legacyV2StorageKey) ?? defaults.data(forKey: legacyStorageKey),
           let legacy = try? JSONDecoder().decode(MiniBoxSpatialConfig.self, from: legacyData) {
            let migrated = MiniBoxSpatialConfig(
                enabledForCenterShortcut: legacy.enabledForCenterShortcut,
                launcherMode: .handSwipeMenu,
                handSwipeSensitivity: 0.50,
                invertHandSwipeX: false,
                gazeSensitivity: legacy.gazeSensitivity,
                handSensitivity: legacy.handSensitivity,
                deadZoneRadius: 0.16,
                angularHysteresisDegrees: 7.0,
                dwellDurationMs: 0,
                holdReleaseEnabled: false,
                pinchEnterRatio: 0.28,
                pinchReleaseRatio: 0.48,
                preferBuiltInCamera: legacy.preferBuiltInCamera,
                horizontalSign: legacy.horizontalSign,
                verticalSign: legacy.verticalSign,
                calibrationsByDisplayID: legacy.calibrationsByDisplayID
            )
            migrated.save(to: defaults)
            return migrated
        }
        return MiniBoxSpatialConfig()
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}

// MARK: - Tracking Samples & Events

public struct SpatialHandSample: Codable, Equatable, Sendable {
    /// Mirrored normalized coordinates in [0, 1] where x grows right and y grows up.
    public let palmCenter: CGPoint
    /// Confidence-weighted knuckle + wrist anchor optimized for lateral desk swipes.
    public let swipeAnchor: CGPoint
    public let indexTip: CGPoint
    public let thumbTip: CGPoint
    public let palmScale: Double
    public let confidence: Float
    public let isUprightActivePose: Bool
    public let isOpenPalm: Bool
    /// False when motion blur drops index/thumb tip confidence below reliable pinch detection.
    public let hasPinchTips: Bool
    /// Estimated palm facing ratio (0.0 = edge-on sideways, 1.0 = flat toward camera).
    public let palmFrontality: Double
    /// Number of extended non-thumb fingers detected (`0...4`).
    public let extendedFingerCount: Int
    /// True when the hand forms an upright front-facing closed fist (`✊`).
    public let isClosedFist: Bool
    /// Index and middle finger up, the other two closed (`✌️`, open or together). Nil for every other pose.
    public let twoFingers: SpatialTwoFingerPose?
    /// At least one of the two fingers is up and the hand is not open or closed. It keeps a steering that already started.
    public let raisedFingers: SpatialTwoFingerPose?

    public init(
        palmCenter: CGPoint,
        swipeAnchor: CGPoint? = nil,
        indexTip: CGPoint,
        thumbTip: CGPoint,
        palmScale: Double,
        confidence: Float,
        isUprightActivePose: Bool = true,
        isOpenPalm: Bool = false,
        hasPinchTips: Bool = true,
        palmFrontality: Double = 1.0,
        extendedFingerCount: Int = 0,
        isClosedFist: Bool = false,
        twoFingers: SpatialTwoFingerPose? = nil,
        raisedFingers: SpatialTwoFingerPose? = nil
    ) {
        self.palmCenter = palmCenter
        self.swipeAnchor = swipeAnchor ?? palmCenter
        self.indexTip = indexTip
        self.thumbTip = thumbTip
        self.palmScale = max(0.03, palmScale)
        self.confidence = confidence
        self.isUprightActivePose = isUprightActivePose
        self.isOpenPalm = isOpenPalm
        self.hasPinchTips = hasPinchTips
        self.palmFrontality = max(0.0, min(1.0, palmFrontality))
        self.extendedFingerCount = max(0, min(5, extendedFingerCount))
        self.isClosedFist = isClosedFist
        self.twoFingers = twoFingers
        self.raisedFingers = raisedFingers ?? twoFingers
    }

    public var pinchRatio: Double {
        hypot(Double(thumbTip.x - indexTip.x), Double(thumbTip.y - indexTip.y)) / palmScale
    }

    public var controlPoint: CGPoint {
        CGPoint(
            x: indexTip.x * 0.62 + palmCenter.x * 0.38,
            y: indexTip.y * 0.62 + palmCenter.y * 0.38
        )
    }
}

public struct SpatialFaceSample: Codable, Equatable, Sendable {
    public let yawRadians: Double
    public let pitchRadians: Double
    public let rollRadians: Double
    /// Normalized iris displacement inside eye bounds in [-1.5, 1.5] (+x = right, +y = up).
    public let irisOffsetX: Double
    public let irisOffsetY: Double
    /// Approximate eye openness ratio (0 = closed, >= 0.18 = open).
    public let eyeOpenRatio: Double
    public let confidence: Float
    public let hasPupils: Bool
    public let hasVisionPitch: Bool

    public init(
        yawRadians: Double,
        pitchRadians: Double,
        rollRadians: Double = 0,
        irisOffsetX: Double,
        irisOffsetY: Double,
        eyeOpenRatio: Double = 0.35,
        confidence: Float = 0.95,
        hasPupils: Bool = true,
        hasVisionPitch: Bool = true
    ) {
        self.yawRadians = yawRadians
        self.pitchRadians = pitchRadians
        self.rollRadians = rollRadians
        self.irisOffsetX = irisOffsetX
        self.irisOffsetY = irisOffsetY
        self.eyeOpenRatio = eyeOpenRatio
        self.confidence = confidence
        self.hasPupils = hasPupils
        self.hasVisionPitch = hasVisionPitch
    }
}

public struct SpatialTrackingSample: Codable, Equatable, Sendable {
    public let timestamp: Double
    /// When the camera took the picture, on the same clock as `timestamp`.
    public let capturedAt: Double?
    public let hand: SpatialHandSample?
    public let face: SpatialFaceSample?
    public let brightness: Float
    public let sequenceNumber: UInt64

    public init(
        timestamp: Double,
        hand: SpatialHandSample? = nil,
        face: SpatialFaceSample? = nil,
        brightness: Float = 0.6,
        sequenceNumber: UInt64 = 0,
        capturedAt: Double? = nil
    ) {
        self.timestamp = timestamp
        self.capturedAt = capturedAt
        self.hand = hand
        self.face = face
        self.brightness = brightness
        self.sequenceNumber = sequenceNumber
    }
}

public enum SpatialModality: String, Codable, Equatable, Sendable {
    case none
    case gaze
    case hand
}

public enum SpatialConfirmKind: String, Codable, Equatable, Sendable {
    case holdRelease
    case pinch
    case dwell
    case keyboard
    case pointer
}

public enum SpatialEngineEvent: Equatable, Sendable {
    case none
    case sectorChanged(Int?)
    case fire(Int, SpatialConfirmKind)
    case dismiss
}

public struct SpatialEngineSnapshot: Equatable, Sendable {
    public var launcherMode: SpatialLauncherMode
    public var modality: SpatialModality
    public var filteredVector: CGPoint
    public var focusedSector: Int?
    public var dwellProgress: Double
    public var isPinched: Bool
    public var handDetected: Bool
    public var isPinchArmed: Bool
    public var pinchProgress: Double
    public var pinchTargetLocked: Bool
    public var isCalibratingNeutral: Bool
    public var confidence: Float
    public var hasPupils: Bool
    public var rawYawRadians: Double
    public var rawPitchRadians: Double
    public var rawIrisX: Double
    public var rawIrisY: Double
    public var swipeProgress: Double
    public var lastSwipeDirection: Int
    public var swipeCooldownActive: Bool
    public var swipeVelocityX: Double
    public var swipeDisplacementX: Double
    public var handNormalizedX: Double
    public var swipeDisplacementPalms: Double
    public var swipeVelocityPalms: Double
    public var handRailPosition: Double
    public var pinchAperture: Double
    public var dismissProgress: Double
    public var steering: SpatialSteering.Reading
    public var activeGestureLabel: String?

    public init(
        launcherMode: SpatialLauncherMode = .handSwipeMenu,
        modality: SpatialModality = .none,
        filteredVector: CGPoint = .zero,
        focusedSector: Int? = nil,
        dwellProgress: Double = 0,
        isPinched: Bool = false,
        handDetected: Bool = false,
        isPinchArmed: Bool = false,
        pinchProgress: Double = 0,
        pinchTargetLocked: Bool = false,
        isCalibratingNeutral: Bool = false,
        confidence: Float = 0,
        hasPupils: Bool = false,
        rawYawRadians: Double = 0,
        rawPitchRadians: Double = 0,
        rawIrisX: Double = 0,
        rawIrisY: Double = 0,
        swipeProgress: Double = 0,
        lastSwipeDirection: Int = 0,
        swipeCooldownActive: Bool = false,
        swipeVelocityX: Double = 0,
        swipeDisplacementX: Double = 0,
        handNormalizedX: Double = 0.5,
        swipeDisplacementPalms: Double = 0,
        swipeVelocityPalms: Double = 0,
        handRailPosition: Double = 0.5,
        pinchAperture: Double = 1.0,
        dismissProgress: Double = 0,
        steering: SpatialSteering.Reading = SpatialSteering.Reading(),
        activeGestureLabel: String? = nil
    ) {
        self.launcherMode = launcherMode
        self.modality = modality
        self.filteredVector = filteredVector
        self.focusedSector = focusedSector
        self.dwellProgress = dwellProgress
        self.isPinched = isPinched
        self.handDetected = handDetected
        self.isPinchArmed = isPinchArmed
        self.pinchProgress = pinchProgress
        self.pinchTargetLocked = pinchTargetLocked
        self.isCalibratingNeutral = isCalibratingNeutral
        self.confidence = confidence
        self.hasPupils = hasPupils
        self.rawYawRadians = rawYawRadians
        self.rawPitchRadians = rawPitchRadians
        self.rawIrisX = rawIrisX
        self.rawIrisY = rawIrisY
        self.swipeProgress = swipeProgress
        self.lastSwipeDirection = lastSwipeDirection
        self.swipeCooldownActive = swipeCooldownActive
        self.swipeVelocityX = swipeVelocityX
        self.swipeDisplacementX = swipeDisplacementX
        self.handNormalizedX = handNormalizedX
        self.swipeDisplacementPalms = swipeDisplacementPalms
        self.swipeVelocityPalms = swipeVelocityPalms
        self.handRailPosition = handRailPosition
        self.pinchAperture = pinchAperture
        self.dismissProgress = dismissProgress
        self.steering = steering
        self.activeGestureLabel = activeGestureLabel
    }
}

// MARK: - Direct 1:1 Magnetic Hand Rail (Hand Dock Mode)

/// Continuous 1:1 horizontal hand-position tracker with adaptive One-Euro smoothing,
/// ergonomic first-entry anchoring, soft sliding clutch at span edges, magnetic slot hysteresis,
/// and 450ms Vision dropout freeze protection.
public struct HandSwipeNavigator: Equatable, Sendable {
    private struct SamplePoint: Equatable, Sendable {
        let timestamp: Double
        let x: Double
    }

    private var xFilter = SpatialOneEuroFilter1D(minCutoff: 2.2, beta: 4.5, dCutoff: 1.2)
    private var railCenterX: Double?
    private var previousFiltered: SamplePoint?
    private var lastValidSampleTimestamp: Double?
    private var smoothedPalmScale: Double = 0.14
    /// The rail is measured in hands, once, when the hand comes in: a size that changed later would move the selection.
    private var railSpan: Double?

    public private(set) var smoothedX: Double = 0.5
    public private(set) var railPosition: Double = 0.5
    public private(set) var progress: Double = 0
    public private(set) var velocityX: Double = 0
    public private(set) var displacementX: Double = 0
    public private(set) var velocityPalms: Double = 0
    public private(set) var displacementPalms: Double = 0
    public private(set) var isCooldownActive: Bool = false
    public var isTrackingHand: Bool { lastValidSampleTimestamp != nil }

    public init() {}

    public mutating func reset() {
        xFilter.reset()
        railCenterX = nil
        previousFiltered = nil
        lastValidSampleTimestamp = nil
        smoothedPalmScale = 0.14
        smoothedX = 0.5
        railPosition = 0.5
        progress = 0
        velocityX = 0
        displacementX = 0
        velocityPalms = 0
        displacementPalms = 0
        isCooldownActive = false
    }

    /// Re-anchors the rail cleanly when selection changes via keyboard, pointer, or initial dock presentation.
    public mutating func syncExternalSelection(index: Int, sectorCount: Int) {
        let safeCount = max(1, sectorCount)
        let clamped = max(0, min(safeCount - 1, index))
        railPosition = safeCount > 1 ? Double(clamped) / Double(safeCount - 1) : 0.5
        railCenterX = nil
        progress = 0
    }

    public mutating func stepRail(
        handX: Double?,
        palmScale: Double = 0.14,
        timestamp: Double,
        sensitivity: Double,
        invertX: Bool,
        currentIndex: Int,
        sectorCount: Int,
        freezeForPinch: Bool
    ) -> (nextIndex: Int, stepDelta: Int, railPosition: Double, progress: Double, velocityPalms: Double, isTracking: Bool) {
        let safeCount = max(1, sectorCount)
        let clampedCurrent = max(0, min(safeCount - 1, currentIndex))

        guard let handX else {
            // Freeze focus and rail cursor cleanly across <= 450ms Vision blur/occlusion dropouts.
            if let lastValid = lastValidSampleTimestamp, timestamp - lastValid <= 0.45 {
                velocityX = 0
                velocityPalms = 0
                return (clampedCurrent, 0, railPosition, progress, 0, true)
            }
            railCenterX = nil
            previousFiltered = nil
            xFilter.reset()
            lastValidSampleTimestamp = nil
            velocityX = 0
            velocityPalms = 0
            displacementX = 0
            displacementPalms = 0
            progress = 0
            railPosition = safeCount > 1 ? Double(clampedCurrent) / Double(safeCount - 1) : 0.5
            return (clampedCurrent, 0, railPosition, 0, 0, false)
        }

        let safeScale = max(0.04, palmScale)
        if let lastValid = lastValidSampleTimestamp, timestamp - lastValid <= 0.45 {
            smoothedPalmScale = smoothedPalmScale * 0.75 + safeScale * 0.25
        } else {
            smoothedPalmScale = safeScale
        }
        lastValidSampleTimestamp = timestamp

        let fx = xFilter.filter(value: handX, timestamp: timestamp)
        smoothedX = fx

        let instVel: Double
        if let prev = previousFiltered {
            let dt = max(1.0 / 240.0, timestamp - prev.timestamp)
            instVel = (fx - prev.x) / dt
        } else {
            instVel = 0
        }
        let instVelPalms = instVel / max(0.04, smoothedPalmScale)
        previousFiltered = SamplePoint(timestamp: timestamp, x: fx)
        velocityX = invertX ? -instVel : instVel
        velocityPalms = invertX ? -instVelPalms : instVelPalms

        if freezeForPinch {
            return (clampedCurrent, 0, railPosition, 0, velocityPalms, true)
        }

        if railCenterX == nil {
            railSpan = HandSwipeThresholds.forSensitivity(sensitivity).railSpan(items: safeCount, palm: smoothedPalmScale)
        }
        let spanX = railSpan ?? HandSwipeThresholds.forSensitivity(sensitivity).railSpanX
        if railCenterX == nil {
            let targetU = safeCount > 1 ? Double(clampedCurrent) / Double(safeCount - 1) : 0.5
            let signedOffset = (targetU - 0.5) * spanX
            let anchor = invertX ? (fx + signedOffset) : (fx - signedOffset)
            railCenterX = max(0.06, min(0.94, anchor))
        }

        let center = railCenterX ?? 0.5
        let rawSigned = invertX ? -(fx - center) : (fx - center)
        let rawU = 0.5 + rawSigned / spanX

        let u: Double
        if rawU > 1.0 {
            railCenterX = max(0.06, min(0.94, invertX ? (fx + spanX * 0.5) : (fx - spanX * 0.5)))
            u = 1.0
        } else if rawU < 0.0 {
            railCenterX = max(0.06, min(0.94, invertX ? (fx - spanX * 0.5) : (fx + spanX * 0.5)))
            u = 0.0
        } else {
            u = rawU
        }
        railPosition = u

        let continuousSlot = u * Double(max(1, safeCount - 1))
        let nextIndex: Int
        if safeCount <= 1 {
            nextIndex = 0
        } else if abs(continuousSlot - Double(clampedCurrent)) >= 0.66 {
            nextIndex = max(0, min(safeCount - 1, Int(continuousSlot.rounded())))
        } else {
            nextIndex = clampedCurrent
        }
        let stepDelta = nextIndex - clampedCurrent
        let deltaFromSlot = max(-1.0, min(1.0, continuousSlot - Double(nextIndex)))
        progress = deltaFromSlot
        displacementX = rawSigned
        displacementPalms = rawSigned / max(0.04, smoothedPalmScale)
        return (nextIndex, stepDelta, u, deltaFromSlot, velocityPalms, true)
    }
}

// MARK: - Ring Buffer for Deterministic Trace Replay

public struct SpatialTraceBuffer: Equatable, Sendable {
    public let capacity: Int
    public private(set) var samples: [SpatialTrackingSample] = []

    public init(capacity: Int = 600) {
        self.capacity = max(1, capacity)
    }

    public mutating func append(_ sample: SpatialTrackingSample) {
        samples.append(sample)
        if samples.count > capacity {
            samples.removeFirst(samples.count - capacity)
        }
    }

    public mutating func clear() {
        samples.removeAll(keepingCapacity: true)
    }
}

// MARK: - Core Spatial Launcher Engine

/// Pure state machine driving radial magnetic sectors, angular hysteresis,
/// auto-zero ultrawide neutral pose, involuntary blink freeze, hand clutch + palm-normalized pinch,
/// hold-to-aim release-to-fire, and smooth dwell confirmation.
public struct SpatialLauncherEngine: Sendable {
    public private(set) var sectorCount: Int
    public let displayID: String
    public var config: MiniBoxSpatialConfig
    public private(set) var isHoldMode: Bool
    public let summonedAt: Double

    private var gazeFilter: SpatialOneEuroFilter2D
    private var handFilter: SpatialOneEuroFilter2D

    // Neutral pose calibration (auto-zero anchored to first valid face frame + explicit calibration override)
    private let hasExplicitCalibration: Bool
    private var firstFaceTimestamp: Double?
    private var gazeNeutralAccumulator: [(yaw: Double, pitch: Double, ix: Double, iy: Double)] = []
    private var eyeOpenNeutralAccumulator: [Double] = []
    private var neutralEyeOpenRatio: Double = 0.28
    private var sessionNeutralGaze: (yaw: Double, pitch: Double, ix: Double, iy: Double)?

    // Blink resilience
    private var blinkStartedAt: Double?
    private var lastOpenGazeRaw: CGPoint?

    // Hand clutch, intentional open->close arming & pinch state
    private var validHandStreak: Int = 0
    private var lastValidHandAt: Double?
    private var handLockedAt: Double?
    private var handNeutralAccumulator: [CGPoint] = []
    private var sessionHandAnchor: CGPoint?
    private var openHandStreak: Int = 0
    private var isPinchArmed: Bool = false
    private var pinchStreak: Int = 0
    private var pinchClosedSince: Double?
    private var lastHandPalmCenter: CGPoint?
    private var lastHandTimestamp: Double?
    private var smoothedHandSpeedPalms: Double = 0
    private var isPinched: Bool = false
    private var pinchLockStartedAt: Double?
    private var pinchLockedSector: Int?

    // Open-palm swipe-down dismiss, closed-fist dismiss tracking
    private var openPalmStartY: Double?
    private var openPalmStartAt: Double?
    private var fistHoldStartAt: Double?
    private var fistHoldFrames: Int = 0

    // Hand swipe carousel navigator
    private var handSwipeNavigator = HandSwipeNavigator()
    // Two fingers hold the row. After it, the open hand takes the rail back only when it is clearly open.
    public private(set) var steering = SpatialSteering()
    private var steeringOwnsSelection = false
    private var clearlyOpenFrames = 0
    private var lastSectorChangedAt: Double = -.infinity

    // Current tracking output
    public private(set) var snapshot = SpatialEngineSnapshot(isCalibratingNeutral: true)
    private var lastTimestamp: Double?
    private var lastConfidence: Float = 0

    public init(
        sectorCount: Int,
        displayID: String = "main",
        config: MiniBoxSpatialConfig = MiniBoxSpatialConfig(),
        summonedAt: Double = 0,
        isHoldMode: Bool = true
    ) {
        self.sectorCount = max(1, sectorCount)
        self.displayID = displayID
        self.config = config
        self.summonedAt = summonedAt
        self.isHoldMode = isHoldMode
        self.gazeFilter = .gazePreset
        self.handFilter = .handPreset

        if let saved = config.calibrationsByDisplayID[displayID] {
            self.sessionNeutralGaze = (saved.neutralYaw, saved.neutralPitch, saved.neutralIrisX, saved.neutralIrisY)
            self.hasExplicitCalibration = true
        } else {
            self.hasExplicitCalibration = false
        }

        self.steering.perItem = SpatialSteering.perItem(sensitivity: config.handSwipeSensitivity)
        self.snapshot.launcherMode = config.launcherMode
        if config.launcherMode == .handSwipeMenu {
            let startSlot = self.sectorCount > 1 ? self.sectorCount / 2 : 0
            self.snapshot.isCalibratingNeutral = false
            self.snapshot.focusedSector = self.sectorCount > 0 ? startSlot : nil
            let startU = self.sectorCount > 1 ? Double(startSlot) / Double(self.sectorCount - 1) : 0.5
            self.snapshot.handRailPosition = startU
            self.handSwipeNavigator.syncExternalSelection(index: startSlot, sectorCount: self.sectorCount)
        }
    }

    public mutating func updateConfig(_ newConfig: MiniBoxSpatialConfig) {
        let modeChanged = config.launcherMode != newConfig.launcherMode
        config = newConfig
        snapshot.launcherMode = newConfig.launcherMode
        steering.perItem = SpatialSteering.perItem(sensitivity: newConfig.handSwipeSensitivity)
        if modeChanged {
            handSwipeNavigator.reset()
            steering.reset()
            steeringOwnsSelection = false
            snapshot.swipeProgress = 0
            snapshot.lastSwipeDirection = 0
            snapshot.swipeCooldownActive = false
            snapshot.handNormalizedX = 0.5
            snapshot.swipeDisplacementPalms = 0
            snapshot.swipeVelocityPalms = 0
            snapshot.pinchAperture = 1.0
            if newConfig.launcherMode == .handSwipeMenu {
                let startSlot = sectorCount > 1 ? sectorCount / 2 : 0
                snapshot.isCalibratingNeutral = false
                if snapshot.focusedSector == nil, sectorCount > 0 {
                    snapshot.focusedSector = startSlot
                }
                let active = snapshot.focusedSector ?? startSlot
                handSwipeNavigator.syncExternalSelection(index: active, sectorCount: sectorCount)
                snapshot.handRailPosition = handSwipeNavigator.railPosition
            }
        }
    }

    public mutating func setFocusedSector(_ sector: Int?) {
        if let sector, sector >= 0, sector < sectorCount {
            snapshot.focusedSector = sector
            lastSectorChangedAt = lastTimestamp ?? summonedAt
            handSwipeNavigator.syncExternalSelection(index: sector, sectorCount: sectorCount)
            snapshot.handRailPosition = handSwipeNavigator.railPosition
        } else if sector == nil {
            snapshot.focusedSector = nil
        }
    }

    /// Switches cleanly between dock layers (e.g. 8 MiniBox actions <-> 9 Mac controls)
    /// without resetting camera calibration or the hand anchor.
    public mutating func setSectorCount(_ newCount: Int, focused: Int? = nil) {
        sectorCount = max(1, newCount)
        let resolvedFocus: Int?
        if let focused {
            resolvedFocus = max(0, min(sectorCount - 1, focused))
        } else if config.launcherMode == .handSwipeMenu {
            resolvedFocus = sectorCount > 1 ? sectorCount / 2 : 0
        } else if let existing = snapshot.focusedSector {
            resolvedFocus = max(0, min(sectorCount - 1, existing))
        } else {
            resolvedFocus = nil
        }
        snapshot.focusedSector = resolvedFocus
        if config.launcherMode == .handSwipeMenu, let resolvedFocus {
            handSwipeNavigator.syncExternalSelection(index: resolvedFocus, sectorCount: sectorCount)
            snapshot.handRailPosition = handSwipeNavigator.railPosition
        }
        snapshot.swipeProgress = 0
        snapshot.pinchProgress = 0
        snapshot.dwellProgress = 0
        snapshot.pinchTargetLocked = false
        snapshot.dismissProgress = 0
        snapshot.activeGestureLabel = nil
        pinchLockedSector = nil
        pinchLockStartedAt = nil
        lastSectorChangedAt = lastTimestamp ?? summonedAt
    }

    /// Requires a clean pinch release and open re-arm before another repeatable Mac control can fire.
    public mutating func resetAfterRepeatableFire() {
        isPinchArmed = false
        openHandStreak = 0
        pinchStreak = 0
        pinchClosedSince = nil
        pinchLockedSector = nil
        pinchLockStartedAt = nil
        snapshot.pinchProgress = 0
        snapshot.pinchTargetLocked = false
    }

    public mutating func step(sample: SpatialTrackingSample) -> (event: SpatialEngineEvent, snapshot: SpatialEngineSnapshot) {
        if config.launcherMode == .handSwipeMenu {
            return stepHandSwipeMenu(sample: sample)
        }
        snapshot.launcherMode = .gazeOrbit
        let now = sample.timestamp
        let dt = lastTimestamp.map { max(1.0 / 240.0, min(0.15, now - $0)) } ?? (1.0 / 60.0)
        lastTimestamp = now

        let previousSector = snapshot.focusedSector

        // 1. Evaluate Hand presence, open->close arming, stability guard & open-palm dismiss on EVERY frame
        let handEval = evaluateHandControlAndPinch(hand: sample.hand, now: now)

        // 2. Eye-Gaze Path (Primary selector whenever face is tracked — gaze highlights, hand pinch confirms)
        if let face = sample.face, face.confidence >= 0.50 {
            if firstFaceTimestamp == nil {
                firstFaceTimestamp = now
            }
            let faceElapsed = now - (firstFaceTimestamp ?? now)
            let isCalibratingWindow = !hasExplicitCalibration && faceElapsed < 0.24 && gazeNeutralAccumulator.count < 4
            if face.eyeOpenRatio >= 0.13 && (isCalibratingWindow || sessionNeutralGaze == nil) {
                gazeNeutralAccumulator.append((face.yawRadians, face.pitchRadians, face.irisOffsetX, face.irisOffsetY))
                let count = Double(gazeNeutralAccumulator.count)
                let avgYaw = gazeNeutralAccumulator.map(\.yaw).reduce(0, +) / count
                let avgPitch = gazeNeutralAccumulator.map(\.pitch).reduce(0, +) / count
                let avgIX = gazeNeutralAccumulator.map(\.ix).reduce(0, +) / count
                let avgIY = gazeNeutralAccumulator.map(\.iy).reduce(0, +) / count
                sessionNeutralGaze = (avgYaw, avgPitch, avgIX, avgIY)

                eyeOpenNeutralAccumulator.append(face.eyeOpenRatio)
                let openMean = eyeOpenNeutralAccumulator.reduce(0, +) / Double(eyeOpenNeutralAccumulator.count)
                neutralEyeOpenRatio = min(0.45, max(0.18, openMean))
            }

            let calibrating = !hasExplicitCalibration && faceElapsed < 0.18 && gazeNeutralAccumulator.count < 3
            snapshot.isCalibratingNeutral = calibrating
            snapshot.hasPupils = face.hasPupils

            // Adaptive blink threshold prevents downward gaze eyelid droop from triggering blink freeze
            let blinkThreshold = min(0.125, max(0.085, neutralEyeOpenRatio * 0.45))

            // Involuntary Blink Freeze: hold previous open-eye vector for blinks < 180ms
            let rawVector: CGPoint
            if face.eyeOpenRatio < blinkThreshold {
                if blinkStartedAt == nil { blinkStartedAt = now }
                if let held = lastOpenGazeRaw, (now - (blinkStartedAt ?? now)) < 0.18 {
                    rawVector = held
                } else {
                    rawVector = lastOpenGazeRaw ?? .zero
                }
            } else {
                blinkStartedAt = nil
                let neutral = sessionNeutralGaze ?? (0, 0, 0, 0)
                let dYaw = face.yawRadians - neutral.yaw
                let dPitch = face.pitchRadians - neutral.pitch
                let dIrisX = face.irisOffsetX - neutral.ix
                let dIrisY = face.irisOffsetY - neutral.iy

                let cal = config.calibrationsByDisplayID[displayID]
                let gainX = (cal?.gainX ?? 1.0) * config.gazeSensitivity
                let gainY = (cal?.gainY ?? 1.0) * config.gazeSensitivity

                let headX = dYaw / 0.14
                let headY = dPitch / 0.10
                let x: Double
                let y: Double
                if face.hasPupils {
                    x = (headX * 0.60 + dIrisX * 0.70) * config.horizontalSign * gainX
                    y = (headY * 0.72 + dIrisY * 0.52) * config.verticalSign * gainY
                } else {
                    x = (headX * 1.05) * config.horizontalSign * gainX
                    y = (headY * 1.05) * config.verticalSign * gainY
                }

                snapshot.rawYawRadians = dYaw
                snapshot.rawPitchRadians = dPitch
                snapshot.rawIrisX = dIrisX
                snapshot.rawIrisY = dIrisY

                rawVector = applyResponseCurve(CGPoint(
                    x: max(-1.35, min(1.35, x)),
                    y: max(-1.35, min(1.35, y))
                ))
                lastOpenGazeRaw = rawVector
            }

            let filtered = gazeFilter.filter(rawVector, timestamp: now)
            let resolved = calibrating ? nil : resolveSector(for: filtered, current: previousSector)
            let nextSector = resolvePinchLockedSector(
                resolved: resolved,
                previousSector: previousSector,
                pinchProgress: handEval.pinchProgress,
                calibrating: calibrating,
                now: now
            )

            snapshot.modality = .gaze
            snapshot.filteredVector = filtered
            snapshot.focusedSector = nextSector
            snapshot.confidence = face.confidence
            snapshot.handDetected = handEval.handActive
            snapshot.isPinchArmed = isPinchArmed
            snapshot.pinchProgress = handEval.pinchProgress
            snapshot.pinchAperture = handEval.pinchAperture
            snapshot.isPinched = isPinched
            snapshot.dismissProgress = handEval.dismissProgress
            snapshot.activeGestureLabel = handEval.activeGestureLabel
            lastConfidence = face.confidence

            if handEval.dismissFired {
                return (.dismiss, snapshot)
            }
            if handEval.pinchFired, let target = nextSector {
                isPinched = true
                snapshot.isPinched = true
                snapshot.pinchProgress = 1.0
                snapshot.dwellProgress = 0
                return (.fire(target, .pinch), snapshot)
            }

            if handEval.dismissProgress > 0 {
                return (previousSector != nextSector ? .sectorChanged(nextSector) : .none, snapshot)
            }

            let dwellResult = advanceDwell(dt: dt, previousSector: previousSector, nextSector: nextSector)
            return (dwellResult, snapshot)
        }

        // 3. Hand-Only Tracking Fallback (when no face is present in frame)
        if handEval.handActive, let hand = sample.hand {
            let control = hand.controlPoint
            if sessionHandAnchor == nil {
                handNeutralAccumulator.append(control)
                if handNeutralAccumulator.count >= 2 || (handLockedAt.map { now - $0 >= 0.08 } ?? false) {
                    let count = CGFloat(handNeutralAccumulator.count)
                    let sum = handNeutralAccumulator.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
                    sessionHandAnchor = CGPoint(x: sum.x / count, y: sum.y / count)
                }
            }

            let anchor = sessionHandAnchor ?? control
            let gain = CGFloat(4.6 * config.handSensitivity)
            let rawVec = CGPoint(
                x: max(-1.35, min(1.35, (control.x - anchor.x) * gain * CGFloat(config.horizontalSign))),
                y: max(-1.35, min(1.35, (control.y - anchor.y) * gain * CGFloat(config.verticalSign)))
            )
            let shaped = applyResponseCurve(rawVec)
            let filtered = handFilter.filter(shaped, timestamp: now)
            let resolved = resolveSector(for: filtered, current: previousSector)
            let nextSector = resolvePinchLockedSector(
                resolved: resolved,
                previousSector: previousSector,
                pinchProgress: handEval.pinchProgress,
                calibrating: false,
                now: now
            )

            snapshot.modality = .hand
            snapshot.filteredVector = filtered
            snapshot.focusedSector = nextSector
            snapshot.isCalibratingNeutral = false
            snapshot.confidence = hand.confidence
            snapshot.hasPupils = false
            snapshot.handDetected = true
            snapshot.isPinchArmed = isPinchArmed
            snapshot.pinchProgress = handEval.pinchProgress
            snapshot.pinchAperture = handEval.pinchAperture
            snapshot.isPinched = isPinched
            snapshot.dismissProgress = handEval.dismissProgress
            snapshot.activeGestureLabel = handEval.activeGestureLabel
            lastConfidence = hand.confidence

            if handEval.dismissFired {
                return (.dismiss, snapshot)
            }
            if handEval.pinchFired, let target = nextSector {
                isPinched = true
                snapshot.isPinched = true
                snapshot.pinchProgress = 1.0
                snapshot.dwellProgress = 0
                return (.fire(target, .pinch), snapshot)
            }

            if handEval.dismissProgress > 0 {
                return (previousSector != nextSector ? .sectorChanged(nextSector) : .none, snapshot)
            }

            let dwellResult = advanceDwell(dt: dt, previousSector: previousSector, nextSector: nextSector)
            return (dwellResult, snapshot)
        }

        // 4. No usable sensor frame: decay dwell gently instead of snapping
        snapshot.modality = .none
        snapshot.isPinched = false
        snapshot.handDetected = false
        snapshot.isPinchArmed = false
        snapshot.pinchProgress = 0
        snapshot.pinchTargetLocked = false
        snapshot.dismissProgress = 0
        snapshot.activeGestureLabel = nil
        snapshot.hasPupils = false
        snapshot.confidence = max(0, lastConfidence * 0.85)
        lastConfidence = snapshot.confidence
        snapshot.dwellProgress = max(0, snapshot.dwellProgress - dt * 3.5)
        return (.none, snapshot)
    }

    private mutating func stepHandSwipeMenu(sample: SpatialTrackingSample) -> (event: SpatialEngineEvent, snapshot: SpatialEngineSnapshot) {
        let now = sample.timestamp
        _ = lastTimestamp.map { max(1.0 / 240.0, min(0.15, now - $0)) }
        lastTimestamp = now

        if snapshot.focusedSector == nil, sectorCount > 0 {
            let startSlot = sectorCount > 1 ? sectorCount / 2 : 0
            snapshot.focusedSector = startSlot
            handSwipeNavigator.syncExternalSelection(index: startSlot, sectorCount: sectorCount)
        }

        let currentSlot = max(0, min(max(0, sectorCount - 1), snapshot.focusedSector ?? 0))
        let usableHand: SpatialHandSample?
        if let rawHand = sample.hand, rawHand.confidence >= 0.32, rawHand.isUprightActivePose {
            usableHand = rawHand
        } else {
            usableHand = nil
        }

        let handEval = evaluateHandControlAndPinch(hand: usableHand, now: now)
        let freezeForPinch = isPinched || (isPinchArmed && handEval.pinchProgress >= 0.22)
        let isClosing = usableHand.map { $0.hasPinchTips && $0.pinchRatio < config.pinchEnterRatio + 0.22 } ?? false
        let fingers = usableHand?.twoFingers ?? (steering.isActive ? usableHand?.raisedFingers : nil)
        steering.observe(
            fingers,
            hold: freezeForPinch || isClosing,
            at: now,
            capturedAt: sample.capturedAt
        )
        releaseRailAfterSteering(hand: usableHand, currentSlot: currentSlot)
        let freezeRail = freezeForPinch || steeringOwnsSelection
            || usableHand?.raisedFingers != nil || (usableHand?.isClosedFist ?? false)

        let railRes = handSwipeNavigator.stepRail(
            handX: usableHand.map { Double($0.swipeAnchor.x) },
            palmScale: usableHand?.palmScale ?? 0.14,
            timestamp: now,
            sensitivity: config.handSwipeSensitivity,
            invertX: config.invertHandSwipeX,
            currentIndex: currentSlot,
            sectorCount: sectorCount,
            freezeForPinch: freezeRail
        )

        var emittedEvent: SpatialEngineEvent = .none
        if handEval.dismissFired {
            emittedEvent = .dismiss
        } else if railRes.stepDelta != 0, sectorCount > 0 {
            snapshot.focusedSector = railRes.nextIndex
            snapshot.lastSwipeDirection = railRes.stepDelta >= 0 ? 1 : -1
            lastSectorChangedAt = now
            emittedEvent = .sectorChanged(railRes.nextIndex)
        } else if handEval.pinchFired, let target = snapshot.focusedSector {
            isPinched = true
            emittedEvent = .fire(target, .pinch)
        }

        let confidence = usableHand?.confidence ?? max(0, lastConfidence * 0.85)
        lastConfidence = confidence

        snapshot.launcherMode = .handSwipeMenu
        snapshot.modality = railRes.isTracking ? .hand : .none
        snapshot.handDetected = railRes.isTracking
        snapshot.isPinchArmed = isPinchArmed
        snapshot.isPinched = isPinched
        if case .fire = emittedEvent {
            snapshot.pinchProgress = 1.0
        } else {
            snapshot.pinchProgress = handEval.pinchProgress
        }
        snapshot.pinchAperture = handEval.pinchAperture
        snapshot.pinchTargetLocked = freezeForPinch && !isPinched
        snapshot.dismissProgress = handEval.dismissProgress
        snapshot.activeGestureLabel = handEval.activeGestureLabel
        snapshot.isCalibratingNeutral = false
        snapshot.hasPupils = false
        snapshot.confidence = confidence
        snapshot.dwellProgress = 0
        snapshot.swipeProgress = railRes.progress
        snapshot.handRailPosition = railRes.railPosition
        snapshot.swipeCooldownActive = false
        snapshot.swipeVelocityX = handSwipeNavigator.velocityX
        snapshot.swipeDisplacementX = handSwipeNavigator.displacementX
        snapshot.handNormalizedX = handSwipeNavigator.smoothedX
        snapshot.swipeDisplacementPalms = handSwipeNavigator.displacementPalms
        snapshot.swipeVelocityPalms = railRes.velocityPalms
        snapshot.filteredVector = CGPoint(x: railRes.progress, y: 0)
        snapshot.steering = steering.reading

        return (emittedEvent, snapshot)
    }

    /// The rail follows the open hand 1:1, so it must not see the half-closed hand that comes after two fingers:
    /// the chosen item would jump just before the pinch.
    private mutating func releaseRailAfterSteering(hand: SpatialHandSample?, currentSlot: Int) {
        if steering.isActive {
            steeringOwnsSelection = true
            clearlyOpenFrames = 0
            return
        }
        guard steeringOwnsSelection else { return }
        let isClearlyOpen = (hand?.isOpenPalm ?? false) && (hand?.pinchRatio ?? 0) > 0.58
        clearlyOpenFrames = isClearlyOpen ? clearlyOpenFrames + 1 : 0
        guard clearlyOpenFrames >= 6 || !handSwipeNavigator.isTrackingHand else { return }
        steeringOwnsSelection = false
        handSwipeNavigator.syncExternalSelection(index: currentSlot, sectorCount: sectorCount)
    }

    /// Display-rate part of the two-finger steering. Call it on every display frame with the time that frame is shown.
    public mutating func steer(to now: Double) -> (event: SpatialEngineEvent, snapshot: SpatialEngineSnapshot) {
        guard config.launcherMode == .handSwipeMenu else { return (.none, snapshot) }
        let current = snapshot.focusedSector ?? sectorCount / 2
        let isFirst = current <= 0, isLast = current >= sectorCount - 1
        steering.canGoRight = config.invertHandSwipeX ? !isFirst : !isLast
        steering.canGoLeft = config.invertHandSwipeX ? !isLast : !isFirst
        let step = steering.advance(to: now)
        snapshot.steering = steering.reading
        guard let step, step.axis == .horizontal, !isPinched, sectorCount > 1 else { return (.none, snapshot) }
        let next = max(0, min(sectorCount - 1, current + (config.invertHandSwipeX ? -step.sign : step.sign)))
        snapshot.lastSwipeDirection = next >= current ? 1 : -1
        guard next != current else { return (.none, snapshot) }
        snapshot.focusedSector = next
        lastSectorChangedAt = now
        handSwipeNavigator.syncExternalSelection(index: next, sectorCount: sectorCount)
        snapshot.handRailPosition = handSwipeNavigator.railPosition
        return (.sectorChanged(next), snapshot)
    }

    /// The big panel steers in four ways and owns its own selection: the engine only reads the hand.
    public mutating func useFourWaySteering() { steering.usesVertical = true }

    /// Like `steer`, for a surface that moves its own selection.
    public mutating func steerFreely(to now: Double) -> SpatialSteering.Step? {
        let step = steering.advance(to: now)
        snapshot.steering = steering.reading
        guard let step, !isPinched else { return nil }
        // The hand settles after a step before a pinch counts.
        lastSectorChangedAt = now
        guard step.axis == .horizontal, config.invertHandSwipeX else { return step }
        return SpatialSteering.Step(axis: step.axis, sign: -step.sign)
    }

    /// Advances display-rate dwell interpolation between camera frames without re-stepping One-Euro or streaks.
    public mutating func advanceDwellTick(dt rawDt: Double) -> (event: SpatialEngineEvent, snapshot: SpatialEngineSnapshot) {
        let dt = max(1.0 / 240.0, min(0.05, rawDt))
        if config.launcherMode == .handSwipeMenu {
            // Carousel elasticity & progress decay are spring-interpolated in the SwiftUI display layer
            // without fighting camera-rate progress between frames.
            return (.none, snapshot)
        }
        guard snapshot.modality != .none, !snapshot.isCalibratingNeutral else {
            snapshot.dwellProgress = max(0, snapshot.dwellProgress - dt * 3.5)
            return (.none, snapshot)
        }
        let ev = advanceDwell(dt: dt, previousSector: snapshot.focusedSector, nextSector: snapshot.focusedSector)
        return (ev, snapshot)
    }

    public mutating func handleShortcutRelease(at now: Double) -> SpatialEngineEvent {
        let heldSeconds = now - summonedAt
        if config.holdReleaseEnabled && isHoldMode && heldSeconds >= 0.22, let sector = snapshot.focusedSector {
            isHoldMode = false
            return .fire(sector, .holdRelease)
        }
        isHoldMode = false
        return .none
    }

    public mutating func resetNeutralPoseFromCurrent(face: SpatialFaceSample?) {
        guard let face else { return }
        sessionNeutralGaze = (face.yawRadians, face.pitchRadians, face.irisOffsetX, face.irisOffsetY)
        gazeNeutralAccumulator.removeAll(keepingCapacity: true)
        eyeOpenNeutralAccumulator.removeAll(keepingCapacity: true)
        firstFaceTimestamp = lastTimestamp
        neutralEyeOpenRatio = min(0.45, max(0.18, face.eyeOpenRatio))
        gazeFilter.reset()
        lastOpenGazeRaw = .zero
        snapshot.filteredVector = .zero
        snapshot.focusedSector = nil
        snapshot.dwellProgress = 0
        snapshot.isCalibratingNeutral = false
        snapshot.rawYawRadians = 0
        snapshot.rawPitchRadians = 0
        snapshot.rawIrisX = 0
        snapshot.rawIrisY = 0
    }

    public func currentCalibrationRecord(existingGainX: Double = 1.0, existingGainY: Double = 1.0) -> SpatialDisplayCalibration? {
        guard let neutral = sessionNeutralGaze else { return nil }
        return SpatialDisplayCalibration(
            displayID: displayID,
            neutralYaw: neutral.yaw,
            neutralPitch: neutral.pitch,
            neutralIrisX: neutral.ix,
            neutralIrisY: neutral.iy,
            gainX: existingGainX,
            gainY: existingGainY
        )
    }

    // MARK: - Helpers

    private struct HandEvalResult: Sendable {
        let handActive: Bool
        let pinchFired: Bool
        let dismissFired: Bool
        let pinchProgress: Double
        let pinchAperture: Double
        let dismissProgress: Double
        let activeGestureLabel: String?
    }

    private mutating func evaluateHandControlAndPinch(
        hand: SpatialHandSample?,
        now: Double
    ) -> HandEvalResult {
        var handActiveNow = false
        if let hand,
           hand.confidence >= 0.32,
           hand.isUprightActivePose {
            validHandStreak += 1
            lastValidHandAt = now
            if validHandStreak >= 2 {
                if handLockedAt == nil {
                    handLockedAt = now
                    handNeutralAccumulator.removeAll(keepingCapacity: true)
                    sessionHandAnchor = nil
                    handFilter.reset()
                }
                handActiveNow = true
            }
        } else {
            validHandStreak = 0
            fistHoldStartAt = nil
            fistHoldFrames = 0
            openPalmStartY = nil
            openPalmStartAt = nil
            if let lastHand = lastValidHandAt, now - lastHand <= 0.35, handLockedAt != nil {
                // Keep modality alive cleanly across transient blur dropouts.
                return HandEvalResult(
                    handActive: false,
                    pinchFired: false,
                    dismissFired: false,
                    pinchProgress: isPinched ? 1.0 : 0.0,
                    pinchAperture: 1.0,
                    dismissProgress: 0,
                    activeGestureLabel: nil
                )
            } else {
                resetHandClutch()
                return HandEvalResult(
                    handActive: false,
                    pinchFired: false,
                    dismissFired: false,
                    pinchProgress: 0.0,
                    pinchAperture: 1.0,
                    dismissProgress: 0,
                    activeGestureLabel: nil
                )
            }
        }

        guard handActiveNow, let hand else {
            return HandEvalResult(
                handActive: false,
                pinchFired: false,
                dismissFired: false,
                pinchProgress: 0.0,
                pinchAperture: 1.0,
                dismissProgress: 0,
                activeGestureLabel: nil
            )
        }

        let handDt = lastHandTimestamp.map { max(1.0 / 120.0, min(0.15, now - $0)) } ?? (1.0 / 30.0)
        lastHandTimestamp = now
        let palmStep = lastHandPalmCenter.map {
            hypot(Double(hand.palmCenter.x - $0.x), Double(hand.palmCenter.y - $0.y))
        } ?? 0
        lastHandPalmCenter = hand.palmCenter
        let speedPalms = (palmStep / handDt) / max(0.04, hand.palmScale)
        smoothedHandSpeedPalms = smoothedHandSpeedPalms * 0.55 + speedPalms * 0.45

        let pastOpenGrace = (now - summonedAt) >= 0.45 && (handLockedAt.map { now - $0 >= 0.12 } ?? false)

        // Gesture 1: Open-palm swipe-down dismiss (`🖐↓`, works in both .handSwipeMenu and .gazeOrbit).
        var activeDownwardSwipe = false
        if pastOpenGrace && hand.isOpenPalm && hand.pinchRatio > 0.58 {
            let py = Double(hand.palmCenter.y)
            if let startY = openPalmStartY, let startT = openPalmStartAt {
                let dy = py - startY
                if now - startT <= 0.35, dy < -0.18 {
                    openPalmStartY = nil
                    openPalmStartAt = nil
                    pinchStreak = 0
                    pinchClosedSince = nil
                    return HandEvalResult(
                        handActive: true,
                        pinchFired: false,
                        dismissFired: true,
                        pinchProgress: 0.0,
                        pinchAperture: 1.0,
                        dismissProgress: 1.0,
                        activeGestureLabel: L("Fechando…")
                    )
                } else if now - startT > 0.35 || dy > 0.04 {
                    openPalmStartY = py
                    openPalmStartAt = now
                } else if dy <= -0.04 {
                    activeDownwardSwipe = true
                }
            } else {
                openPalmStartY = py
                openPalmStartAt = now
            }
        } else {
            openPalmStartY = nil
            openPalmStartAt = nil
        }

        // Gesture 2: Closed-fist hold (`✊` for 450 ms -> .dismiss). Always suppresses false pinch.
        var dismissProgress = 0.0
        var activeGestureLabel: String?
        if hand.isClosedFist {
            pinchStreak = 0
            pinchClosedSince = nil
            isPinchArmed = false
            openHandStreak = 0
            if pastOpenGrace && speedPalms <= 1.25 {
                fistHoldFrames += 1
                if fistHoldStartAt == nil {
                    fistHoldStartAt = now
                }
                let elapsed = now - (fistHoldStartAt ?? now)
                dismissProgress = min(1.0, elapsed / 0.45)
                activeGestureLabel = L("Fechando…")
                if elapsed >= 0.45 && fistHoldFrames >= 4 {
                    fistHoldStartAt = nil
                    fistHoldFrames = 0
                    return HandEvalResult(
                        handActive: true,
                        pinchFired: false,
                        dismissFired: true,
                        pinchProgress: 0.0,
                        pinchAperture: 1.0,
                        dismissProgress: 1.0,
                        activeGestureLabel: L("Fechando…")
                    )
                }
            } else {
                fistHoldStartAt = nil
                fistHoldFrames = 0
            }
        } else {
            fistHoldStartAt = nil
            fistHoldFrames = 0
        }

        // Never charge pinch while a fist or an active downward swipe is present.
        if hand.isClosedFist || activeDownwardSwipe {
            pinchStreak = 0
            pinchClosedSince = nil
            return HandEvalResult(
                handActive: true,
                pinchFired: false,
                dismissFired: false,
                pinchProgress: 0.0,
                pinchAperture: 1.0,
                dismissProgress: dismissProgress,
                activeGestureLabel: activeGestureLabel
            )
        }

        // Shield 1: Reject blurred fingertips and edge-on sideways hands from pinching without breaking rail tracking.
        guard hand.hasPinchTips && hand.palmFrontality >= 0.24 else {
            pinchStreak = 0
            pinchClosedSince = nil
            return HandEvalResult(
                handActive: true,
                pinchFired: false,
                dismissFired: false,
                pinchProgress: isPinched ? 1.0 : 0.0,
                pinchAperture: 1.0,
                dismissProgress: dismissProgress,
                activeGestureLabel: activeGestureLabel
            )
        }

        let ratio = hand.pinchRatio
        let armedOpenRatio = max(0.54, config.pinchReleaseRatio + 0.06)
        let aperture = max(0.0, min(1.0, (ratio - config.pinchEnterRatio) / max(0.12, armedOpenRatio - config.pinchEnterRatio)))

        if isPinched {
            if ratio > config.pinchReleaseRatio {
                isPinched = false
                pinchStreak = 0
                pinchClosedSince = nil
                openHandStreak = 1
                isPinchArmed = false
            } else {
                return HandEvalResult(
                    handActive: true,
                    pinchFired: false,
                    dismissFired: false,
                    pinchProgress: 1.0,
                    pinchAperture: aperture,
                    dismissProgress: dismissProgress,
                    activeGestureLabel: activeGestureLabel
                )
            }
        }

        // Shield 2: Require clearly open fingers across >= 3 consecutive frames before arming pinch.
        if !isPinchArmed {
            // With two fingers up, the thumb can rest close to them: an extended index finger is already open.
            if ratio >= armedOpenRatio || (hand.twoFingers != nil && ratio > config.pinchReleaseRatio) {
                openHandStreak += 1
                if openHandStreak >= 3 {
                    isPinchArmed = true
                }
            } else {
                openHandStreak = 0
            }
            pinchStreak = 0
            pinchClosedSince = nil
            return HandEvalResult(
                handActive: true,
                pinchFired: false,
                dismissFired: false,
                pinchProgress: 0.0,
                pinchAperture: aperture,
                dismissProgress: dismissProgress,
                activeGestureLabel: activeGestureLabel
            )
        }

        // Shields 3, 4 & 5: Opening grace (>= 450ms), post-switch settle (>= 180ms), and still-hand velocity gate.
        let pastSwitchSettle = config.launcherMode != .handSwipeMenu || (now - lastSectorChangedAt) >= 0.18
        let handSteady = speedPalms <= 1.15 && smoothedHandSpeedPalms <= 1.05

        guard pastOpenGrace && pastSwitchSettle && handSteady else {
            pinchStreak = 0
            pinchClosedSince = nil
            return HandEvalResult(
                handActive: true,
                pinchFired: false,
                dismissFired: false,
                pinchProgress: 0.0,
                pinchAperture: aperture,
                dismissProgress: dismissProgress,
                activeGestureLabel: activeGestureLabel
            )
        }

        // Shield 6: Deliberate 240ms continuous closed hold across >= 4 frames.
        if ratio <= config.pinchEnterRatio {
            pinchStreak += 1
            if pinchClosedSince == nil {
                pinchClosedSince = now
            }
            let closedElapsed = now - (pinchClosedSince ?? now)
            let holdFrac = max(0.0, min(1.0, closedElapsed / 0.24))
            let progress = min(1.0, 0.22 + 0.78 * holdFrac)
            if closedElapsed >= 0.24 && pinchStreak >= 4 {
                return HandEvalResult(
                    handActive: true,
                    pinchFired: true,
                    dismissFired: false,
                    pinchProgress: 1.0,
                    pinchAperture: aperture,
                    dismissProgress: dismissProgress,
                    activeGestureLabel: activeGestureLabel
                )
            }
            return HandEvalResult(
                handActive: true,
                pinchFired: false,
                dismissFired: false,
                pinchProgress: progress,
                pinchAperture: aperture,
                dismissProgress: dismissProgress,
                activeGestureLabel: activeGestureLabel
            )
        } else {
            pinchStreak = 0
            pinchClosedSince = nil
            let span = max(0.12, armedOpenRatio - config.pinchEnterRatio)
            let approach = max(0.0, min(0.18, ((armedOpenRatio - ratio) / span) * 0.18))
            return HandEvalResult(
                handActive: true,
                pinchFired: false,
                dismissFired: false,
                pinchProgress: approach,
                pinchAperture: aperture,
                dismissProgress: dismissProgress,
                activeGestureLabel: activeGestureLabel
            )
        }
    }

    private mutating func resolvePinchLockedSector(
        resolved: Int?,
        previousSector: Int?,
        pinchProgress: Double,
        calibrating: Bool,
        now: Double
    ) -> Int? {
        if isPinchArmed && pinchProgress >= 0.22 && !calibrating {
            if pinchLockedSector == nil, let lockTarget = previousSector ?? resolved {
                pinchLockedSector = lockTarget
                pinchLockStartedAt = now
            }
            if let locked = pinchLockedSector, let started = pinchLockStartedAt, now - started <= 0.55 {
                snapshot.pinchTargetLocked = true
                return locked
            }
        }
        pinchLockedSector = nil
        pinchLockStartedAt = nil
        snapshot.pinchTargetLocked = false
        return resolved
    }

    private mutating func resetHandClutch() {
        validHandStreak = 0
        lastValidHandAt = nil
        handLockedAt = nil
        handNeutralAccumulator.removeAll(keepingCapacity: true)
        sessionHandAnchor = nil
        openHandStreak = 0
        isPinchArmed = false
        pinchStreak = 0
        pinchClosedSince = nil
        lastHandPalmCenter = nil
        lastHandTimestamp = nil
        smoothedHandSpeedPalms = 0
        isPinched = false
        pinchLockedSector = nil
        pinchLockStartedAt = nil
        openPalmStartY = nil
        openPalmStartAt = nil
        fistHoldStartAt = nil
        fistHoldFrames = 0
    }

    private mutating func advanceDwell(dt: Double, previousSector: Int?, nextSector: Int?) -> SpatialEngineEvent {
        if config.dwellDurationMs <= 0 || isHoldMode {
            snapshot.dwellProgress = 0
            return previousSector != nextSector ? .sectorChanged(nextSector) : .none
        }

        guard let nextSector else {
            snapshot.dwellProgress = max(0, snapshot.dwellProgress - dt * 3.5)
            return previousSector != nil ? .sectorChanged(nil) : .none
        }

        if previousSector != nextSector {
            snapshot.dwellProgress = 0
            return .sectorChanged(nextSector)
        }

        let dwellSeconds = Double(config.dwellDurationMs) / 1000.0
        snapshot.dwellProgress = min(1.0, snapshot.dwellProgress + dt / max(0.15, dwellSeconds))
        if snapshot.dwellProgress >= 1.0 {
            snapshot.dwellProgress = 0
            return .fire(nextSector, .dwell)
        }
        return .none
    }

    private func applyResponseCurve(_ vector: CGPoint) -> CGPoint {
        let magnitude = hypot(Double(vector.x), Double(vector.y))
        guard magnitude > 0.0001 else { return .zero }
        let clampedMag = min(1.35, magnitude)
        // Mild non-linear ramp preserves precision near the dead-zone border while reaching outer sectors quickly.
        let shaped = clampedMag <= 1.0 ? pow(clampedMag, 0.92) : clampedMag
        let scale = CGFloat(shaped / magnitude)
        return CGPoint(x: vector.x * scale, y: vector.y * scale)
    }

    /// Maps `(x, y)` (where `+y` is screen-up and `+x` is screen-right) to radial sector `0..<sectorCount`
    /// clockwise from 12 o'clock, enforcing radial dead-zone and angular hysteresis at borders.
    func resolveSector(for vector: CGPoint, current: Int?) -> Int? {
        let radius = hypot(Double(vector.x), Double(vector.y))
        let exitThreshold = current != nil ? max(0.06, config.deadZoneRadius - 0.03) : config.deadZoneRadius
        guard radius >= exitThreshold else { return nil }

        let rawAngle = atan2(Double(vector.x), Double(vector.y))
        let clockwiseFromTop = rawAngle >= 0 ? rawAngle : (rawAngle + 2.0 * Double.pi)
        let sectorWidth = (2.0 * Double.pi) / Double(sectorCount)
        let halfWidth = sectorWidth / 2.0
        let hysteresisRad = (config.angularHysteresisDegrees * Double.pi) / 180.0

        var bestIndex = 0
        var bestDelta = Double.greatestFiniteMagnitude
        for idx in 0..<sectorCount {
            let center = Double(idx) * sectorWidth
            let delta = abs(Self.shortestAngularDelta(clockwiseFromTop, center))
            if delta < bestDelta {
                bestDelta = delta
                bestIndex = idx
            }
        }

        if let current, current >= 0, current < sectorCount, current != bestIndex {
            let currentCenter = Double(current) * sectorWidth
            let currentDelta = abs(Self.shortestAngularDelta(clockwiseFromTop, currentCenter))
            if currentDelta <= halfWidth + hysteresisRad {
                return current
            }
        }

        return bestIndex
    }

    private static func shortestAngularDelta(_ a: Double, _ b: Double) -> Double {
        atan2(sin(a - b), cos(a - b))
    }
}
