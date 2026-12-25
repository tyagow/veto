import AppKit

/// Where the person left a window of Veto. It opens there again, on any display, and only goes back to the whole display
/// when asked. A part of it may be off the display, but its header always stays within reach.
@MainActor
package struct VetoPlace {
    private let key: String
    private let defaults: UserDefaults
    package init(_ name: String, defaults: UserDefaults = .standard) {
        key = "minibox.veto.place." + name
        self.defaults = defaults
    }

    /// Nothing while the window was never moved.
    package func frame(on area: CGRect, minimum: CGSize = Self.minimum) -> CGRect? {
        guard let share = defaults.string(forKey: key).map(NSRectFromString), share.width > 0, share.height > 0 else { return nil }
        let size = CGSize(width: min(area.width, max(minimum.width, share.width * area.width)), height: min(area.height, max(minimum.height, share.height * area.height)))
        let top = area.minY + share.maxY * area.height
        return Self.reachable(CGRect(x: area.minX + share.minX * area.width, y: top - size.height, width: size.width, height: size.height).integral, on: [area])
    }

    package func keep(_ frame: CGRect, on area: CGRect) {
        guard area.width > 0, area.height > 0 else { return }
        defaults.set(NSStringFromRect(CGRect(x: (frame.minX - area.minX) / area.width, y: (frame.minY - area.minY) / area.height,
                                             width: frame.width / area.width, height: frame.height / area.height)), forKey: key)
    }

    package func forget() { defaults.removeObject(forKey: key) }

    /// For a window that the system moves: it is never pulled out of the hand.
    package func follow(_ window: NSWindow) {
        NSEvent.pressedMouseButtons == 0 ? settle(window) : keep(window)
    }

    /// Keeps where it is now, on the display that shows most of it, and brings the header back when it is out of reach.
    package func settle(_ window: NSWindow) {
        let screens = MiniBoxWindowPlacement.screens, frame = Self.reachable(window.frame, on: screens)
        if frame != window.frame { window.setFrame(frame, display: true) }
        keep(window)
    }

    private func keep(_ window: NSWindow) {
        let screens = MiniBoxWindowPlacement.screens, frame = window.frame
        func shown(_ area: CGRect) -> CGFloat { let part = frame.intersection(area); return part.isNull ? 0 : part.width * part.height }
        guard let area = screens.max(by: { shown($0) < shown($1) }) else { return }
        keep(frame, on: area)
    }

    /// How a window that opens over the whole display is dragged: it becomes smaller in the hand, and stays where it is let go.
    package func dragging() -> MiniBoxWindowDragPolicy {
        var policy = MiniBoxWindowDragPolicy(onEnd: settle)
        policy.pickUp = Self.pickUp
        return policy
    }

    package nonisolated static let minimum = CGSize(width: 640, height: 480)

    /// The size of a window that no longer covers the display: large enough to read, with the rest of the display in sight.
    package nonisolated static func free(on area: CGSize) -> CGSize {
        CGSize(width: max(min(area.width, minimum.width), min(1_280, area.width * 0.7)).rounded(),
               height: max(min(area.height, minimum.height), min(960, area.height * 0.8)).rounded())
    }

    /// True when the window hides everything behind it.
    package nonisolated static func covers(_ frame: CGRect, _ area: CGRect) -> Bool {
        frame.width >= area.width - 2 && frame.height >= area.height - 2
    }

    /// The new size for a window in the hand, or nothing when it already leaves the display in sight.
    package static func pickUp(_ window: NSWindow) -> CGSize? {
        guard let area = (window.screen ?? NSScreen.main)?.visibleFrame, covers(window.frame, area) else { return nil }
        return free(on: area.size)
    }

    /// The point under the pointer stays under it, as far as the smaller window allows.
    package nonisolated static func picked(_ frame: CGRect, size: CGSize, at point: CGPoint) -> CGRect {
        let across = frame.width > 0 ? min(max((point.x - frame.minX) / frame.width, 0), 1) : 0.5
        let down = min(max(frame.maxY - point.y, 0), size.height)
        return CGRect(x: (point.x - across * size.width).rounded(), y: (point.y + down - size.height).rounded(), width: size.width, height: size.height)
    }

    /// Moves it only when nobody could take its header any more.
    package nonisolated static func reachable(_ frame: CGRect, on screens: [CGRect]) -> CGRect {
        let grip = CGSize(width: 160, height: 44)
        func isHeld(_ area: CGRect) -> Bool {
            let header = CGRect(x: frame.minX, y: frame.maxY - grip.height, width: frame.width, height: grip.height).intersection(area)
            return !header.isNull && header.width >= min(grip.width, frame.width) && header.height >= grip.height - 1
        }
        guard !screens.isEmpty, !screens.contains(where: isHeld) else { return frame }
        func away(_ area: CGRect) -> CGFloat { hypot(max(area.minX - frame.midX, 0, frame.midX - area.maxX), max(area.minY - frame.maxY, 0, frame.maxY - area.maxY)) }
        let area = screens.min { away($0) < away($1) }!, least = min(grip.width, frame.width)
        let x = min(max(frame.minX, area.minX + least - frame.width), area.maxX - least), top = min(max(frame.maxY, area.minY + grip.height), area.maxY)
        return CGRect(x: x, y: top - frame.height, width: frame.width, height: frame.height)
    }
}
