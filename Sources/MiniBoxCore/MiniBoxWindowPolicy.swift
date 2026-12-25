import AppKit

/// Frames use AppKit desktop coordinates. The origin of a display may be negative on either axis.
public enum MiniBoxWindowLayout {
    public static let cornerRadius: CGFloat = MiniBoxTheme.GlassShell.windowRadius

    public static func grid(_ value: CGFloat) -> CGFloat { (value / 8).rounded() * 8 }

    public static func centered(_ size: CGSize, in screen: CGRect) -> CGRect {
        CGRect(x: (screen.midX - size.width / 2).rounded(), y: (screen.midY - size.height / 2).rounded(),
               width: size.width, height: size.height)
    }

    /// `MiniBoxWindowPlacement`'s rule. With `preferredScreen` the window goes to that monitor; without it, a lost
    /// place goes to `fallback` (the pointer's monitor), else to the main one.
    public static func recovered(_ frame: CGRect, screens: [CGRect], minimum: CGSize, preferredScreen: CGRect? = nil,
                                 fallback: CGRect? = nil) -> CGRect {
        if let preferredScreen { return MiniBoxWindowPlacement.fit(frame, on: preferredScreen, minimum: minimum) }
        return MiniBoxWindowPlacement.fit(frame, screens: screens, preferred: fallback, minimum: minimum)
    }

    /// The same size, capped to the target, at the same relative place on the other monitor.
    public static func carried(_ frame: CGRect, from home: CGRect, to target: CGRect) -> CGRect {
        guard !home.equalTo(target) else { return frame }
        func share(_ value: CGFloat, _ free: CGFloat) -> CGFloat { free > 0 ? min(1, max(0, value / free)) : 0.5 }
        let x = share(frame.minX - home.minX, home.width - frame.width)
        let y = share(frame.minY - home.minY, home.height - frame.height)
        let size = CGSize(width: min(frame.width, target.width), height: min(frame.height, target.height))
        return CGRect(x: (target.minX + x * (target.width - size.width)).rounded(),
                      y: (target.minY + y * (target.height - size.height)).rounded(), width: size.width, height: size.height)
    }

    /// Prefer side by side on wide displays, stacked on portrait ones. Cascade only if no grid fits.
    static func arranged(minimums: [CGSize], in screen: CGRect) -> [CGRect] {
        guard !minimums.isEmpty else { return [] }
        let area = screen.insetBy(dx: 8, dy: 8)
        let count = minimums.count
        let candidates = (1...count).sorted { a, b in
            func cost(_ columns: Int) -> CGFloat {
                let rows = (count + columns - 1) / columns
                let aspect = area.width * CGFloat(rows) / (area.height * CGFloat(columns))
                return abs(log(aspect / 1.25)) + CGFloat(rows * columns - count) * 0.25
            }
            return cost(a) < cost(b)
        }
        for columns in candidates {
            let rows = (count + columns - 1) / columns
            var widths = Array(repeating: CGFloat.zero, count: columns)
            var heights = Array(repeating: CGFloat.zero, count: rows)
            for (i, size) in minimums.enumerated() {
                widths[i % columns] = max(widths[i % columns], size.width)
                heights[i / columns] = max(heights[i / columns], size.height)
            }
            let extraWidth = area.width - widths.reduce(0, +) - 8 * CGFloat(columns - 1)
            let extraHeight = area.height - heights.reduce(0, +) - 8 * CGFloat(rows - 1)
            guard extraWidth >= 0, extraHeight >= 0 else { continue }
            let dx = floor(extraWidth / CGFloat(columns)), dy = floor(extraHeight / CGFloat(rows))
            return minimums.indices.map { i in
                let col = i % columns, row = i / columns
                let x = area.minX + widths.prefix(col).reduce(0, +) + CGFloat(col) * (dx + 8)
                let top = area.maxY - heights.prefix(row).reduce(0, +) - CGFloat(row) * (dy + 8)
                return CGRect(x: x, y: top - heights[row] - dy, width: widths[col] + dx, height: heights[row] + dy)
            }
        }
        let offset = min(32, floor(min(area.width, area.height) / CGFloat(count * 3)))
        let inset = offset * CGFloat(count - 1)
        return minimums.enumerated().map { i, minimum in
            let shift = offset * CGFloat(i)
            let frame = CGRect(x: area.minX + shift, y: area.minY + inset - shift,
                               width: area.width - inset, height: area.height - inset)
            return recovered(frame, screens: [screen], minimum: minimum)
        }
    }
}

