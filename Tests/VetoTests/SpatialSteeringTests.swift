import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MiniBoxCore

/// A simulated hand in front of a 30 fps camera, with a 120 Hz screen. No camera and no window is used.
@Suite("Two fingers hold the row of the hand strip")
struct SpatialSteeringTests {
    private struct Noise {
        var state: UInt64 = 7
        /// Evenly between -1 and 1.
        mutating func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 33) / Double(1 << 30) / 2 - 1
        }
        mutating func normal(_ deviation: Double) -> Double {
            deviation * sqrt(-2 * log(max(1e-9, (next() + 1) / 2))) * cos(.pi * next())
        }
    }

    private struct Run {
        var steps: [(time: Double, sign: Int, axis: SpatialSteering.Axis)] = []
        var steering: SpatialSteering
        var place: Int { steps.reduce(0) { $0 + $1.sign } }
    }

    private static let reach = 0.2
    private static let one = SpatialSteering().perItem

    /// `hand` gives the place of the hand at a time, in items to the right and up, or nil when it is not in the picture.
    private func run(
        _ seconds: Double, noise amount: Double = 0, vertical: Bool = false, delay: Double = 0.06,
        _ hand: (Double) -> (x: Double, y: Double)?
    ) -> Run {
        var result = Run(steering: SpatialSteering(usesVertical: vertical))
        var noise = Noise(), queue: [(ready: Double, captured: Double, pose: SpatialTwoFingerPose?)] = []
        var camera = 0.0, now = 0.0
        let item = Self.one * Self.reach * (vertical ? 1.7 : 1)
        while now < seconds {
            if now >= camera {
                let pose = hand(camera).map {
                    SpatialTwoFingerPose(tiltDegrees: noise.next() * amount, height: 0.5 + $0.y * item + noise.next() * amount * 0.001,
                                         side: 0.5 + $0.x * item, reach: Self.reach)
                }
                queue.append((camera + delay, camera, pose))
                camera += 1.0 / 30
            }
            while let first = queue.first, first.ready <= now {
                queue.removeFirst()
                result.steering.observe(first.pose, at: now, capturedAt: first.captured)
            }
            if let step = result.steering.advance(to: now) { result.steps.append((now, step.sign, step.axis)) }
            now += 1.0 / 120
        }
        return result
    }

    /// A natural move: slow, quick, slow.
    private func glide(_ from: Double, _ to: Double, _ start: Double, _ seconds: Double, _ t: Double) -> Double {
        let p = min(1, max(0, (t - start) / seconds))
        return from + (to - from) * p * p * p * (10 - 15 * p + 6 * p * p)
    }

    @Test("Where the fingers went up is the chosen item, and a hand that rests moves nothing")
    func stillHand() {
        for x in [-3.0, 0, 4] {
            let result = run(10) { _ in (x, 0) }
            #expect(result.steps.isEmpty)
            #expect(result.steering.phase == .still)
        }
    }

    @Test("A tremor of 4 degrees for 10 seconds moves nothing")
    func tremorIsIgnored() {
        #expect(run(10, noise: 4) { _ in (0, 0) }.steps.isEmpty)
        #expect(run(10, noise: 4, vertical: true) { _ in (0, 0) }.steps.isEmpty)
    }

    @Test("The row goes as far as the hand goes, in both directions, and then it stays there")
    func rowFollowsTheHand() {
        for count in [1, 2, 4, 9] {
            for side in [-1.0, 1] {
                let result = run(8, noise: 1) { t in (self.glide(0, side * Double(count), 1, 0.3 + 0.05 * Double(count), t), 0) }
                #expect(result.place == Int(side) * count, "\(count) to \(side): \(result.place)")
                #expect((result.steps.last?.time ?? 9) < 2.2, "nothing moves after the hand stopped")
                #expect(result.steering.phase == .still)
            }
        }
    }

    @Test("One item is a short move, and ten items fit in 15 cm")
    func shortReach() {
        // An adult finger is about 8.5 cm from the knuckle to the tip.
        #expect(Self.one * 8.5 < 1.8)
        #expect(SpatialSteering.perItem(sensitivity: 0.88) * 8.5 * 9 < 12)
        let reaches = [0.1, 0.3, 0.5, 0.7, 0.9].map(SpatialSteering.perItem)
        #expect(reaches == reaches.sorted(by: >))
    }

    @Test("The wrist alone is enough: a turn of the fingers moves the tips")
    func wristIsEnough() {
        var steering = SpatialSteering()
        _ = feed(&steering, frames: 0..<20) { _ in pose(-6, 6) }
        // 24 degrees at the tips is two items.
        let signs = feed(&steering, frames: 20..<60) { frame in
            let turn = glide(0, 24, 0, 12, Double(frame - 20))
            return pose(-6 + turn, 6 + turn)
        }
        #expect(signs == [1, 1])
    }

    @Test("Without a hand everything stops, and the hold ends")
    func lostHandStops() {
        let result = run(5) { t in t < 1 ? (0, 0) : (t < 1.4 ? ((t - 1) * 12, 0) : nil) }
        #expect((result.steps.last?.time ?? 9) < 1.6)
        #expect(result.steering.phase == .off)
        #expect(!result.steering.isMoving)
        #expect(result.steering.times.lost == 1)
    }

    @Test("A hand that comes back somewhere else after a gap moves nothing")
    func unseenMoveDoesNotCount() {
        let result = run(4) { t in t < 1 ? (0, 0) : (t < 1.5 ? nil : (5, 0)) }
        #expect(result.steps.isEmpty)
        #expect(result.steering.phase == .still)
    }

    @Test("A camera that stops sending frames stops the movement")
    func frozenCameraStops() {
        var steering = SpatialSteering()
        var now = 0.0
        for frame in 0..<30 {
            now = Double(frame) / 30
            steering.observe(SpatialTwoFingerPose(tiltDegrees: 0, height: 0.5, side: 0.5 + max(0, Double(frame - 20)) * 0.02, reach: 0.2), at: now)
            _ = steering.advance(to: now)
        }
        #expect(steering.phase == .moving)
        var late = 0
        for tick in 1...240 {
            let time = now + Double(tick) / 120
            if steering.advance(to: time) != nil, time - now > SpatialSteering.Limit.staleAfter { late += 1 }
        }
        #expect(late == 0)
        #expect(steering.phase == .off)
    }

    @Test("Blurred frames in the middle of a move do not change where it ends")
    func shortGapsKeepTheMove() {
        let result = run(5) { t in Int(t * 30) % 5 < 2 && t > 0.5 ? nil : (self.glide(0, 4, 1, 0.6, t), 0) }
        #expect(result.place == 4)
    }

    @Test("The answer takes less than 100 ms for quick and normal moves, with 60 ms of camera and reading")
    func answerIsQuick() {
        for seconds in [0.2, 0.35, 0.5] {
            let result = run(3, noise: 1) { t in (self.glide(0, 4, 1, seconds, t), 0) }
            let slowest = result.steering.times.answers.max() ?? 1
            #expect(result.steering.times.answers.count >= 2)
            #expect(slowest < 0.1, "4 items in \(seconds) s: \(slowest)")
        }
    }

    @Test("The big panel has four directions, and a crooked move keeps one of them")
    func fourDirections() {
        func one(_ x: Double, _ y: Double) -> [(SpatialSteering.Axis, Int)] {
            run(3, vertical: true) { t in (self.glide(0, x, 1, 0.35, t), self.glide(0, y, 1, 0.35, t)) }.steps.map { ($0.axis, $0.sign) }
        }
        #expect(one(1.2, 0).map(\.1) == [1] && one(1.2, 0).allSatisfy { $0.0 == .horizontal })
        #expect(one(-1.2, 0).map(\.1) == [-1])
        #expect(one(0, 1.2).map(\.1) == [1] && one(0, 1.2).allSatisfy { $0.0 == .vertical })
        #expect(one(0, -1.2).map(\.1) == [-1])
        #expect(one(2.2, 1.2).allSatisfy { $0.0 == .horizontal })
        #expect(run(2) { t in (0, t) }.steps.isEmpty, "the strip has no up and down")
    }

    /// One pose for each camera frame, then the display frames that follow it.
    private func feed(_ steering: inout SpatialSteering, frames: Range<Int>, hold: Bool = false, _ pose: (Int) -> SpatialTwoFingerPose?) -> [Int] {
        var signs: [Int] = []
        for frame in frames {
            let now = Double(frame) / 30
            steering.observe(pose(frame), hold: hold, at: now, capturedAt: now - 0.06)
            for tick in 0..<4 { if let step = steering.advance(to: now + Double(tick) / 120) { signs.append(step.sign) } }
        }
        return signs
    }

    private func pose(_ index: Double?, _ middle: Double?, side: Double = 0.5, certain: Bool = true) -> SpatialTwoFingerPose {
        let seen = [index, middle].compactMap { $0 }
        return SpatialTwoFingerPose(tiltDegrees: seen.reduce(0, +) / Double(max(1, seen.count)), height: 0.5, side: side, reach: 0.2,
                                    isCertain: certain, indexTilt: index, middleTilt: middle)
    }

    @Test("When the other fingers are not clear, the pose must last longer before it starts")
    func doubtfulPoseStartsLater() {
        var steering = SpatialSteering()
        _ = feed(&steering, frames: 0..<6) { _ in pose(-5, 5, certain: false) }
        #expect(steering.phase == .off)
        _ = feed(&steering, frames: 6..<12) { _ in pose(-5, 5, certain: false) }
        #expect(steering.phase == .still)

        var waving = SpatialSteering()
        _ = feed(&waving, frames: 0..<60) { frame in
            let tilt = 14 * sin(Double(frame) / 3)
            return pose(tilt, tilt, certain: false)
        }
        #expect(waving.phase == .off)
    }

    @Test("One clear finger is enough, and losing the other one is not a move")
    func oneFingerKeepsSteering() {
        var steering = SpatialSteering()
        _ = feed(&steering, frames: 0..<20) { _ in pose(-8, 8) }
        #expect(feed(&steering, frames: 20..<50) { pose($0 % 2 == 0 ? -8 : nil, $0 % 3 == 0 ? nil : 8) }.isEmpty)
        #expect(feed(&steering, frames: 50..<80) { _ in pose(nil, 8, side: 0.5 + 1.2 * Self.one * 0.2) } == [1])
    }

    @Test("An index finger that bends for a pinch is not a move, and a hold keeps the item whatever the hand does")
    func pinchMovesNothing() {
        var steering = SpatialSteering()
        _ = feed(&steering, frames: 0..<20) { _ in pose(-6, 6) }
        #expect(feed(&steering, frames: 20..<40) { frame in pose(-6 - Double(frame - 20) * 3, 6) }.isEmpty)
        #expect(feed(&steering, frames: 40..<60, hold: true) { _ in pose(-40, 0, side: 0.6) }.isEmpty)
        #expect(steering.phase == .held)
        #expect(feed(&steering, frames: 60..<80) { _ in pose(-40, 0, side: 0.6) }.isEmpty, "after the pinch the hand is taken where it is")
    }

    @Test("An arm that sinks and turns slowly moves nothing")
    func slowSinkMovesNothing() {
        #expect(run(20, noise: 1, vertical: true) { t in (t * 0.1, -t * 0.1) }.steps.isEmpty)
    }

    @Test("Past the end of the row the hand does not have to come all the way back")
    func endsOfTheRow() {
        var steering = SpatialSteering()
        steering.canGoRight = false
        let item = Self.one * 0.2
        _ = feed(&steering, frames: 0..<20) { _ in pose(-6, 6) }
        #expect(feed(&steering, frames: 20..<50) { pose(-6, 6, side: 0.5 + glide(0, 6, 0, 15, Double($0 - 20)) * item) }.isEmpty)
        #expect(feed(&steering, frames: 50..<80) { pose(-6, 6, side: 0.5 + glide(6, 4.8, 0, 12, Double($0 - 50)) * item) } == [-1])
    }

    // MARK: A simulated person

    private struct Try { var isFirstRight = false, isRight = false, seconds = 8.0, centimetres = 0.0 }

    /// Reacts in about 250 ms, aims with an error of 10%, shakes, and corrects after seeing the result. The camera is 67 ms
    /// late and loses 13% of its frames, five at a time.
    private func person(from start: Int, to target: Int, shake: Double, noise: inout Noise) -> Try {
        var engine = SpatialLauncherEngine(sectorCount: 10, config: MiniBoxSpatialConfig(), summonedAt: 0, isHoldMode: false)
        engine.setFocusedSector(start)
        let item = engine.steering.perItem, react = max(0.15, 0.25 + noise.normal(0.04)), beat = 10 + 2 * noise.next(), turn = 3 * noise.next()
        var result = Try(), seen = [(0.0, start)], queue: [(at: Double, captured: Double, hand: SpatialHandSample?)] = []
        var from = 0.0, to = 0.0, movedAt = 0.0, lasts = 0.2, wait = 0.8, isMoving = false, isFirst = true, isLost = false
        var rightSince: Double?, low = 0.0, high = 0.0, count: UInt64 = 0
        for tick in 0..<(9 * 120) {
            let now = Double(tick) / 120, hand = glide(from, to, movedAt, lasts, now)
            low = min(low, hand); high = max(high, hand)
            if tick % 4 == 0 {
                let chance = (noise.next() + 1) / 2
                isLost = isLost ? chance > 0.2 : chance < 0.03
                let side = hand + sin(2 * .pi * beat * now + turn) * shake + noise.normal(shake)
                queue.append((now + 0.067, now, isLost ? nil : self.hand(move: side)))
            }
            while let first = queue.first, first.at <= now {
                queue.removeFirst()
                count += 1
                _ = engine.step(sample: SpatialTrackingSample(timestamp: now, hand: first.hand, sequenceNumber: count, capturedAt: first.captured))
            }
            _ = engine.steer(to: now)
            let place = engine.snapshot.focusedSector ?? start
            if place != seen.last!.1 { seen.append((now, place)) }
            let known = seen.last { $0.0 <= now - react }?.1 ?? start, left = target - known
            if now >= wait {
                if !isMoving, left != 0 {
                    from = hand
                    to = hand + Double(left) * item * (1 + noise.normal(0.1)) + noise.normal(0.02)
                    movedAt = now
                    lasts = 0.22 + 0.1 * log2(1 + abs(to - from) / 0.1)
                    isMoving = true
                    wait = now + lasts + react + 0.07
                } else if isMoving {
                    isMoving = false
                    if isFirst { isFirst = false; result.isFirstRight = place == target }
                }
            }
            if known == target, place == target, !isMoving {
                rightSince = rightSince ?? now
                if now - rightSince! > 0.4 { result.isRight = true; result.seconds = now - 1.2; break }
            } else { rightSince = nil }
        }
        result.centimetres = (high - low) * 8.5
        return result
    }

    @Test("A simulated person stops on the right item in at least 18 of 20 tries, with a short move", arguments: [0.02, 0.04])
    func manyTries(shake: Double) {
        var noise = Noise(), tries: [Try] = []
        for _ in 0..<400 {
            let start = Int((noise.next() + 1) * 4.999)
            var target = start
            while target == start { target = Int((noise.next() + 1) * 4.999) }
            tries.append(person(from: start, to: target, shake: shake, noise: &noise))
        }
        let right = tries.count(where: \.isRight), first = tries.count(where: \.isFirstRight)
        let seconds = tries.map(\.seconds).sorted()[200], far = tries.map(\.centimetres).sorted()
        print("HAND shake \(shake): right \(right) of 400, first stop \(first), median \(seconds) s, \(far[200]) cm, 95% \(far[380]) cm")
        #expect(right >= 396)
        #expect(first >= (shake < 0.03 ? 280 : 220))
        #expect(seconds < 1.6)
        #expect(far[200] < 8)
    }

    // MARK: The strip

    /// `move` is in finger lengths.
    private func hand(
        move: Double? = nil, open: Bool = false, pinch: Double = 0.9, x: Double = 0.5, scale: Double = 0.14
    ) -> SpatialHandSample {
        let index = CGPoint(x: x, y: 0.62)
        return SpatialHandSample(
            palmCenter: CGPoint(x: x, y: 0.45),
            indexTip: index,
            thumbTip: CGPoint(x: Double(index.x) + scale * pinch, y: 0.62),
            palmScale: scale,
            confidence: 0.9,
            isOpenPalm: open,
            extendedFingerCount: open ? 4 : (move == nil ? 1 : 2),
            twoFingers: move.map { SpatialTwoFingerPose(tiltDegrees: 0, height: 0.5, side: 0.5 + $0 * 0.2, reach: 0.2) }
        )
    }

    /// Runs the strip like the window does: the engine sees each camera frame, the steering each display frame.
    private func strip(
        items: Int = 9, _ seconds: Double, _ hand: (Double) -> SpatialHandSample?
    ) -> (engine: SpatialLauncherEngine, fired: [Int], dismissed: Bool, path: [Int]) {
        var engine = SpatialLauncherEngine(sectorCount: items, config: MiniBoxSpatialConfig(), summonedAt: 0, isHoldMode: false)
        var fired: [Int] = []
        var dismissed = false
        var path: [Int] = []
        for tick in 0..<Int(seconds * 120) {
            let now = Double(tick) / 120
            if tick % 4 == 0 {
                let event = engine.step(sample: SpatialTrackingSample(timestamp: now, hand: hand(now), sequenceNumber: UInt64(tick + 1))).event
                if case let .fire(index, _) = event { fired.append(index) }
                if event == .dismiss { dismissed = true }
            }
            if case let .sectorChanged(index?) = engine.steer(to: now).event { path.append(index) }
        }
        return (engine, fired, dismissed, path)
    }

    @Test("Two fingers choose, and a pinch opens the item where they stopped")
    func steerThenPinch() {
        let result = strip(5) { t in
            if t < 2.2 { return hand(move: glide(0, Self.one, 1, 0.3, t)) }
            if t < 3 { return hand(pinch: 0.15, x: 0.46) }
            return hand(open: true)
        }
        #expect(result.path == [5])
        #expect(result.fired == [5])
        #expect(!result.dismissed)
    }

    @Test("The hand that leaves the camera opens nothing and stops")
    func lostHandOpensNothing() {
        let result = strip(6) { t in t < 1 ? hand(move: 0) : (t < 1.6 ? hand(move: (t - 1) * 0.8) : nil) }
        #expect(result.fired.isEmpty)
        #expect(!result.dismissed)
        #expect(!result.engine.snapshot.handDetected)
        #expect(result.engine.snapshot.steering.phase == .off)
        #expect(result.path.last == result.engine.snapshot.focusedSector)
    }

    @Test("After the steering, a half-closed hand does not move the item; a clearly open hand takes the rail back")
    func railComesBackCleanly() {
        let result = strip(4) { t in
            if t < 2 { return hand(move: glide(0, Self.one, 1, 0.3, t)) }
            return hand(pinch: 0.9, x: 0.5 - (t - 2) * 0.15)
        }
        #expect(result.engine.snapshot.focusedSector == 5)

        let open = strip(5) { t in
            if t < 2 { return hand(move: glide(0, Self.one, 1, 0.3, t)) }
            return hand(open: true, x: t < 3 ? 0.5 : max(0.3, 0.5 - (t - 3) * 0.15))
        }
        #expect((open.engine.snapshot.focusedSector ?? 9) < 5)
    }

    @Test("The row ends at its first and last item")
    func rowHasEnds() {
        let result = strip(6) { t in hand(move: glide(0, 3, 1, 1, t)) }
        #expect(result.path == [5, 6, 7, 8])
        #expect(result.fired.isEmpty)
    }

    // MARK: Reading the picture

    @Test("The turn of the fingers is the same for both hands of the clock, and the wide picture does not change it")
    func leanFromPicture() throws {
        typealias Finger = MiniBoxSpatialCameraPipeline.FingerJointInput
        let aspect = 16.0 / 9.0
        for degrees in [-35.0, -20, 0, 12, 35] {
            let angle = degrees * .pi / 180
            func finger(_ x: Double) -> Finger {
                Finger(
                    tip: CGPoint(x: x + sin(angle) * 0.2 / aspect, y: 0.5 + cos(angle) * 0.2),
                    pip: CGPoint(x: x + sin(angle) * 0.1 / aspect, y: 0.5 + cos(angle) * 0.1),
                    mcp: CGPoint(x: x, y: 0.5)
                )
            }
            let pose = try #require(MiniBoxSpatialCameraPipeline.twoFingerPose(
                index: finger(0.48), middle: finger(0.52), aspect: aspect, isCertain: true
            ))
            #expect(abs(pose.tiltDegrees - degrees) < 0.01)
            #expect(abs(pose.reach - 0.2) < 0.0001)
            #expect(abs(pose.height - 0.5) < 0.0001)
        }
    }

    @Test("A pinch with the other fingers closed is not a fist")
    func pinchIsNotAFist() {
        typealias Finger = MiniBoxSpatialCameraPipeline.FingerJointInput
        func closed(_ x: Double) -> Finger { Finger(tip: CGPoint(x: x, y: 0.43), pip: CGPoint(x: x, y: 0.49), mcp: CGPoint(x: x, y: 0.45)) }
        let bent = Finger(tip: CGPoint(x: 0.36, y: 0.47), pip: CGPoint(x: 0.40, y: 0.53), mcp: CGPoint(x: 0.44, y: 0.45))
        func read(_ index: Finger) -> MiniBoxSpatialCameraPipeline.HandGestureClassification {
            MiniBoxSpatialCameraPipeline.classifyHandGestures(
                index: index, middle: closed(0.48), ring: closed(0.52), little: closed(0.56),
                wrist: CGPoint(x: 0.5, y: 0.30), palmScale: 0.14, palmFrontality: 0.9, isUpright: true
            )
        }
        #expect(!read(bent).isClosedFist)
        #expect(read(closed(0.44)).isClosedFist)
    }

    // MARK: The window

    @Test("The Mac controls are the last item of the row, and the first item there goes back")
    @MainActor
    func macIsAnItem() {
        let some = (0..<8).map {
            MiniBoxCenterAction(id: "a\($0)", title: "A\($0)", detail: "", key: "\0", symbol: "circle", color: .mint) {}
        }
        let layers = MiniBoxCenterController.spatialLayers(actions: some)
        #expect(layers.veto.count == 9)
        #expect(layers.veto.last?.title == "Mac")
        #expect(layers.mac.first?.title == "Voltar")
        #expect(layers.mac.count == 10)
        for action in [layers.veto.last, layers.mac.first].compactMap({ $0 }) {
            #expect(NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil) != nil)
        }
    }

    @Test("The light slides to the chosen item, and the words of the sign are plain")
    @MainActor
    func lightAndWords() {
        let model = MiniBoxSpatialOrbitModel()
        let some = (0..<9).map {
            MiniBoxCenterAction(id: "a\($0)", title: "A\($0)", detail: "", key: "\0", symbol: "circle", color: .mint) {}
        }
        model.prepare(actions: some, isHoldMode: false, hotkeyLabel: "⌥⇧G")
        #expect(model.lightPosition == 4)
        model.focusedIndex = 5
        model.stepPhysics(dt: 1.0 / 120, reduceMotion: false)
        #expect(model.lightPosition > 4 && model.lightPosition < 5)
        for _ in 0..<40 { model.stepPhysics(dt: 1.0 / 120, reduceMotion: false) }
        #expect(abs(model.lightPosition - 5) < 0.01)
        model.focusedIndex = 2
        model.stepPhysics(dt: 1.0 / 120, reduceMotion: true)
        #expect(model.lightPosition == 2)

        // The light goes with the hand before the item changes, less than half the way, and comes back with it.
        model.steering = .init(phase: .still, x: 0.2)
        for _ in 0..<60 { model.stepPhysics(dt: 1.0 / 120, reduceMotion: false) }
        #expect(model.lightPosition > 2.02 && model.lightPosition < 2.35)
        model.leanSign = -1
        for _ in 0..<60 { model.stepPhysics(dt: 1.0 / 120, reduceMotion: false) }
        #expect(model.lightPosition < 2)
        model.steering = .init(phase: .held, x: 0.2)
        for _ in 0..<60 { model.stepPhysics(dt: 1.0 / 120, reduceMotion: false) }
        #expect(abs(model.lightPosition - 2) < 0.01)

        typealias View = MiniBoxSpatialHandMenuView
        #expect(View.steeringWord(.init(phase: .still)) == "Parado")
        #expect(View.steeringWord(.init(phase: .moving, axis: .horizontal, sign: -1)) == "Para a esquerda")
        #expect(View.steeringDetail(.init(phase: .still), handDetected: true) == "Mova um pouco para andar")
        #expect(View.steeringDetail(.init(), handDetected: false) == "Sem mão na câmera")
    }

    @Test("The log of a session has only times and percentages")
    func sessionLog() {
        let pose = SpatialHandSample(palmCenter: CGPoint(x: 0.5, y: 0.45), indexTip: CGPoint(x: 0.5, y: 0.6), thumbTip: CGPoint(x: 0.6, y: 0.6),
                                     palmScale: 0.14, confidence: 0.9)
        let telemetry = SpatialPipelineTelemetry(cameraName: "Câmera da sala", cameraStatusRaw: "", coldStartToFirstFrameMs: nil, frameCount: 4,
                                                 droppedFrames: 0, fps: 29.8, inferenceP50Ms: 9.2, inferenceP95Ms: 14.6, teardownDurationMs: nil)
        var samples: [SpatialTrackingSample] = []
        for index in 0..<4 {
            let taken = Double(index) / 30
            samples.append(SpatialTrackingSample(timestamp: taken + 0.04, hand: index == 3 ? nil : pose, sequenceNumber: UInt64(index + 1), capturedAt: taken))
        }
        // Not the name of the camera, and not the place of the hand.
        #expect(SpatialHandReport.camera(samples, telemetry: telemetry)
            == "camera 30fps · vision p50=9ms p95=15ms · delay p50=40ms · hand=75% fingers=0% two=0%")
        #expect(SpatialHandReport.camera([], telemetry: telemetry).hasSuffix("delay p50=? · hand=0% fingers=0% two=0%"))
    }

    @Test("The lesson says what the camera sees, waits out a doubtful frame, and ends with the first move")
    func lesson() {
        func hand(two: Bool = false, raised: Bool = false) -> SpatialHandSample {
            let pose = SpatialTwoFingerPose(tiltDegrees: 0, height: 0.5, reach: 0.1)
            return SpatialHandSample(palmCenter: .zero, indexTip: .zero, thumbTip: .zero, palmScale: 0.14, confidence: 0.9,
                                     twoFingers: two ? pose : nil, raisedFingers: raised ? pose : nil)
        }
        var lesson = SpatialLesson(), time = 0.0
        func show(_ sample: SpatialHandSample?, _ phase: SpatialSteering.Phase = .off, for seconds: Double = 0.5) -> Int {
            var ends = 0
            for _ in 0..<Int((seconds * 30).rounded()) { time += 1.0 / 30; if lesson.observe(sample, phase, at: time) { ends += 1 } }
            return ends
        }
        #expect(show(nil) == 0 && lesson.step == .hand)
        #expect(show(hand()) == 0 && lesson.step == .fingers)
        #expect(show(nil, for: 0.1) == 0 && lesson.step == .fingers, "a lost frame does not change the words")
        #expect(show(hand(raised: true)) == 0 && lesson.step == .others)
        #expect(show(hand(two: true)) == 0 && lesson.step == .steady)
        #expect(show(hand(two: true), .still, for: 0.04) == 0 && lesson.step == .lean, "the good news does not wait")
        #expect(show(hand(two: true), .moving) == 1 && lesson.step == .done)
        #expect(show(nil) == 0 && lesson.step == .done, "it stays until the strip closes")
        for step in [0.0, 0.8, 2, 3.5, 4.8] { #expect(abs(SpatialLessonView.demonstration(at: step).lean) <= 1) }
        #expect(SpatialLessonView.demonstration(at: 2.1).lean > 0.9 && SpatialLessonView.demonstration(at: 3.5).lean < -0.9)
    }

    @Test("The lesson fits in the strip on every monitor and text size")
    @MainActor
    func lessonFits() throws {
        let environment = ProcessInfo.processInfo.environment
        let some = (0..<10).map { MiniBoxCenterAction(id: "\($0)", title: "Ação \($0)", detail: "", key: "\0", symbol: "bubble.left", color: .mint) {} }
        for (width, text) in [(1512.0, 1.0), (1512, 1.44), (1080, 1.44)] as [(CGFloat, CGFloat)] {
            var heights: Set<CGFloat> = []
            for (name, sample, phase, x) in [("1", nil, .off, 0), ("2", SpatialHandSample(palmCenter: .zero, indexTip: .zero, thumbTip: .zero, palmScale: 0.14, confidence: 0.9), .off, 0),
                                             ("3", nil, .still, 0.1), ("4", nil, .moving, 0.8)] as [(String, SpatialHandSample?, SpatialSteering.Phase, Double)] {
                let model = MiniBoxSpatialOrbitModel()
                model.prepare(actions: some, isHoldMode: false, hotkeyLabel: "⌥⇧G")
                model.availableWidth = width - 24
                model.openProgress = 1
                model.cameraStatus = .active(cameraName: "")
                model.handDetected = name != "1"
                model.steering = .init(phase: phase, x: x, axis: .horizontal, sign: 1)
                var lesson = SpatialLesson()
                _ = lesson.observe(sample, phase, at: 0)
                _ = lesson.observe(sample, phase, at: 1)
                model.lesson = lesson
                let host = NSHostingView(rootView: MiniBoxSpatialHandMenuView(model: model).environment(\.miniboxScale, MiniBoxScaleMetrics(text: text)))
                let size = host.fittingSize
                heights.insert(size.height)
                #expect(size.width <= width - 24)
                guard environment["MINIBOX_RENDER_PREVIEWS"] == "1", let directory = environment["MINIBOX_PREVIEW_DIR"] else { continue }
                host.frame = CGRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: image)
                try #require(image.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(directory)/lesson\(name)-\(Int(width))-\(text).png"))
            }
            #expect(heights.count == 1, "the words change, and nothing moves: \(heights)")
        }
    }

    @Test("The strip with the panel and the Mac fits on a standing monitor with large text")
    @MainActor
    func stripFits() throws {
        let names = [("Radar", "dot.radiowaves.left.and.right"), ("Chat vazio", "bubble.left"), ("Conversar por voz", "waveform"), ("Refinar", "wand.and.stars"),
                     ("Capturar", "camera.viewfinder"), ("Reuniões", "person.2.wave.2"), ("Estúdio", "photo"), ("Replay", "clock.arrow.circlepath"),
                     ("Painel", "rectangle.inset.filled"), ("Mac", "macbook")]
        let some = names.map { MiniBoxCenterAction(id: $0.0, title: $0.0, detail: "", key: "\0", symbol: $0.1, color: .mint) {} }
        let environment = ProcessInfo.processInfo.environment
        for (width, text) in [(1512.0, 1.0), (1512, 1.44), (1080, 1), (1080, 1.44)] as [(CGFloat, CGFloat)] {
            let model = MiniBoxSpatialOrbitModel()
            model.prepare(actions: some, isHoldMode: false, hotkeyLabel: "⌥⇧G")
            model.availableWidth = width - 24
            model.openProgress = 1
            model.handDetected = true
            model.focusedIndex = 8
            model.lightPosition = 8.1
            model.steering = .init(phase: .moving, x: 0.3, axis: .horizontal, sign: 1)
            let host = NSHostingView(rootView: MiniBoxSpatialHandMenuView(model: model).environment(\.miniboxScale, MiniBoxScaleMetrics(text: text)))
            let size = host.fittingSize
            #expect(size.width <= width - 24, "\(width) \(text)")
            guard environment["MINIBOX_RENDER_PREVIEWS"] == "1", let directory = environment["MINIBOX_PREVIEW_DIR"] else { continue }
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            try #require(image.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(directory)/strip10-\(Int(width))-\(text).png"))
        }
    }
}
