import Foundation
import OSLog

// MARK: - Two fingers hold the row

/// Index and middle finger up, read from one camera frame. Lengths are in picture heights, so the camera's shape does not matter.
public struct SpatialTwoFingerPose: Codable, Equatable, Sendable {
    /// 0 is straight up. Positive leans to the right of the person who looks at the screen.
    public let tiltDegrees: Double
    /// Height of the two knuckles in the picture, from 0 (bottom) to 1 (top).
    public let height: Double
    /// Place of the knuckles from left to right.
    public let side: Double
    /// Distance from the knuckles to the two finger tips.
    public let reach: Double
    /// The other two fingers were seen closed.
    public let isCertain: Bool
    /// The lean of each finger. One of them is enough to keep steering when the other one is blurred.
    public let indexTilt: Double?
    public let middleTilt: Double?

    public init(tiltDegrees: Double, height: Double, side: Double = 0, reach: Double, isCertain: Bool = true,
                indexTilt: Double? = nil, middleTilt: Double? = nil) {
        self.tiltDegrees = tiltDegrees
        self.height = height
        self.side = side
        self.reach = max(0.01, reach)
        self.isCertain = isCertain
        self.indexTilt = indexTilt
        self.middleTilt = middleTilt
    }
}

/// The tips of two raised fingers hold the row, like a finger on a trackpad. The hand moves and the row follows; the hand
/// stops and the row stops. Nothing repeats by itself, and where the fingers went up is the item that was already chosen.
///
/// It reads the tips and not the knuckles, so a small turn of the wrist, a sway of the fingers or a short move of the
/// forearm all count, and the arm stays on the desk. One item is about 1.4 cm, ten items about 13 cm.
///
/// The reasons: the open-hand rail asked for about 29 cm, and the lean that repeats by itself ran past
/// the item.
///
/// It has no clock of its own: the camera calls `observe`, the display calls `advance`.
public struct SpatialSteering: Equatable, Sendable {
    public enum Axis: Equatable, Sendable { case horizontal, vertical }

    public struct Step: Equatable, Sendable {
        public let axis: Axis
        /// +1 is right or up. -1 is left or down.
        public let sign: Int
    }

    public enum Phase: Equatable, Sendable {
        /// No two fingers.
        case off
        /// Two fingers up, and the hand rests.
        case still
        /// The hand moves and the row follows.
        case moving
        /// The pose is not clear, or the fingers start to pinch. The item is kept, and nothing moves.
        case held
    }

    public enum Limit {
        /// Part of an item the hand must pass before the next one is chosen.
        public static let edge = 0.66
        /// The same after a rest: an item that was reached holds a little firmer.
        public static let restingEdge = 1.0
        /// A camera frame older than this is not a hand any more.
        public static let staleAfter = 0.15
        /// A short gap keeps the hold, so that a blurred moment does not ask the person to start again.
        public static let keepHold = 0.6
        /// After a longer gap the hand is taken where it is now: what it did unseen moves nothing.
        static let unseen = 0.3
        /// A shorter gap does not even change the sign on the screen.
        static let quietGap = 0.12
        static let framesToStart = 3
        /// The other fingers were not seen closed: the same pose must last longer.
        static let doubtfulFramesToStart = 8
        static let steadyDegrees = 7.0
        /// The fingers finish going up. That is not a move.
        static let settle = 0.12
        static let fingersDisagree = 4.0
        /// Speeds in finger lengths per second.
        static let resting = 0.5
        static let restsAfter = 0.3
        static let sinking = 0.25
        static let sinkTime = 1.2
        /// One direction must be this much quicker than the other one to count.
        static let otherAxis = 1.3
    }

    /// Finger lengths (knuckle to tip) for one item. The reach setting of the strip changes it.
    public var perItem: Double
    /// Four directions, for the big panel. Its pieces are large, so each asks for a longer move.
    public var usesVertical: Bool
    /// The row ends here: a hand that goes on past the end does not have to come all the way back.
    public var canGoRight = true
    public var canGoLeft = true

    public private(set) var phase: Phase = .off
    public private(set) var axis: Axis?
    public private(set) var sign = 0
    /// Measured answers of this session. A lost hand does not clear them.
    public private(set) var times = SpatialResponseTimes()

