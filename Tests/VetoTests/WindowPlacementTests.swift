import CoreGraphics
import Foundation
import Testing
@testable import MiniBoxCore

/// A desk with three monitors in AppKit coordinates (origin: bottom-left of the notebook, the monitor with the menu bar).
/// Values are visible frames: the menu bar and the Dock are cut away, as `NSScreen.visibleFrame` gives them.
enum ThreeScreenDesk {
    /// Screen 0, the notebook: frame 1512 × 982 at (0, 0); a 33 pt menu bar on top.
    static let notebook = CGRect(x: 0, y: 0, width: 1512, height: 949)
    /// Screen 1, the ultrawide stacked ABOVE the notebook: frame 2560 × 1080 at (-524, 982); a 25 pt menu bar.
    static let ultrawide = CGRect(x: -524, y: 982, width: 2560, height: 1055)
    /// Screen 2, the vertical monitor at x = 2036: frame 1080 × 1920 at (2036, -67); the Dock (45 pt) at its bottom
    /// and a 25 pt menu bar on top.
    static let vertical = CGRect(x: 2036, y: -22, width: 1080, height: 1850)
    static let screens = [notebook, ultrawide, vertical]
    static let screenFrames = [CGRect(x: 0, y: 0, width: 1512, height: 982),
                               CGRect(x: -524, y: 982, width: 2560, height: 1080),
                               CGRect(x: 2036, y: -67, width: 1080, height: 1920)]
}

@Suite("Window placement: every Veto window opens whole on a monitor that exists now")
struct WindowPlacementTests {
    typealias Rule = MiniBoxWindowPlacement
    let screens = ThreeScreenDesk.screens

    func isWhole(_ frame: CGRect, on screen: CGRect) -> Bool { screen.contains(frame) }

    @Test("A card that comes by itself goes under the ones already there")
    func cardsNeverCover() {
        let notice = CGRect(x: 2076, y: 1600, width: 500, height: 212), result = CGRect(x: 2625, y: 1560, width: 475, height: 252)
        #expect(Rule.under([notice], result, in: ThreeScreenDesk.vertical) == result, "Side by side is fine")
        let wide = CGRect(x: 2400, y: 1600, width: 500, height: 212)
        #expect(Rule.under([wide], result, in: ThreeScreenDesk.vertical) == CGRect(x: 2625, y: 1336, width: 475, height: 252))
        let second = CGRect(x: 2625, y: 1300, width: 475, height: 260)
        #expect(Rule.under([second, wide], result, in: ThreeScreenDesk.vertical).maxY == 1288, "Under both")
        let tall = CGRect(x: 2400, y: 0, width: 500, height: 1812)
        #expect(Rule.under([tall], result, in: ThreeScreenDesk.vertical) == result, "No room below")
    }

    @Test("A window half past the top-right corner of the ultrawide comes back whole, same size")
    func halfOffTopRightOfUltrawide() {
        // 536 of 1072 pt past the ultrawide's right edge (x 2036) and above its top (y 2037): the place of the bug.
        let saved = CGRect(x: 1500, y: 1500, width: 1072, height: 600)
        #expect(Rule.overlap(saved, on: ThreeScreenDesk.ultrawide) >= Rule.minimumOverlap)
        let placed = Rule.fit(saved, screens: screens)
        #expect(isWhole(placed, on: ThreeScreenDesk.ultrawide))
        #expect(placed.size == saved.size)
        #expect(placed.maxX == ThreeScreenDesk.ultrawide.maxX)
        #expect(placed.maxY == ThreeScreenDesk.ultrawide.maxY)
    }

