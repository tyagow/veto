import AppKit
import SwiftUI

/// The large window of an app of this family, a crystal glass shell: it opens where the user left it, and always on a
/// screen that is there.
@MainActor
public final class MiniBoxShellWindow {
    public nonisolated static let minimum = NSSize(width: 720, height: 560)

    private let title: String
    /// Where its place and size are kept.
    private let key: String
    private let makeView: () -> AnyView
    /// Plain keys of the place on screen, before the focused view sees them (the Radar's lens keys, MainRadarKeys).
    private let routeKey: @MainActor (NSEvent, NSWindow) -> Bool
    public private(set) var window: NSWindow?
    private var lightObservers: [NSObjectProtocol] = []

    public init(title: String, key: String, routeKey: @escaping @MainActor (NSEvent, NSWindow) -> Bool = { _, _ in false },
                makeView: @escaping () -> AnyView) {
        self.title = title
        self.key = key
        self.routeKey = routeKey
        self.makeView = makeView
    }

    public func toggle() {
        if let window, window.isVisible, window.isKeyWindow, window.isOnActiveSpace { window.orderOut(nil) } else { show() }
    }

    /// True when reusing an existing main shell window from another macOS Space should recreate it cleanly
    /// on the current Space instead of asking WindowServer to move an already-bound Space surface.
    public nonisolated static func shouldRecreateWindowForActiveSpace(
        hasWindow: Bool,
        isVisible: Bool,
        isOnActiveSpace: Bool
    ) -> Bool {
        guard hasWindow else { return false }
        return !isOnActiveSpace
    }

    public func show(near pointer: CGPoint? = nil) {
        if let existing = self.window,
           Self.shouldRecreateWindowForActiveSpace(
               hasWindow: true,
               isVisible: existing.isVisible,
               isOnActiveSpace: existing.isOnActiveSpace
           ) {
            let preservedSize = existing.frame.size
            for token in lightObservers { NotificationCenter.default.removeObserver(token) }
            lightObservers.removeAll()
            existing.orderOut(nil)
            existing.contentView = nil
            existing.close()
            self.window = makeWindow(preferredSize: preservedSize)
        }
        let window = self.window ?? makeWindow()
        self.window = window
        // Anchor near the cursor when closed, miniaturized, off-Space, or on another monitor; keep user position once on this screen.
        MiniBoxWindowPolicy.shared.show(window, on: MiniBoxWindowPolicy.currentScreen, near: pointer)
        Self.centerTrafficLights(in: window)
    }