    private var anchor: SpatialTwoFingerPose?
    private var startedAt = 0.0
    private var starting: [SpatialTwoFingerPose] = []
    private var horizontal = Track()
    private var vertical = Track()
    private var lastPoseAt: Double?
    private var lastCapturedAt = 0.0
    private var lastFrameAt: Double?
    private var lastStepAt = -Double.infinity
    private var isClear = false
    private var isHolding = false

    public init(perItem: Double = 0.2, usesVertical: Bool = false) {
        self.perItem = perItem
        self.usesVertical = usesVertical
    }

    /// 0.5 is the normal reach. A higher sensitivity asks for a shorter move.
    public static func perItem(sensitivity: Double) -> Double {
        0.26 - 0.12 * min(1, max(0.05, sensitivity))
    }

    /// True while the two fingers own the selection.
    public var isActive: Bool { phase != .off }
    public var isMoving: Bool { phase == .moving }

    public mutating func reset() {
        let kept = times
        self = SpatialSteering(perItem: perItem, usesVertical: usesVertical)
        times = kept
    }

    public var reading: Reading {
        Reading(phase: phase, x: horizontal.part, y: vertical.part, axis: axis, sign: sign)
    }

    /// What the screen shows about the steering.
    public struct Reading: Equatable, Sendable {
        public var phase: Phase = .off
        /// How near the next item is, from -1 to 1 on each axis.
        public var x = 0.0
        public var y = 0.0
        public var axis: Axis?
        public var sign = 0

        public init(phase: Phase = .off, x: Double = 0, y: Double = 0, axis: Axis? = nil, sign: Int = 0) {
            self.phase = phase
            self.x = x
            self.y = y
            self.axis = axis
            self.sign = sign
        }
    }

    // MARK: Camera

    /// One direction of the hand: where the smoothed tips are, and how far that is from the chosen item.
    private struct Track: Equatable, Sendable {
        /// In finger lengths.
        var place = 0.0
        var speed = 0.0
        /// In items, from the chosen one.
        var offset = 0.0
        var movedAt = 0.0
        /// When the picture was taken that first showed the hand past the edge.
        var passedAt: Double?

        var part: Double { max(-1, min(1, offset / Limit.edge)) }

        func edge(at now: Double) -> Double { now - movedAt > Limit.restsAfter ? Limit.restingEdge : Limit.edge }

        mutating func jump(to raw: Double) {
            place = raw
            speed = 0
            passedAt = nil
        }

        /// A smoother that lets go when the hand is quick (one-euro filter). Returns the move in finger lengths.
        mutating func follow(_ raw: Double, after dt: Double) -> Double {
            func part(_ hertz: Double) -> Double { 1 / (1 + 1 / (2 * .pi * hertz * dt)) }
            speed += ((raw - place) / dt - speed) * part(2)
            let move = (raw - place) * part(1.3 + 6 * abs(speed))
            place += move
            return move
        }
    }

    /// One camera frame. `hold` keeps the item and stops the steps, for example while the fingers close to pinch.
    public mutating func observe(_ pose: SpatialTwoFingerPose?, hold: Bool = false, at time: Double, capturedAt: Double? = nil) {
        lastFrameAt = time
        let captured = capturedAt ?? time
        guard let pose else {
            starting.removeAll(keepingCapacity: true)
            isClear = false
            return
        }
        guard anchor != nil else {
            start(pose, at: time, capturedAt: captured, hold: hold)
            return
        }
        let gap = captured - lastCapturedAt, wasHolding = isHolding, raw = tips(pose)
        lastPoseAt = time
        lastCapturedAt = captured
        isClear = !hold
        isHolding = hold
        guard !hold, !wasHolding, gap <= Limit.unseen, time - startedAt > Limit.settle else {
            horizontal.jump(to: raw.x)
            vertical.jump(to: raw.y)
            // What was on its way when the pinch began must not come after it.
            if hold { horizontal.offset = max(-0.3, min(0.3, horizontal.offset)); vertical.offset = max(-0.3, min(0.3, vertical.offset)) }
            return
        }
        let dt = max(1.0 / 120, gap)
        let x = horizontal.follow(raw.x, after: dt), y = vertical.follow(raw.y, after: dt)
        let across = abs(horizontal.speed), along = usesVertical ? abs(vertical.speed) : 0
        add(x, raw: raw.x, counts: across * Limit.otherAxis >= along, to: \.horizontal, dt: dt, at: time, captured: captured)
        if usesVertical { add(y, raw: raw.y, counts: along > across * Limit.otherAxis, to: \.vertical, dt: dt, at: time, captured: captured) }
        if !canGoRight { horizontal.offset = min(0, horizontal.offset) }
        if !canGoLeft { horizontal.offset = max(0, horizontal.offset) }
    }