    @Test("Less than 40 % on any monitor is a lost place: it opens centered on the pointer's monitor")
    func lostPlaceGoesToThePointer() {
        let mostlyOff = CGRect(x: 1700, y: 1800, width: 1072, height: 720)
        #expect(screens.allSatisfy { Rule.overlap(mostlyOff, on: $0) < Rule.minimumOverlap })
        let placed = Rule.fit(mostlyOff, screens: screens, preferred: ThreeScreenDesk.vertical)
        #expect(isWhole(placed, on: ThreeScreenDesk.vertical))
        #expect(abs(placed.midX - ThreeScreenDesk.vertical.midX) <= 1 && abs(placed.midY - ThreeScreenDesk.vertical.midY) <= 1)
        #expect(placed.size == mostlyOff.size)
    }

    @Test("A place on an unplugged monitor opens centered on the pointer's monitor, else on the main one")
    func unpluggedMonitor() {
        // Saved on a fourth monitor right of the vertical one that is no longer connected.
        let saved = CGRect(x: 3400, y: 300, width: 900, height: 640)
        let onPointer = Rule.fit(saved, screens: screens, preferred: ThreeScreenDesk.ultrawide)
        #expect(isWhole(onPointer, on: ThreeScreenDesk.ultrawide))
        #expect(onPointer.size == saved.size)
        let onMain = Rule.fit(saved, screens: screens)
        #expect(isWhole(onMain, on: ThreeScreenDesk.notebook))
        #expect(onMain == CGRect(x: 306, y: 155, width: 900, height: 640))
        // The vertical monitor unplugged too: a window that lived there comes back on the notebook.
        let onVertical = CGRect(x: 2100, y: 400, width: 900, height: 1200)
        let back = Rule.fit(onVertical, screens: [ThreeScreenDesk.notebook, ThreeScreenDesk.ultrawide])
        #expect(isWhole(back, on: ThreeScreenDesk.notebook))
        #expect(back.width == 900 && back.height == ThreeScreenDesk.notebook.height)
    }

    @Test("A window larger than its monitor shrinks to the visible frame")
    func largerThanTheScreen() {
        let huge = CGRect(x: -700, y: 950, width: 3000, height: 1400)
        let placed = Rule.fit(huge, screens: screens)
        #expect(placed == ThreeScreenDesk.ultrawide)
        // On a lost place too: centered and shrunk on the notebook.
        let lost = Rule.fit(CGRect(x: 9000, y: 9000, width: 3000, height: 1400), screens: screens)
        #expect(lost == ThreeScreenDesk.notebook)
    }

    @Test("A window on the vertical monitor stays there, whole, below its menu bar")
    func verticalMonitor() {
        let saved = CGRect(x: 2100, y: 1500, width: 900, height: 600)
        let placed = Rule.fit(saved, screens: screens)
        #expect(isWhole(placed, on: ThreeScreenDesk.vertical))
        #expect(placed == CGRect(x: 2100, y: 1228, width: 900, height: 600))
        // Taller than the monitor's free height: the user's width is kept, the height shrinks.
        let tall = CGRect(x: 2200, y: -100, width: 700, height: 2100)
        let fitted = Rule.fit(tall, screens: screens)
        #expect(isWhole(fitted, on: ThreeScreenDesk.vertical) && fitted.width == 700 && fitted.height == 1850)
    }

    @Test("The menu bar and the Dock count as outside: frames use visibleFrame, not frame")
    func menuBarAndDock() {
        // Under the notebook's menu bar (y 949…982): the title bar would be hidden.
        let underMenuBar = CGRect(x: 100, y: 300, width: 800, height: 682)
        #expect(ThreeScreenDesk.screenFrames[0].contains(underMenuBar))
        let lowered = Rule.fit(underMenuBar, screens: screens)
        #expect(lowered == CGRect(x: 100, y: 267, width: 800, height: 682))
        // In the vertical monitor's Dock (y -67…-22).
        let inDock = CGRect(x: 2100, y: -67, width: 800, height: 400)
        let raised = Rule.fit(inDock, screens: screens)
        #expect(raised == CGRect(x: 2100, y: -22, width: 800, height: 400))
    }