    private func makeWindow(preferredSize: NSSize? = nil) -> NSWindow {
        let visible = MiniBoxWindowPolicy.currentScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let defaultSize = NSSize(width: min(1240, MiniBoxWindowLayout.grid(visible.width * 0.88)),
                                 height: min(800, MiniBoxWindowLayout.grid(visible.height * 0.88)))
        let size = preferredSize.map {
            NSSize(
                width: min(visible.width, max(Self.minimum.width, $0.width)),
                height: min(visible.height, max(Self.minimum.height, $0.height))
            )
        } ?? defaultSize
        let window = MiniBoxShellPanel(contentRect: MiniBoxWindowLayout.centered(size, in: visible),
                                     styleMask: MiniBoxWindowPolicy.style.union(.nonactivatingPanel),
                                     backing: .buffered, defer: false)
        window.routeKey = { [routeKey, weak window] event in window.map { routeKey(event, $0) } ?? false }
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.isFloatingPanel = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .fullScreenAllowsTiling]
        window.appearance = NSAppearance(named: .darkAqua)
        // AppKit samples behind the clear host and draws the outer shadow around its non-opaque silhouette.
        window.isOpaque = false
        window.backgroundColor = .clear
        let host = NSHostingView(rootView: makeView())
        host.sizingOptions = []
        // Mask the AppKit blur as well as the SwiftUI content. AppKit owns the outer window shadow.
        host.wantsLayer = true
        host.layer?.cornerRadius = MiniBoxTheme.GlassShell.windowRadius
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        window.contentView = host
        MiniBoxWindowDragInstaller.install(on: window)
        MiniBoxWindowPolicy.shared.install(window, key: key, minimum: Self.minimum)
        // AppKit lays the window buttons out again after a resize or full screen; put them back in the glass bar each time.
        for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification, NSWindow.didExitFullScreenNotification,
                     NSWindow.didBecomeKeyNotification] {
            lightObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated { if let window { Self.centerTrafficLights(in: window) } }
            })
        }
        Self.centerTrafficLights(in: window)
        return window
    }

    /// The height of the glass bar the window buttons sit in, at 100% text.
    public nonisolated static let trafficLightBarHeight: CGFloat = 44
    /// The bar height each window last reported; larger text makes the bar taller.
    private static var barHeights: [ObjectIdentifier: CGFloat] = [:]

    /// Called by the glass bar with its real height, so the buttons follow the text size.
    public static func setBarHeight(_ height: CGFloat, for window: NSWindow) {
        guard height > 0, barHeights[ObjectIdentifier(window)] != height else { return }
        barHeights[ObjectIdentifier(window)] = height
        centerTrafficLights(in: window)
    }

    /// Centers the close, minimize and zoom buttons on the 44 pt glass bar, 14 pt from the left edge.
    static func centerTrafficLights(in window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton), let container = close.superview?.superview else { return }
        let height = barHeights[ObjectIdentifier(window)] ?? trafficLightBarHeight
        var frame = container.frame
        frame.size.height = height
        frame.origin.y = window.frame.height - height
        if container.frame != frame { container.frame = frame }
        let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for (index, type) in buttons.enumerated() {
            guard let button = window.standardWindowButton(type) else { continue }
            let origin = trafficLightOrigin(index: index, buttonSize: button.frame.size, superviewHeight: button.superview?.frame.height ?? height,
                                            barHeight: height)
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }

    /// Where a window button sits in its titlebar view: 14 pt from the left, 20 pt apart, centered on the bar.
    public nonisolated static func trafficLightOrigin(index: Int, buttonSize: NSSize, superviewHeight: CGFloat,
                                               barHeight: CGFloat = trafficLightBarHeight) -> NSPoint {
        let barTop = superviewHeight - barHeight
        return NSPoint(x: 14 + CGFloat(index) * 20, y: (barTop + (barHeight - buttonSize.height) / 2).rounded())
    }

}

/// Non-activating panel so opening on any Space (even over native fullscreen) never jumps desktops.
/// A key the place on screen routes never reaches the focused view; every other key goes on as before.
/// Local key monitors (a reading's own digit keys, the large viewer, the Radar's Esc order) run before this.
final class MiniBoxShellPanel: NSPanel {
    var routeKey: (@MainActor (NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        MiniBoxWindowPolicy.shared.isLetGo(self) ? VetoPlace.reachable(frameRect, on: MiniBoxWindowPlacement.screens)
            : MiniBoxWindowPlacement.constrain(frameRect, in: self) { super.constrainFrameRect(frameRect, to: screen) }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, routeKey?(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if NSApp?.isActive != true, event.type == .keyDown {
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
                performClose(nil)
                return true
            }
            if MiniBoxNonActivatingKeyHelper.handleStandardEditShortcut(event, from: self) {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Tells the window how tall the bar is, so its close, minimize and zoom buttons stay centered on it.
public struct MiniBoxTrafficLightAnchor: NSViewRepresentable {
    /// Room for the close, minimize and zoom buttons of the window.
    public static let width: CGFloat = 78
    let height: CGFloat

    public init(height: CGFloat) { self.height = height }

    public func makeNSView(context: Context) -> NSView { NSView() }

    public func updateNSView(_ view: NSView, context: Context) {
        let height = height
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window { MiniBoxShellWindow.setBarHeight(height, for: window) }
        }
    }
}
