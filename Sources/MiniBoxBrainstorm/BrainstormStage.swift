import SwiftUI
import AppKit
import MiniBoxCore
import MiniBoxPresentation

/// The whole conversation stays on the display where it was opened.
@MainActor
final class BrainstormStage {
    static let level = NSWindow.Level.statusBar
    let session: BrainstormSession
    let preferences: PresentationPreferences
    var onMicrophone: () -> Void = {}
    var onWrite: ((String) -> Void)?
    private(set) var panel: BrainstormPanel?
    var isShown: Bool { panel?.isVisible == true }
    var isTyping: Bool { input.isOn }
    private let input = BrainstormTyping()

    init(session: BrainstormSession, preferences: PresentationPreferences) {
        self.session = session
        self.preferences = preferences
        session.onTidy = { [weak self] in self?.fit() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.fit() }
        }
    }

    private func fit() {
        guard let panel, let area = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        panel.setFrame(place.frame(on: area) ?? area, display: true)
        dress()
    }

    private let place = VetoPlace("brainstorm")

    /// The whole display, or a window in its middle.
    private func zoom() {
        guard let panel, let area = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        panel.setFrame(VetoPlace.covers(panel.frame, area) ? MiniBoxWindowPlacement.centered(VetoPlace.free(on: area.size), in: area) : area, display: true)
        place.settle(panel)
        dress()
    }

    /// Beside the other windows it does not cover the messages of the system.
    private func dress() {
        guard let panel, let area = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let isFree = !VetoPlace.covers(panel.frame, area)
        panel.level = isFree ? .floating : Self.level
        panel.hasShadow = isFree
        if isFree { panel.styleMask.insert(.resizable) } else { panel.styleMask.remove(.resizable) }
    }

    func prepare(frame: CGRect) -> BrainstormPanel {
        if let panel { return panel }
        let window = BrainstormPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        MiniBoxWindowShellHost.prepare(window, followSystemAppearance: true)
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.title = L("Pensar")
        window.level = Self.level
        window.onUndo = { [weak self] in self?.session.undo() }
        window.onEscape = { [weak self] in self?.escape() }
        let host = NSHostingView(rootView: VetoThinkSheet(stage: self, input: input).miniBoxDisplay())
        host.sizingOptions = []
        window.contentView = host
        window.onZoom = { [weak self] in self?.zoom() }
        window.onResized = { [weak self] in self.map { stage in stage.panel.map(stage.place.settle) } }
        var policy = place.dragging()
        policy.onEnd = { [weak self] in self?.place.settle($0); self?.dress() }
        MiniBoxWindowDragInstaller.install(on: window, policy: policy)
        panel = window
        return window
    }

    func show(near pointer: CGPoint) {
        let screens = NSScreen.screens
        guard let index = MiniBoxWindowPlacement.screenIndex(for: pointer, frames: screens.map(\.frame)) else { return }
        let screen = screens[index]
        let window = prepare(frame: screen.visibleFrame)
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        window.setFrame(place.frame(on: screen.visibleFrame) ?? screen.visibleFrame, display: true)
        dress()
        window.orderFrontRegardless()
        // A selection still belongs to the previous application until capture completes.
        if session.status != .reading { window.makeKey() }
        window.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
    }

    func hide() {
        let hadKey = panel?.isKeyWindow == true
        input.isOn = false
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        if hadKey, NSWorkspace.shared.frontmostApplication != .current { NSApp.deactivate() }
    }

    func write() {
        guard isShown else { return }
        panel?.makeKey()
        input.isOn = true
    }

    func escape() {
        if session.showsHelp { session.showsHelp = false }
        else if session.showsTranscript { session.showsTranscript = false }
        else if !session.board.drawing.isEmpty { session.closeDrawing() }
        else if session.showsPlan { session.showsPlan = false }
        else if input.isOn { input.isOn = false }
        else { session.onClose() }
    }

    func writePlan() {
        guard session.board.hasPlan else { return }
        onWrite?(session.board.markdown)
    }

    /// Coordinates in the scroll content, before it is clipped to the left column.
    struct Places { var bar: CGRect, options: [CGRect] = [], idea: CGRect? = nil, side: CGRect? = nil, drawing: CGRect? = nil, help: CGRect? = nil }

    static func places(options: Int, side: BrainstormSession.Side?, hasDrawing: Bool, hasHelp: Bool,
                       style: PresentationStyle, on area: CGRect) -> Places {
        let layout = VetoSheetLayout(size: area.size, form: .cheia, text: style.text)
        let x = area.minX + layout.left.minX, y = area.minY, width = layout.left.width
        let bar = CGRect(x: x, y: y, width: width, height: 60 * style.text)
        var result = Places(bar: bar)
        let height = max(150, (layout.left.height - bar.height - 36) / 3)
        result.options = (0..<options).map { i in
            CGRect(x: x, y: bar.maxY + 12 + CGFloat(i) * (height + 12), width: width, height: height)
        }
        let place = layout.place.offsetBy(dx: area.minX, dy: area.minY)
        if hasHelp { result.help = place }
        else if hasDrawing { result.drawing = place }
        else if side != nil { result.side = place }
        return result
    }
}

@MainActor @Observable
final class BrainstormTyping { var isOn = false }

// minibox-audit:ignore APPKIT-004 -- The class only: the one site that makes it installs MiniBoxWindowDragInstaller
final class BrainstormPanel: NSPanel, NSWindowDelegate {
    var onEscape: () -> Void = {}
    var onZoom: () -> Void = {}
    var onResized: () -> Void = {}
    override func zoom(_ sender: Any?) { onZoom() }
    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backing, defer: flag)
        delegate = self
    }
    func windowDidEndLiveResize(_ notification: Notification) { onResized() }
    func windowWillResize(_ sender: NSWindow, to size: NSSize) -> NSSize {
        NSSize(width: max(size.width, VetoPlace.minimum.width), height: max(size.height, VetoPlace.minimum.height))
    }
    var onUndo: () -> Void = {}

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func cancelOperation(_ sender: Any?) { onEscape() }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            if event.keyCode == 53 { return onEscape() }
            let isEmpty = (firstResponder as? NSTextView)?.string.isEmpty ?? true
            if isEmpty, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "z" { return onUndo() }
            if MiniBoxNonActivatingKeyHelper.handleStandardEditShortcut(event, from: self) { return }
        }
        super.sendEvent(event)
    }
}