    private mutating func add(_ move: Double, raw: Double, counts: Bool, to track: WritableKeyPath<Self, Track>, dt: Double, at time: Double, captured: Double) {
        let size = max(0.02, perItem) * (usesVertical ? 1.7 : 1)
        if counts { self[keyPath: track].offset += move / size }
        let now = self[keyPath: track]
        if abs(now.speed) > Limit.resting { self[keyPath: track].movedAt = time }
        // The arm sinks and turns slowly. The chosen item pulls the hold back to its middle.
        if abs(now.speed) < Limit.sinking { self[keyPath: track].offset -= now.offset * min(1, dt / Limit.sinkTime) }
        let seen = now.offset + (raw - now.place) / size
        if abs(seen) <= now.edge(at: time) { self[keyPath: track].passedAt = nil } else if now.passedAt == nil { self[keyPath: track].passedAt = captured }
    }

    /// Where the tips are, in finger lengths from the place where the fingers went up. The length is the one of that moment:
    /// a finger that points at the camera looks shorter, and that is not a move.
    private func tips(_ pose: SpatialTwoFingerPose) -> (x: Double, y: Double) {
        guard let anchor else { return (0, 0) }
        var tilt = pose.tiltDegrees - anchor.tiltDegrees
        let index = pose.indexTilt.flatMap { now in anchor.indexTilt.map { now - $0 } }
        let middle = pose.middleTilt.flatMap { now in anchor.middleTilt.map { now - $0 } }
        if let index, let middle {
            // The index finger bends before a pinch. Then only the part that both fingers do together is a move.
            let mean = (index + middle) / 2, shared = index * middle <= 0 ? 0 : (abs(index) < abs(middle) ? index : middle)
            tilt = mean + (shared - mean) * max(0, min(1, (abs(index - middle) - Limit.fingersDisagree) / 4))
        } else if let one = index ?? middle {
            tilt = one
        }
        return ((pose.side - anchor.side) / anchor.reach + sin(tilt * .pi / 180), (pose.height - anchor.height) / anchor.reach)
    }

    private mutating func start(_ pose: SpatialTwoFingerPose, at time: Double, capturedAt: Double, hold: Bool) {
        guard !hold else {
            starting.removeAll(keepingCapacity: true)
            return
        }
        starting.append(pose)
        if starting.count > Limit.doubtfulFramesToStart { starting.removeFirst() }
        func steady(_ poses: ArraySlice<SpatialTwoFingerPose>) -> Bool {
            let tilts = poses.map(\.tiltDegrees)
            return (tilts.max() ?? 0) - (tilts.min() ?? 0) <= Limit.steadyDegrees
        }
        let recent = starting.suffix(Limit.framesToStart)
        let isClearStart = recent.count == Limit.framesToStart && recent.allSatisfy(\.isCertain) && steady(recent)
        let isLongStart = starting.count == Limit.doubtfulFramesToStart && steady(starting[...])
        guard isClearStart || isLongStart else { return }
        func mean(_ value: (SpatialTwoFingerPose) -> Double?) -> Double? {
            let all = recent.compactMap(value)
            return all.isEmpty ? nil : all.reduce(0, +) / Double(all.count)
        }
        anchor = SpatialTwoFingerPose(
            tiltDegrees: mean(\.tiltDegrees) ?? pose.tiltDegrees, height: mean(\.height) ?? pose.height,
            side: mean(\.side) ?? pose.side, reach: mean(\.reach) ?? pose.reach,
            indexTilt: mean(\.indexTilt), middleTilt: mean(\.middleTilt)
        )
        startedAt = time
        starting.removeAll(keepingCapacity: true)
        horizontal = Track()
        vertical = Track()
        horizontal.movedAt = time
        vertical.movedAt = time
        lastPoseAt = time
        lastCapturedAt = capturedAt
        isClear = true
        isHolding = false
        phase = .still
    }

    // MARK: Display