    @Test("A whole window never moves: user positions are kept (R11)")
    func wholeWindowStays() {
        let frames = [CGRect(x: 40, y: 60, width: 900, height: 700), CGRect(x: -500, y: 1000, width: 2000, height: 1000),
                      CGRect(x: 2036, y: -22, width: 1080, height: 1850), CGRect(x: 2500, y: 900, width: 400, height: 300)]
        for frame in frames {
            #expect(Rule.fit(frame, screens: screens, preferred: ThreeScreenDesk.ultrawide) == frame)
        }
    }

    @Test("Minimum, maximum and margin are honored, and the minimum never exceeds the monitor")
    func sizeLimits() {
        let tiny = Rule.fit(CGRect(x: 10, y: 10, width: 100, height: 80), screens: screens, minimum: CGSize(width: 640, height: 480))
        // It grows from its top edge (y 90) and is pushed up just enough to stay above the bottom.
        #expect(tiny == CGRect(x: 10, y: 0, width: 640, height: 480))
        let capped = Rule.fit(CGRect(x: 10, y: 10, width: 1400, height: 900), screens: screens, maximum: CGSize(width: 1000, height: 600))
        #expect(capped.size == CGSize(width: 1000, height: 600) && capped.maxY == 910)
        let giantMinimum = Rule.fit(CGRect(x: 10, y: 10, width: 100, height: 80), screens: [ThreeScreenDesk.notebook],
                                    minimum: CGSize(width: 4000, height: 4000))
        #expect(giantMinimum == ThreeScreenDesk.notebook)
        let margined = Rule.fit(CGRect(x: 1200, y: 700, width: 400, height: 300), screens: screens, margin: 8)
        #expect(margined == CGRect(x: 1104, y: 641, width: 400, height: 300))
    }

    @Test("The owner is the monitor that shows most of a frame; ties keep the first")
    func ownerChoice() {
        // Straddles the ultrawide (49.6 %) and the vertical monitor (47 %).
        let straddle = CGRect(x: 1500, y: 1100, width: 1080, height: 800)
        #expect(Rule.owner(of: straddle, screens: screens) == ThreeScreenDesk.ultrawide)
        #expect(Rule.owner(of: CGRect(x: 5000, y: 0, width: 10, height: 10), screens: screens) == nil)
        #expect(Rule.home(for: CGRect(x: 5000, y: 0, width: 10, height: 10), screens: screens, preferred: ThreeScreenDesk.vertical) == ThreeScreenDesk.vertical)
        #expect(Rule.home(for: CGRect(x: 5000, y: 0, width: 10, height: 10), screens: screens) == ThreeScreenDesk.notebook)
        #expect(Rule.overlap(.zero, on: ThreeScreenDesk.notebook) == 0)
        #expect(Rule.fit(CGRect(x: 1, y: 2, width: 3, height: 4), screens: []) == CGRect(x: 1, y: 2, width: 3, height: 4))
    }

    @Test("A chosen monitor keeps a place mostly on it and centers one that is not")
    func onChosenMonitor() {
        let mostlyOnNotebook = CGRect(x: 1000, y: 100, width: 800, height: 600)
        #expect(Rule.fit(mostlyOnNotebook, on: ThreeScreenDesk.notebook) == CGRect(x: 712, y: 100, width: 800, height: 600))
        let onUltrawide = Rule.fit(mostlyOnNotebook, on: ThreeScreenDesk.ultrawide)
        #expect(onUltrawide == CGRect(x: 356, y: 1210, width: 800, height: 600))
    }

