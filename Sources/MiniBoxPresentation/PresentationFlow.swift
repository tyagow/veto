import AppKit
import MiniBoxCore

/// One window on its way to its place: a spring pulls it, so it starts and stops softly and can change its mind midway.
/// Pure numbers: x, y, width, height.
struct PresentationGlide: Equatable {
    var at: SIMD4<Double>
    var goal: SIMD4<Double>
    var speed = SIMD4<Double>.zero
    /// The windows near the one that arrives are pushed first, and the push goes on to the others.
    var wait = 0.0

    init(_ frame: CGRect, to goal: CGRect, wait: Double = 0) {
        at = Self.numbers(frame)
        self.goal = Self.numbers(goal)
        self.wait = wait
    }

    static func numbers(_ frame: CGRect) -> SIMD4<Double> { SIMD4(frame.minX, frame.minY, frame.width, frame.height) }
    var frame: CGRect { CGRect(x: at.x.rounded(), y: at.y.rounded(), width: max(1, at.z.rounded()), height: max(1, at.w.rounded())) }
    var isAtRest: Bool { wait <= 0 && abs(at - goal).max() < 0.5 && abs(speed).max() < 4 }

    /// `bounce` 0 stops dead on its place. The size never bounces: the words are in it.
    mutating func step(_ time: Double, bounce: Double) {
        var left = min(0.1, time)
        if wait > 0 { let used = min(wait, left); wait -= used; left -= used }
        let pull = 2 * Double.pi / 0.52, firm = pull * pull
        let drag = SIMD4(1 - bounce, 1 - bounce, 1, 1) * 2 * pull
        while left > 0 {
            let part = min(left, 1 / 240)
            speed += ((goal - at) * firm - speed * drag) * part
            at += speed * part
            left -= part
        }
        if isAtRest { at = goal; speed = .zero }
    }

    private func abs(_ value: SIMD4<Double>) -> SIMD4<Double> { value.replacing(with: -value, where: value .< 0) }
}

/// Moves the windows of the presentation. One clock for all of them, so they push each other as one thing; it stops
/// when the last one is in its place.
@MainActor
package final class PresentationFlow {
    package var motion: PresentationPreferences.Motion = .full
    package init() {}

    private var glides: [(window: NSWindow, glide: PresentationGlide)] = []
    private var clock: Timer?
    private var last = 0.0

    package var isMoving: Bool { !glides.isEmpty }

    /// `from` is where a new window starts. The others go on from where they are, with the speed they have.
    package func send(_ window: NSWindow, to goal: CGRect, from start: CGRect? = nil, wait: Double = 0) {
        // It is in the reader's hand: the hand wins.
        guard !MiniBoxWindowDrag.shared.isMoving(window) else { return stop(window) }
        guard motion != .still else {
            stop(window)
            return window.setFrame(goal, display: true)
        }
        if let index = glides.firstIndex(where: { $0.window === window }), start == nil {
            guard glides[index].glide.goal != PresentationGlide.numbers(goal) else { return }
            glides[index].glide.goal = PresentationGlide.numbers(goal)
            return
        }
        let from = start ?? window.frame
        stop(window)
        if window.frame != from { window.setFrame(from, display: true) }
        guard from != goal else { return }
        glides.append((window, PresentationGlide(from, to: goal, wait: wait)))
        guard clock == nil else { return }
        last = CACurrentMediaTime()
        let clock = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        // Also while a button or a menu is held.
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
    }

    package func stop(_ window: NSWindow) {
        glides.removeAll { $0.window === window }
        if glides.isEmpty { clock?.invalidate(); clock = nil }
    }

    package func stopAll() {
        glides = []
        clock?.invalidate()
        clock = nil
    }

    private func tick() {
        let now = CACurrentMediaTime(), time = now - last
        last = now
        glides.removeAll { MiniBoxWindowDrag.shared.isMoving($0.window) }
        for index in glides.indices {
            let window = glides[index].window
            glides[index].glide.step(time, bounce: motion == .full ? 0.22 : 0)
            let frame = glides[index].glide.frame
            if frame.size == window.frame.size { window.setFrameOrigin(frame.origin) } else { window.setFrame(frame, display: true) }
        }
        glides.removeAll { $0.glide.isAtRest }
        if glides.isEmpty { clock?.invalidate(); clock = nil }
    }
}