    /// One display frame. Returns a step when the selection must move. A quick hand gives one step on each frame.
    public mutating func advance(to now: Double) -> Step? {
        guard anchor != nil, let lastPoseAt, let lastFrameAt else { return nil }
        guard now - lastPoseAt <= Limit.keepHold else {
            times.lost += 1
            reset()
            return nil
        }
        guard isClear, now - lastFrameAt <= Limit.staleAfter else {
            if isHolding || now - lastPoseAt > Limit.quietGap { phase = .held }
            return nil
        }
        let next: (Axis, WritableKeyPath<Self, Track>) = abs(vertical.offset) > abs(horizontal.offset) ? (.vertical, \.vertical) : (.horizontal, \.horizontal)
        let track = self[keyPath: next.1]
        guard abs(track.offset) > track.edge(at: now) else {
            let quicker = abs(vertical.speed) > abs(horizontal.speed) && usesVertical ? vertical : horizontal
            phase = now - lastStepAt < 0.25 || abs(quicker.speed) > Limit.resting ? .moving : .still
            if phase == .still { axis = nil; sign = 0 }
            return nil
        }
        let side = track.offset < 0 ? -1 : 1
        self[keyPath: next.1].offset -= Double(side)
        self[keyPath: next.1].movedAt = now
        self[keyPath: next.1].passedAt = nil
        if let passedAt = track.passedAt { times.add(now - passedAt) }
        times.steps += 1
        lastStepAt = now
        axis = next.0
        sign = side
        phase = .moving
        return Step(axis: next.0, sign: side)
    }
}

/// Answers measured from the camera picture that showed the hand past the edge to the display frame that shows the item.
public struct SpatialResponseTimes: Equatable, Sendable {
    public private(set) var answers: [Double] = []
    /// Items moved, and how many times the fingers were lost for so long that the hold ended.
    public internal(set) var steps = 0
    public internal(set) var lost = 0

    public init() {}

    mutating func add(_ seconds: Double) {
        answers.append(max(0, seconds))
        if answers.count > 400 { answers.removeFirst(answers.count - 400) }
    }

    /// One line for the log. It has only counts and times.
    public var summary: String {
        let sorted = answers.sorted()
        func at(_ part: Double) -> Int { Int((sorted[min(sorted.count - 1, Int(Double(sorted.count) * part))] * 1000).rounded()) }
        let times = sorted.isEmpty ? "answer n=0" : "answer n=\(sorted.count) p50=\(at(0.5))ms p95=\(at(0.95))ms max=\(at(1))ms"
        return times + " · steps=\(steps) lost=\(lost)"
    }
}

/// What the log says when a hand session ends: answers, camera rate and delay. Only counts and times, never the
/// picture, the place of the hand or the chosen item.
enum SpatialHandReport {
    static func camera(_ samples: [SpatialTrackingSample], telemetry: SpatialPipelineTelemetry) -> String {
        let delays = samples.compactMap { sample in sample.capturedAt.map { (sample.timestamp - $0) * 1000 } }.sorted()
        func part(_ match: (SpatialTrackingSample) -> Bool) -> Int {
            samples.isEmpty ? 0 : Int((Double(samples.filter(match).count) / Double(samples.count) * 100).rounded())
        }
        let delay = delays.isEmpty ? "?" : "\(Int(delays[delays.count / 2].rounded()))ms"
        return "camera \(Int(telemetry.fps.rounded()))fps · vision p50=\(Int(telemetry.inferenceP50Ms.rounded()))ms "
            + "p95=\(Int(telemetry.inferenceP95Ms.rounded()))ms · delay p50=\(delay) · hand=\(part { $0.hand != nil })% "
            + "fingers=\(part { $0.hand?.raisedFingers != nil })% two=\(part { $0.hand?.twoFingers != nil })%"
    }

    /// Call it before the camera stops. A session without a hand writes nothing.
    static func write(_ name: String, times: SpatialResponseTimes, pipeline: MiniBoxSpatialCameraPipeline) {
        let samples = pipeline.recordedTraceSamples()
        guard samples.contains(where: { $0.hand != nil }) || times.steps > 0 else { return }
        let camera = camera(samples, telemetry: pipeline.latestSnapshot().telemetry)
        Logger(subsystem: "com.tiago.minibox", category: "hand")
            .notice("\(name, privacy: .public) \(times.summary, privacy: .public) · \(camera, privacy: .public)")
    }
}