    @Test("AppKit's constrain may not split a window across the stacked monitors")
    func constrainedFrame() {
        let whole = CGRect(x: 100, y: 1100, width: 900, height: 700)
        let pulledDown = CGRect(x: 100, y: 700, width: 900, height: 700)
        // AppKit's answer straddles the notebook and the ultrawide: the whole proposed frame wins.
        #expect(Rule.constrained(whole, system: pulledDown, screens: screens, preferred: nil) == whole)
        // A broken proposal with a whole AppKit answer takes AppKit's.
        let broken = CGRect(x: 1700, y: 1700, width: 900, height: 700)
        let system = CGRect(x: 1100, y: 1300, width: 900, height: 700)
        #expect(Rule.constrained(broken, system: system, screens: screens, preferred: nil) == system)
        // Both broken: the shared rule decides.
        let decided = Rule.constrained(broken, system: broken, screens: screens, preferred: ThreeScreenDesk.notebook)
        #expect(screens.contains { $0.contains(decided) })
    }

    @Test("MiniBoxWindowLayout.recovered follows the same rule, with the pointer's monitor as fallback")
    func recoveredUsesTheRule() {
        let lost = CGRect(x: 3400, y: 300, width: 900, height: 640)
        let recovered = MiniBoxWindowLayout.recovered(lost, screens: screens, minimum: CGSize(width: 640, height: 480),
                                                      fallback: ThreeScreenDesk.vertical)
        #expect(isWhole(recovered, on: ThreeScreenDesk.vertical))
        let half = CGRect(x: 1500, y: 1500, width: 1072, height: 600)
        #expect(MiniBoxWindowLayout.recovered(half, screens: screens, minimum: .zero) == Rule.fit(half, screens: screens))
        #expect(MiniBoxWindowPolicy.isWhole(Rule.fit(half, screens: screens), on: screens))
    }

    @Test("screenIndex resolves interior, negative-origin, exact display edges and seam fallbacks across ThreeScreenDesk")
    func screenIndexHandlesEdgesSeamsAndMultiMonitor() {
        let frames = ThreeScreenDesk.screenFrames
        #expect(Rule.screenIndex(for: CGPoint(x: 500, y: 400), frames: frames) == 0)
        #expect(Rule.screenIndex(for: CGPoint(x: -400, y: 1400), frames: frames) == 1)
        #expect(Rule.screenIndex(for: CGPoint(x: 2500, y: 900), frames: frames) == 2)
        // Exact maxX / maxY edge coordinates are omitted by CGRect.contains, so inclusive fallback must match them.
        #expect(Rule.screenIndex(for: CGPoint(x: frames[2].maxX, y: 900), frames: frames) == 2)
        #expect(Rule.screenIndex(for: CGPoint(x: -100, y: frames[1].maxY), frames: frames) == 1)
        // Just outside the notebook/ultrawide seam resolves to nearest screen instead of dropping to unrelated index.
        #expect(Rule.screenIndex(for: CGPoint(x: 3200, y: 900), frames: frames) == 2)
        #expect(Rule.screenIndex(for: .zero, frames: []) == nil)
    }

    @Test("Command palette opens whole inside cursor display including exact top and right edges")
    func commandPaletteOpensOnCursorScreenIncludingEdges() throws {
        let pairs = zip(ThreeScreenDesk.screenFrames, ThreeScreenDesk.screens).map { (frame: $0, visible: $1) }
        let edgePoints: [(Int, CGPoint)] = [
            (0, CGPoint(x: 800, y: 500)),
            (1, CGPoint(x: -100, y: ThreeScreenDesk.screenFrames[1].maxY)),
            (2, CGPoint(x: ThreeScreenDesk.screenFrames[2].maxX, y: 1000)),
        ]
        for (expectedIdx, point) in edgePoints {
            let placement = try #require(CommandPaletteController.placement(text: 1.25, pointer: point, screens: pairs))
            #expect(placement.index == expectedIdx)
            #expect(ThreeScreenDesk.screens[expectedIdx].contains(placement.frame))
        }
    }