/// Manage only MiniBox surfaces. Sheets, capture canvases, the radial menu and toasts keep their own anchors.
@MainActor
public final class MiniBoxWindowPolicy: NSObject {
    public static let shared = MiniBoxWindowPolicy()
    public static let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
    public static let panelStyle: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .nonactivatingPanel]
    public static var currentScreen: NSScreen? {
        let screens = NSScreen.screens
        if let index = MiniBoxWindowPlacement.screenIndex(for: NSEvent.mouseLocation, frames: screens.map(\.frame)) {
            return screens[index]
        }
        return NSScreen.main
    }

    private final class Placement {
        let key: String?
        var minimum: CGSize
        let apply: ((CGRect, Bool) -> Void)?
        /// Set when the window stays where the person lets it go, also with a part of it off the display.
        var letGo: ((NSWindow) -> Void)?
        init(key: String?, minimum: CGSize, apply: ((CGRect, Bool) -> Void)?) {
            self.key = key
            self.minimum = minimum
            self.apply = apply
        }
    }

    private struct InvocationPointer {
        let point: CGPoint
        let recordedAt: Date
    }

    private let windows = NSMapTable<NSWindow, Placement>.weakToStrongObjects()
    private var restoring = false
    private var displays = displaySet
    private var invocationPointer: InvocationPointer?
    private static let invocationPointerTTL: TimeInterval = 2.5

    /// Records the pointer coordinate when a shortcut or menu action starts, before async capture completes.
    public func recordInvocationPointer(_ pointer: CGPoint = NSEvent.mouseLocation) {
        invocationPointer = InvocationPointer(point: pointer, recordedAt: Date())
    }

    /// Consumes a fresh recorded invocation pointer (within 2.5s) and clears it.
    public func consumeInvocationPointer(now: Date = Date()) -> CGPoint? {
        defer { invocationPointer = nil }
        guard let invocationPointer, now.timeIntervalSince(invocationPointer.recordedAt) <= Self.invocationPointerTTL else {
            return nil
        }
        return invocationPointer.point
    }

    /// Reads a fresh recorded invocation pointer (within 2.5s) without consuming it.
    public func peekInvocationPointer(now: Date = Date()) -> CGPoint? {
        guard let invocationPointer, now.timeIntervalSince(invocationPointer.recordedAt) <= Self.invocationPointerTTL else {
            return nil
        }
        return invocationPointer.point
    }

    /// True when showing `window` should re-anchor near `pointer`; false when already visible on the active Space and pointer's display.
    public nonisolated static func shouldAnchorNearCursor(
        isVisible: Bool,
        isMiniaturized: Bool,
        isOnActiveSpace: Bool,
        windowFrame: CGRect,
        pointer: CGPoint,
        screenFrames: [CGRect]
    ) -> Bool {
        guard isVisible, !isMiniaturized, isOnActiveSpace else { return true }
        let pointerScreenIndex = MiniBoxWindowPlacement.screenIndex(for: pointer, frames: screenFrames)
        let windowScreenIndex: Int? = {
            var best: (index: Int, area: CGFloat)?
            for (index, frame) in screenFrames.enumerated() {
                let intersection = windowFrame.intersection(frame)
                guard !intersection.isNull, !intersection.isEmpty else { continue }
                let area = intersection.width * intersection.height
                if area > (best?.area ?? 0) {
                    best = (index, area)
                }
            }
            return best?.index
        }()
        guard let pointerScreenIndex, let windowScreenIndex else { return true }
        return pointerScreenIndex != windowScreenIndex
    }

    public static var displaySet: String {
        NSScreen.screens.map { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return "\(number?.uint32Value ?? 0)-\(NSStringFromRect(screen.frame))"
        }.sorted().joined(separator: "_")
    }

    private override init() {
        super.init()
        let center = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification] {
            center.addObserver(self, selector: #selector(remember), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Every way a window comes back (Dock, menu bar, ⌘-Tab, a hotkey) passes here, not only show().
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
            center.addObserver(self, selector: #selector(keepWhole), name: name, object: nil)
        }
    }

    /// A window that is partly off every monitor goes back whole onto the one that shows most of it.
    nonisolated static func isWhole(_ frame: CGRect, on screens: [CGRect]) -> Bool {
        MiniBoxWindowPlacement.isWhole(frame, on: screens)
    }

    /// A window of Veto goes to any place. `follow` keeps the place and brings back only a header out of reach.
    package func letGo(_ window: NSWindow, follow: @escaping (NSWindow) -> Void) { windows.object(forKey: window)?.letGo = follow }
    func isLetGo(_ window: NSWindow) -> Bool { windows.object(forKey: window)?.letGo != nil }

    @objc private func keepWhole(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        settle(window)
    }

    func settle(_ window: NSWindow) {
        // A window entirely off every monitor has no screen; opening it recovers it. Only half-off windows slide back.
        guard !restoring, window.isVisible, window.screen != nil, !window.inLiveResize, !window.styleMask.contains(.fullScreen),
              !window.isMiniaturized, NSEvent.pressedMouseButtons == 0,
              let placement = windows.object(forKey: window), placement.apply == nil,
              !Self.isWhole(window.frame, on: NSScreen.screens.map(\.visibleFrame)) else { return }
        restoring = true
        defer { restoring = false }
        if let letGo = placement.letGo { return letGo(window) }
        let target = MiniBoxWindowLayout.recovered(window.frame, screens: MiniBoxWindowPlacement.screens, minimum: placement.minimum,
                                                  fallback: MiniBoxWindowPlacement.pointerScreen)
        window.setFrame(target, display: true, animate: true)
        save(window, key: placement.key)
    }

    /// A nil key is for a short-lived surface or one with its own layout owner (e.g. the Radar bar).
    public func install(_ window: NSWindow, key: String? = nil, minimum: CGSize, apply: ((CGRect, Bool) -> Void)? = nil) {
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        if window.styleMask.contains(.titled) {
            if !window.styleMask.contains(.fullSizeContentView) {
                // The system title bar shows this color; it is the top stop of the window glass (MiniBoxWindowShell).
                window.backgroundColor = NSColor(MiniBoxTheaterGlass.stageTop.color)
                window.isOpaque = true
            }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.appearance = NSAppearance(named: .darkAqua)
            if !(window is NSPanel) {
                window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
            }
        }
        window.collectionBehavior.remove(.fullScreenDisallowsTiling)
        window.collectionBehavior.insert(.fullScreenAllowsTiling)
        let placement = Placement(key: key, minimum: minimum, apply: apply)
        windows.setObject(placement, forKey: window)
        if apply == nil { restore(window, placement) } else { window.minSize = minimum }
    }

    public func updateMinimum(_ minimum: CGSize, for window: NSWindow) {
        windows.object(forKey: window)?.minimum = minimum
        window.minSize = minimum
    }

    func savedFrame(for key: String) -> CGRect? {
        UserDefaults.standard.string(forKey: "\(key).\(displays)").map(NSRectFromString)
    }

    private func restore(_ window: NSWindow, _ placement: Placement) {
        guard !window.styleMask.contains(.fullScreen) else { return }
        let saved = placement.key.flatMap { savedFrame(for: $0) }
        fit(window, placement, frame: saved ?? window.frame)
    }

    private func fit(_ window: NSWindow, _ placement: Placement, frame: CGRect, preferred: CGRect? = nil) {
        let target = MiniBoxWindowLayout.recovered(frame, screens: MiniBoxWindowPlacement.screens, minimum: placement.minimum,
                                                  preferredScreen: preferred, fallback: MiniBoxWindowPlacement.pointerScreen)
        if let apply = placement.apply {
            apply(target, preferred != nil)
            return
        }
        window.minSize = CGSize(width: min(placement.minimum.width, target.width), height: min(placement.minimum.height, target.height))
        if window.frame != target { window.setFrame(target, display: window.isVisible) }
    }

    private func applyPlacement(_ target: CGRect, to window: NSWindow, placement: Placement?, preferred: Bool) {
        if let apply = placement?.apply {
            apply(target, preferred)
            return
        }
        let minimum = placement?.minimum ?? window.minSize
        window.minSize = CGSize(width: min(minimum.width, target.width), height: min(minimum.height, target.height))
        if window.frame != target { window.setFrame(target, display: window.isVisible) }
    }

    /// Only explicit opens call showHere. Its temporary Space behavior must not disable the green button.
    public func show(_ window: NSWindow, on screen: NSScreen? = nil, near pointer: CGPoint? = nil) {
        let recordedPointer = consumeInvocationPointer()
        let summonPointer = pointer ?? recordedPointer ?? NSEvent.mouseLocation
        let hadFullScreenPrimary = window.collectionBehavior.contains(.fullScreenPrimary)
        let screens = NSScreen.screens
        let screenFrames = screens.map(\.frame)
        let pointerScreenIndex = MiniBoxWindowPlacement.screenIndex(for: summonPointer, frames: screenFrames)
        let targetScreen = pointerScreenIndex.map { screens[$0] } ?? screen
        let shouldAnchor = Self.shouldAnchorNearCursor(
            isVisible: window.isVisible,
            isMiniaturized: window.isMiniaturized,
            isOnActiveSpace: window.isOnActiveSpace,
            windowFrame: window.frame,
            pointer: summonPointer,
            screenFrames: screenFrames
        )

        if !window.styleMask.contains(.fullScreen) {
            let placement = windows.object(forKey: window)
            let minimum = placement?.minimum ?? window.minSize
            if shouldAnchor {
                let baseFrame: CGRect = if let placement {
                    frame(for: window, placement, on: targetScreen)
                } else {
                    window.frame
                }
                let visible = targetScreen?.visibleFrame ?? MiniBoxWindowPlacement.pointerScreen ?? screens.first?.visibleFrame
                let targetSize: CGSize = if let visible {
                    CGSize(
                        width: min(visible.width, max(min(minimum.width, visible.width), baseFrame.width)),
                        height: min(visible.height, max(min(minimum.height, visible.height), baseFrame.height))
                    )
                } else {
                    CGSize(width: max(minimum.width, baseFrame.width), height: max(minimum.height, baseFrame.height))
                }
                let screenPairs = screens.map { (frame: $0.frame, visible: $0.visibleFrame) }
                let target: CGRect = MiniBoxWindowPlacement.nearCursor(
                    size: targetSize,
                    pointer: summonPointer,
                    screens: screenPairs,
                    minimum: minimum
                )?.frame ?? MiniBoxWindowLayout.recovered(
                    CGRect(origin: baseFrame.origin, size: targetSize),
                    screens: screenPairs.map(\.visible),
                    minimum: minimum,
                    preferredScreen: targetScreen?.visibleFrame,
                    fallback: MiniBoxWindowPlacement.pointerScreen
                )
                applyPlacement(target, to: window, placement: placement, preferred: targetScreen != nil)
            } else if let placement {
                // Already visible on active Space & cursor monitor: keep user position; nudge only if clipped.
                if placement.letGo == nil, !Self.isWhole(window.frame, on: screens.map(\.visibleFrame)) {
                    fit(window, placement, frame: window.frame, preferred: screen?.visibleFrame)
                }
            }
        }

        if let panel = window as? NSPanel, panel.styleMask.contains(.nonactivatingPanel) {
            let isFullScreen = MiniBoxWindowPlacement.isFullScreenSpaceActive(on: targetScreen)
            panel.showInActiveSpaceWithoutSwitching(
                level: isFullScreen ? .floating : .normal,
                keepEverySpace: panel.collectionBehavior.contains(.canJoinAllSpaces),
                ignoresCycle: panel.collectionBehavior.contains(.ignoresCycle),
                claimKey: true
            )
        } else {
            window.showHere(restoreFullScreenPrimary: hadFullScreenPrimary)
        }

        guard !window.styleMask.contains(.fullScreen), let placement = windows.object(forKey: window), placement.letGo == nil else { return }
        let intended = window.frame
        if !Self.isWhole(intended, on: NSScreen.screens.map(\.visibleFrame)) {
            fit(window, placement, frame: intended)
        }
        let settledIntended = window.frame
        // Activation and the Space switch can move the window after this call returns. Put it back once it settles.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, window.isVisible, !window.styleMask.contains(.fullScreen),
                  let placement = self.windows.object(forKey: window), window.frame != settledIntended,
                  !NSScreen.screens.contains(where: { $0.visibleFrame.contains(window.frame) }) else { return }
            self.fit(window, placement, frame: settledIntended)
        }
    }

    /// The last frame the user left on that monitor. Without one, the last size at the same relative place.
    private func frame(for window: NSWindow, _ placement: Placement, on screen: NSScreen?) -> CGRect {
        let current = window.frame
        guard let screen, let key = placement.key else { return current }
        if let saved = UserDefaults.standard.string(forKey: Self.screenKey(key, screen)).map(NSRectFromString),
           MiniBoxWindowPlacement.overlap(saved, on: screen.visibleFrame) >= MiniBoxWindowPlacement.minimumOverlap { return saved }
        guard let home = MiniBoxWindowPlacement.owner(of: current, screens: MiniBoxWindowPlacement.screens) else { return current }
        return MiniBoxWindowLayout.carried(current, from: home, to: screen.visibleFrame)
    }

    static func screenKey(_ key: String, _ screen: NSScreen) -> String {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return "\(key).screen.\(number?.uint32Value ?? 0)-\(NSStringFromSize(screen.frame.size))"
    }

    @objc private func remember(_ notification: Notification) {
        guard !restoring, let window = notification.object as? NSWindow,
              windows.object(forKey: window) != nil, window.isVisible, !window.inLiveResize,
              !window.styleMask.contains(.fullScreen), !window.isMiniaturized, displays == Self.displaySet else { return }
        if let letGo = windows.object(forKey: window)?.letGo {
            restoring = true
            defer { restoring = false }
            return letGo(window)
        }
        // A drag released with part of the window off the screen slides back. A broken place is never saved.
        guard Self.isWhole(window.frame, on: NSScreen.screens.map(\.visibleFrame)) else {
            if NSEvent.pressedMouseButtons == 0 { DispatchQueue.main.async { [weak self, weak window] in
                if let self, let window { self.settle(window) }
            } }
            return
        }
        save(window, key: windows.object(forKey: window)?.key)
    }

    private func save(_ window: NSWindow, key: String?) {
        guard let key, displays == Self.displaySet else { return }
        UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: "\(key).\(displays)")
        if let screen = window.screen, screen.visibleFrame.contains(window.frame) {
            UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: Self.screenKey(key, screen))
        }
    }

    private static func isInHand(_ window: NSWindow) -> Bool {
        window.inLiveResize || MiniBoxWindowDrag.shared.isMoving(window) || (NSEvent.pressedMouseButtons != 0 && window.isKeyWindow)
    }

    @objc private func screensChanged() {
        restoring = true
        defer { restoring = false }
        displays = Self.displaySet
        for window in windows.keyEnumerator().allObjects.compactMap({ $0 as? NSWindow }) {
            // A window in the user's hand stays there; it settles when it is let go (R11).
            guard !Self.isInHand(window) else { continue }
            if let placement = windows.object(forKey: window) {
                if let letGo = placement.letGo { letGo(window) } else { restore(window, placement) }
            }
        }
    }

    public func arrange() {
        guard var area = Self.currentScreen?.visibleFrame else { return }
        // orderedWindows can omit auxiliary panels. Include every registered visible surface.
        let visible = NSApp.windows.filter {
            windows.object(forKey: $0) != nil && $0.isVisible && !$0.isMiniaturized && !$0.styleMask.contains(.fullScreen)
        }
        var tiles: [(NSWindow, Placement)] = []
        for window in visible {
            guard let placement = windows.object(forKey: window) else { continue }
            if window.frame.height <= 80 && area.height > window.frame.height + 24 {
                let bar = CGRect(x: area.midX - window.frame.width / 2, y: area.maxY - window.frame.height - 8,
                                 width: window.frame.width, height: window.frame.height)
                fit(window, placement, frame: bar, preferred: area)
                area.size.height -= bar.height + 8
            } else {
                tiles.append((window, placement))
            }
        }
        tiles.sort { $0.1.minimum.width > $1.1.minimum.width }
        let frames = MiniBoxWindowLayout.arranged(minimums: tiles.map { $0.1.minimum }, in: area)
        for ((window, placement), frame) in zip(tiles, frames) {
            fit(window, placement, frame: frame, preferred: area)
        }
    }
}
