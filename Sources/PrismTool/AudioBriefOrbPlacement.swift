import CoreGraphics
import MiniBoxCore

/// Where the player opens when no selection says where the person looks.
public enum AudioBriefOrbPlacement {
    public enum DockedSide: Equatable, Sendable {
        case leftOfOrb
        case rightOfOrb
        case screenRightEdge
    }

    public struct Result: Equatable, Sendable {
        public let frame: CGRect
        public let dockedSide: DockedSide

        public init(frame: CGRect, dockedSide: DockedSide) {
            self.frame = frame
            self.dockedSide = dockedSide
        }
    }

    /// Anchors the player cleanly beside the orb when it is on the pointer's display, or falls back
    /// to the middle-right edge of the active screen, clamped wholly inside `visibleFrame`.
    public static func frame(
        size: CGSize,
        orbFrame: CGRect?,
        orbVisibleFrame: CGRect?,
        pointer: CGPoint,
        screens: [(frame: CGRect, visible: CGRect)],
        gap: CGFloat = 12,
        margin: CGFloat = 12
    ) -> Result {
        let fallbackVisible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let targetVisible: CGRect
        if let idx = MiniBoxWindowPlacement.screenIndex(for: pointer, frames: screens.map(\.frame)),
           screens.indices.contains(idx) {
            targetVisible = screens[idx].visible
        } else {
            targetVisible = screens.first?.visible ?? fallbackVisible
        }

        let proposed: CGRect
        let side: DockedSide
        if let orbFrame,
           orbFrame.width > 0,
           orbFrame.height > 0,
           (orbVisibleFrame == targetVisible || orbFrame.intersects(targetVisible)) {
            if orbFrame.midX > targetVisible.midX {
                side = .leftOfOrb
                proposed = CGRect(
                    x: orbFrame.minX - gap - size.width,
                    y: orbFrame.midY - size.height * 0.5,
                    width: size.width,
                    height: size.height
                )
            } else {
                side = .rightOfOrb
                proposed = CGRect(
                    x: orbFrame.maxX + gap,
                    y: orbFrame.midY - size.height * 0.5,
                    width: size.width,
                    height: size.height
                )
            }
        } else {
            side = .screenRightEdge
            proposed = CGRect(
                x: targetVisible.maxX - margin - size.width,
                y: targetVisible.minY + targetVisible.height * 0.56 - size.height * 0.5,
                width: size.width,
                height: size.height
            )
        }

        let fitted = MiniBoxWindowPlacement.fit(proposed, on: targetVisible, margin: margin)
        return Result(frame: fitted, dockedSide: side)
    }
}