    @Test("MiniBoxWindowPlacement.nearCursor anchors at center, corners, edges, and negative-origin multi-monitor setups")
    func nearCursorPlacementCoversCornersEdgesAndMultiMonitor() throws {
        let pairs = zip(ThreeScreenDesk.screenFrames, ThreeScreenDesk.screens).map { (frame: $0, visible: $1) }
        let panelSize = CGSize(width: 620, height: 480)
        let minimum = CGSize(width: 420, height: 320)

        // Center of notebook: centered horizontally on pointer, top edge topOffset above pointer.
        let centerPtr = CGPoint(x: 756, y: 474)
        let center = try #require(Rule.nearCursor(size: panelSize, pointer: centerPtr, screens: pairs, minimum: minimum))
        #expect(center.screenIndex == 0)
        #expect(abs(center.frame.midX - centerPtr.x) <= 1.0)
        #expect(abs(center.frame.maxY - (centerPtr.y + 64)) <= 1.0)
        #expect(ThreeScreenDesk.notebook.insetBy(dx: 12, dy: 12).insetBy(dx: -1, dy: -1).contains(center.frame))

        // All 4 corners and 4 edges of the notebook stay whole inside visible area with margin.
        let notebookEdges: [CGPoint] = [
            CGPoint(x: 2, y: 980),     // top-left corner
            CGPoint(x: 1510, y: 980),  // top-right corner
            CGPoint(x: 2, y: 2),       // bottom-left corner
            CGPoint(x: 1510, y: 2),    // bottom-right corner
            CGPoint(x: 756, y: 980),   // top edge (menu bar)
            CGPoint(x: 756, y: 2),     // bottom edge
            CGPoint(x: 2, y: 474),     // left edge
            CGPoint(x: 1510, y: 474),  // right edge
        ]
        for ptr in notebookEdges {
            let res = try #require(Rule.nearCursor(size: panelSize, pointer: ptr, screens: pairs, minimum: minimum))
            #expect(res.screenIndex == 0)
            #expect(Rule.isWhole(res.frame, on: [ThreeScreenDesk.notebook]))
            #expect(res.frame.minX >= ThreeScreenDesk.notebook.minX + 12)
            #expect(res.frame.maxX <= ThreeScreenDesk.notebook.maxX - 12)
            #expect(res.frame.minY >= ThreeScreenDesk.notebook.minY + 12)
            #expect(res.frame.maxY <= ThreeScreenDesk.notebook.maxY - 12)
        }

        // Negative-origin ultrawide (above notebook): left-edge pointer clamps cleanly, interior pointer centers on pointer.
        let ultrawideLeftPtr = CGPoint(x: -300, y: 1500)
        let ultrawideLeftRes = try #require(Rule.nearCursor(size: panelSize, pointer: ultrawideLeftPtr, screens: pairs, minimum: minimum))
        #expect(ultrawideLeftRes.screenIndex == 1)
        #expect(ultrawideLeftRes.frame.minX == ThreeScreenDesk.ultrawide.minX + 12)
        #expect(Rule.isWhole(ultrawideLeftRes.frame, on: [ThreeScreenDesk.ultrawide]))

        let ultrawidePtr = CGPoint(x: 200, y: 1500)
        let ultrawideRes = try #require(Rule.nearCursor(size: panelSize, pointer: ultrawidePtr, screens: pairs, minimum: minimum))
        #expect(ultrawideRes.screenIndex == 1)
        #expect(abs(ultrawideRes.frame.midX - ultrawidePtr.x) <= 1.0)
        #expect(Rule.isWhole(ultrawideRes.frame, on: [ThreeScreenDesk.ultrawide]))

        let verticalPtr = CGPoint(x: 2550, y: 800)
        let verticalRes = try #require(Rule.nearCursor(size: panelSize, pointer: verticalPtr, screens: pairs, minimum: minimum))
        #expect(verticalRes.screenIndex == 2)
        #expect(abs(verticalRes.frame.midX - verticalPtr.x) <= 1.0)
        #expect(Rule.isWhole(verticalRes.frame, on: [ThreeScreenDesk.vertical]))

        // Size clamped to minimum/maximum stays centered on pointer.
        let clampedSmall = try #require(Rule.nearCursor(
            size: CGSize(width: 100, height: 80),
            pointer: centerPtr,
            screens: pairs,
            minimum: minimum,
            maximum: CGSize(width: 500, height: 400)
        ))
        #expect(clampedSmall.frame.size == minimum)
        #expect(abs(clampedSmall.frame.midX - centerPtr.x) <= 1.0)
        #expect(Rule.nearCursor(size: panelSize, pointer: centerPtr, screens: []) == nil)
    }

    @Test("MiniBoxWindowPolicy.shouldAnchorNearCursor re-anchors unless already visible on active Space and cursor monitor")
    func shouldAnchorNearCursorPolicy() {
        let frames = ThreeScreenDesk.screenFrames
        let notebookPtr = CGPoint(x: 500, y: 400)
        let onNotebook = CGRect(x: 100, y: 100, width: 800, height: 600)
        let onUltrawide = CGRect(x: -400, y: 1100, width: 800, height: 600)
        let offAllMonitors = CGRect(x: 9000, y: 9000, width: 800, height: 600)

        // Closed, miniaturized, off-Space, or on a different display -> re-anchor near cursor.
        #expect(MiniBoxWindowPolicy.shouldAnchorNearCursor(isVisible: false, isMiniaturized: false, isOnActiveSpace: true, windowFrame: onNotebook, pointer: notebookPtr, screenFrames: frames) == true)
        #expect(MiniBoxWindowPolicy.shouldAnchorNearCursor(isVisible: true, isMiniaturized: true, isOnActiveSpace: true, windowFrame: onNotebook, pointer: notebookPtr, screenFrames: frames) == true)
        #expect(MiniBoxWindowPolicy.shouldAnchorNearCursor(isVisible: true, isMiniaturized: false, isOnActiveSpace: false, windowFrame: onNotebook, pointer: notebookPtr, screenFrames: frames) == true)
        #expect(MiniBoxWindowPolicy.shouldAnchorNearCursor(isVisible: true, isMiniaturized: false, isOnActiveSpace: true, windowFrame: onUltrawide, pointer: notebookPtr, screenFrames: frames) == true)
        #expect(MiniBoxWindowPolicy.shouldAnchorNearCursor(isVisible: true, isMiniaturized: false, isOnActiveSpace: true, windowFrame: offAllMonitors, pointer: notebookPtr, screenFrames: frames) == true)
        #expect(MiniBoxWindowPolicy.shouldAnchorNearCursor(isVisible: true, isMiniaturized: false, isOnActiveSpace: true, windowFrame: onNotebook, pointer: notebookPtr, screenFrames: []) == true)

        // Already visible on active Space & cursor monitor -> preserve user position.
        #expect(MiniBoxWindowPolicy.shouldAnchorNearCursor(isVisible: true, isMiniaturized: false, isOnActiveSpace: true, windowFrame: onNotebook, pointer: notebookPtr, screenFrames: frames) == false)
        #expect(MiniBoxWindowPolicy.shouldAnchorNearCursor(isVisible: true, isMiniaturized: false, isOnActiveSpace: true, windowFrame: onUltrawide, pointer: CGPoint(x: -200, y: 1500), screenFrames: frames) == false)
    }

    @MainActor
    @Test("MiniBoxWindowPolicy invocation pointer tracking consumes once and expires after TTL")
    func invocationPointerTracking() {
        let policy = MiniBoxWindowPolicy.shared
        let now = Date()
        policy.recordInvocationPointer(CGPoint(x: 321, y: 654))
        #expect(policy.consumeInvocationPointer(now: now) == CGPoint(x: 321, y: 654))
        #expect(policy.consumeInvocationPointer(now: now) == nil)

        policy.recordInvocationPointer(CGPoint(x: -150, y: 1200))
        #expect(policy.consumeInvocationPointer(now: Date().addingTimeInterval(3.0)) == nil)
    }
}

/// Every window-opening site goes through MiniBoxWindowPolicy or MiniBoxWindowPlacement.
