import AppKit
import Carbon.HIToolbox
import os
import SwiftUI

/// The dot that stays at the edge of the screen, and the actions it opens.
/// It never activates MiniBox, so the app in front keeps its selection and its cursor.
@MainActor
public final class MiniBoxCenterController: NSObject {
    public static let openActionID = "minibox.center"
    public static let spatialActionID = "minibox.center.spatial"
    /// ⌥⇧Space
    public static let defaultHotkey = HotkeyDescriptor(keyCode: 49, carbonModifiers: 2560)
    /// ⌥⇧G
    public static let defaultSpatialHotkey = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_G),
        carbonModifiers: UInt32(optionKey | shiftKey)
    )

    private enum Key {
        static let hidden = "minibox.center.hidden"
        static let x = "minibox.center.x"
        static let y = "minibox.center.y"
        static let removed = "minibox.center.removedActions"
        static let steered = "minibox.center.steeredByHand"
    }

    let model = MiniBoxCenterModel()
    /// Reads the screen and proposes actions. Nil when nothing private can read it.
    public var ideas: (() -> AsyncStream<MiniBoxCenterAction>?)?
    /// The strip opened or closed. The big panel uses the same camera and gives it up meanwhile.
    public var onSpatialChange: ((Bool) -> Void)?
    private static let ideaCount = 3
    /// Tests give a pointer of their own.
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    private var thinking: Task<Void, Never>?
    private let defaults: UserDefaults
    private let actions: () -> [MiniBoxCenterAction]
    private var dotPanel: NSPanel?
    private var calm: Bool { MiniBoxCalmLook.isEnabled(in: defaults) }
    private var outsideMonitors: [Any] = []
    private var cursorMonitors: [Any] = []
    private var screenFollower = MiniBoxCenterScreenFollower()
    private var screenDwellTask: Task<Void, Never>?
    private var dotScale: CGFloat = 0
    private var bloomPanel: CenterPanel?
    var hasPresentedPanel: Bool { bloomPanel != nil }
    private(set) var intent: Task<Void, Never>?
    private var isDragging = false
    package var traceCount: (() async -> Int?)?
    /// The last things the person opened, to go on from the dot.
    package var traceRecents: () -> [MiniBoxCenterAction] = { [] }
    private var recents: [MiniBoxCenterAction] = []
    package var traceStill: () -> Bool = { false }
    private var motion = MiniBoxCenterMotion()
    private var link: CADisplayLink?
    private var lastFrame = 0.0
    private var origin = CGPoint.zero
    private var pointerCounts = false
    private var outside = 0.0
    private var peekDwellTask: Task<Void, Never>?
    private var hiddenActions: [MiniBoxCenterAction] = []
    /// What the tools do now. The dot draws the most urgent status; its actions come first when the Central opens.
    let activity: MiniBoxCenterActivity
    private var labelPanel: CenterPanel?
    private var labelScale: CGFloat = 0
    private var observesActivity = false

    private var face: MiniBoxCenterFace { model.face }
    /// The app adds its own lines at the end of the right-click menu.
    public var onMenu: ((NSMenu) -> Void)?

    public let spatialModel = MiniBoxSpatialOrbitModel()
    private let spatialPipeline = MiniBoxSpatialCameraPipeline()
    private var spatialEngine: SpatialLauncherEngine?
    private var spatialPanel: CenterPanel?
    private var spatialLink: CADisplayLink?
    private var spatialLastFrameTime: Double = 0
    private var spatialConfirmTask: Task<Void, Never>?
    private var spatialFlashTask: Task<Void, Never>?
    private var spatialMouseOrigin: CGPoint = .zero
    private var spatialMouseMovedAt: Double?
    private var spatialLastMousePos: CGPoint = .zero
    private var spatialLastProcessedSeq: UInt64 = 0
    /// The item of the MiniBox strip to return to from the Mac controls.
    private var spatialVetoFocus: Int?
    private var spatialLastProcessedTime: Double = -1
    private var spatialRequiredModifiers: NSEvent.ModifierFlags = []
    private var spatialMonitorTokens: [Any] = []

    public init(defaults: UserDefaults = .standard, activity: MiniBoxCenterActivity? = nil, face: MiniBoxCenterFace = .miniBox,
                actions: @escaping () -> [MiniBoxCenterAction]) {
        self.defaults = defaults
        self.actions = actions
        self.activity = activity ?? .shared
        super.init()
        model.face = face
        model.onPress = { [weak self] in self?.pressed() }
        model.onPick = { [weak self] in self?.pick($0) }
        model.onPickPeekRow = { [weak self] actionBlock in
            guard let self else { return }
            let tookKeys = self.bloomPanel?.takesKeys == true
            self.close()
            if tookKeys { self.stop() }
            Task {
                try? await Task.sleep(for: .milliseconds(60))
                actionBlock()
            }
        }
        model.onExpandAccessible = { [weak self] in self?.openAccessibleMenu() }
    }

    /// Each AI request has its own lifetime, even across overlapping conversations.
    public enum Signal: Sendable { case started(UUID), finished(UUID), cancelled(UUID) }
    private static weak var active: MiniBoxCenterController?
    public static func signal(_ event: Signal) { active?.model.signal(event) }

    /// How many items wait for the user. The dot shows it.
    public var badge: Int {
        get { model.badge }
        set { if model.badge != newValue { model.badge = newValue } }
    }

    public var warning: String? {
        get { model.warning }
        set { if model.warning != newValue { model.warning = newValue } }
    }

    public var isDotVisible: Bool {
        get { !defaults.bool(forKey: Key.hidden) }
        set {
            defaults.set(!newValue, forKey: Key.hidden)
            activity.isDotVisible = newValue
            activity.calmDot = newValue
            if newValue {
                placeDot()
            } else {
                screenDwellTask?.cancel()
                dotPanel?.orderOut(nil)
                labelPanel?.orderOut(nil)
                activity.orbFrame = nil
                activity.orbScreenVisibleFrame = nil
            }
        }
    }

    private var scale: CGFloat { MiniBoxDisplayScale.shared.metrics.text }
    private var removed: Set<String> { Set(defaults.stringArray(forKey: Key.removed) ?? []) }
    var shownActions: [MiniBoxCenterAction] { actions().filter { !removed.contains($0.id) } }

    /// Splits enabled actions into curated primary ring (Radar, Chat, Voz, Refinar, Capturar, Reuniões)
    /// plus secondary actions (`Estúdio`, `Replay`, etc.) gated behind an inline `+ Mais` / `Menos` toggle.
    static func orbitalActions(from all: [MiniBoxCenterAction],
                               status: [MiniBoxCenterAction],
                               expanded: Bool, first: [String] = MiniBoxCenterFace.miniBox.first) -> (visible: [MiniBoxCenterAction], hidden: [MiniBoxCenterAction]) {
        var primary: [MiniBoxCenterAction] = []
        var used: Set<String> = []
        for id in first {
            if let match = all.first(where: { $0.id == id && !$0.isWaiting && !used.contains($0.id) }) {
                primary.append(match)
                used.insert(match.id)
            }
        }
        let secondary = all.filter { !used.contains($0.id) && !$0.isWaiting }
        guard !secondary.isEmpty else {
            return (status + primary, [])
        }
        let toggle = MiniBoxCenterAction(
            id: MiniBoxCenterModel.moreToggleActionID,
            title: expanded ? L("Menos") : L("Mais"),
            detail: expanded ? L("Voltar para as ações principais") : secondary.prefix(2).map(\.title).joined(separator: ", ") + (secondary.count > 2 ? " e +\(secondary.count - 2)" : ""),
            key: "\0",
            symbol: expanded ? "chevron.up" : "plus",
            color: MiniBoxTheme.FloatingOrb.causticCyan,
            placement: .more
        ) {}
        if expanded {
            return (status + primary + secondary + [toggle], [])
        } else {
            return (status + primary + [toggle], secondary)
        }
    }

    public func start() {
        Self.active = self
        activity.isDotVisible = isDotVisible
        activity.calmDot = isDotVisible
        observeActivity()
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(follow), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(follow), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(follow),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(lookChanged),
                                               name: UserDefaults.didChangeNotification, object: defaults)
        startCursorTracking()
        follow()
        if face.usesCamera { MiniBoxSpatialCameraPipeline.prewarmVisionRequestsInBackground() }
    }

    func stopMonitoring() {
        screenDwellTask?.cancel()
        screenDwellTask = nil
        for monitor in cursorMonitors { NSEvent.removeMonitor(monitor) }
        cursorMonitors.removeAll()
        stop()
    }

    @objc nonisolated private func lookChanged() {
        Task { @MainActor [weak self] in self?.refreshLook() }
    }

    private func refreshLook() {
        model.status = currentStatus
        placeLabel()
    }

    private func startCursorTracking() {
        guard cursorMonitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.handlePointerScreenCheck() }
        }) { cursorMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handlePointerScreenCheck() }
            return event
        }) { cursorMonitors.append(local) }
    }

    private func handlePointerScreenCheck() {
        guard isDotVisible, !isDragging, !model.isOpen, bloomPanel == nil else { return }
        let current = screen(for: pointer())
        let key = screenKey(for: current)
        if key == screenFollower.activeScreenKey, dotPanel?.isVisible == true {
            _ = screenFollower.observe(screenKey: key, at: CACurrentMediaTime())
            return
        }
        switch screenFollower.observe(screenKey: key, at: CACurrentMediaTime()) {
        case .stay:
            break
        case .move:
            screenDwellTask?.cancel()
            placeDot(animateRelocation: true)
        case .scheduleCheck(let delay):
            screenDwellTask?.cancel()
            screenDwellTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(max(20, Int((delay * 1000).rounded()))))
                guard !Task.isCancelled else { return }
                self?.handlePointerScreenCheck()
            }
        }
    }

    /// The dot goes to the screen where the pointer is, at the same place of it.
    @objc private func follow() {
        guard isDotVisible, !isDragging, !model.isOpen, bloomPanel == nil else { return }
        screenDwellTask?.cancel()
        _ = screenFollower.observe(screenKey: screenKey(for: screen(for: pointer())), at: CACurrentMediaTime(), immediate: true)
        placeDot(animateRelocation: false)
    }

    func screen(for point: CGPoint) -> NSScreen? {
        let screens = NSScreen.screens
        if let index = MiniBoxWindowPlacement.screenIndex(for: point, frames: screens.map(\.frame)) {
            return screens[index]
        }
        return NSScreen.main
    }

    private func screenKey(for screen: NSScreen?) -> String? {
        guard let screen else { return nil }
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return "\(number?.uint32Value ?? 0):\(NSStringFromRect(screen.visibleFrame))"
    }

    private var visible: CGRect {
        screen(for: pointer())?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    /// The place is kept as a share of the free area, so it means the same on every screen. The first one is the right side.
    func dotCenter(in visible: CGRect) -> CGPoint {
        let room = visible.insetBy(dx: MiniBoxCenterLayout.inset(scale), dy: MiniBoxCenterLayout.inset(scale))
        func share(_ key: String, _ usual: Double) -> CGFloat { min(1, max(0, defaults.object(forKey: key) as? Double ?? usual)) }
        return CGPoint(x: room.minX + room.width * share(Key.x, 1), y: room.minY + room.height * share(Key.y, 0.6))
    }

    private func placeDot(animateRelocation: Bool = false) {
        let side = face.drawing == .trace ? 60 : MiniBoxCenterLayout.dotSide(scale)
        if dotScale != scale {
            dotPanel?.orderOut(nil)
            dotPanel = nil
        }
        activity.calmDot = isDotVisible
        let panel = dotPanel ?? makeDot()
        dotScale = scale
        dotPanel = panel
        let targetScreen = screen(for: pointer())
        screenFollower.syncCurrent(screenKey: screenKey(for: targetScreen))
        let area = targetScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let center = dotCenter(in: area)
        let targetFrame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        let jumpedMonitors = panel.isVisible && hypot(panel.frame.midX - targetFrame.midX, panel.frame.midY - targetFrame.midY) > 120
        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: true)
        }
        panel.orderFrontRegardless()
        activity.orbFrame = targetFrame
        activity.orbScreenVisibleFrame = area
        if face.drawing == .orbit, animateRelocation, jumpedMonitors, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else if panel.alphaValue != 1 {
            panel.alphaValue = 1
        }
        placeLabel()
    }

    // MARK: Status

    private var currentStatus: MiniBoxCenterStatus? {
        face.drawing == .orbit && calm ? MiniBoxCenterModel.calmStatus(activity) : activity.current
    }

    private func observeActivity() {
        guard !observesActivity else { return }
        observesActivity = true
        followActivity()
    }

    private func followActivity() {
        let current = withObservationTracking { currentStatus } onChange: { [weak self] in
            Task { @MainActor in self?.followActivity() }
        }
        if model.isOpen, model.subject == nil, (model.status?.actions != current?.actions || model.status?.kind != current?.kind) {
            let fixed = shownActions
            let first: [MiniBoxCenterAction] = current.map { status in
                let taken = Set(fixed.map(\.key))
                return status.actions.map { item in
                    let free = !taken.contains(item.key)
                    return MiniBoxCenterAction(id: "status." + item.id, title: item.title, detail: item.detail,
                                               key: free ? item.key : "\0", symbol: item.symbol, color: item.tint,
                                               shortcut: free ? String(item.key).uppercased() : "", perform: item.perform)
                }
            } ?? []
            let split = face.drawing == .trace
                ? (visible: MiniBoxCenterTraceMenu.ordered(fixed + recents, status: first), hidden: [MiniBoxCenterAction]())
                : Self.orbitalActions(from: fixed, status: first, expanded: model.showsMore, first: face.first)
            hiddenActions = split.hidden
            model.actions = split.visible
            if let existing = model.layout {
                let updated = MiniBoxCenterLayout(count: split.visible.count, lead: first.count,
                                                  dot: existing.dot, area: existing.area, scale: scale)
                model.layout = updated
                motion.resize(to: split.visible.count, at: existing.dot)
                model.drops = motion.drops
            }
            model.hot = face.drawing == .trace ? model.traceMatches.first : nil
            if model.traceIsCard { refreshCard() }
            if model.actions.isEmpty { close() }
        }
        if model.status != current { model.status = current }
        placeLabel()
    }

    /// The words of the status sit beside the dot, on the side with more room. They take no clicks.
    private func placeLabel() {
        guard isDotVisible, model.status != nil, !model.isOpen, let dot = dotPanel, dot.isVisible else {
            labelPanel?.orderOut(nil)
            return
        }
        let area = dot.screen?.visibleFrame ?? visible
        let leading = dot.frame.midX > area.midX
        let trace = face.drawing == .trace
        let width = trace ? min(440 * scale, area.width - dot.frame.width) : 236 * scale
        let height = max(dot.frame.height, 64 * scale)
        if labelScale != scale { labelPanel?.orderOut(nil); labelPanel = nil }
        let panel = labelPanel ?? makeLabel()
        labelScale = scale
        labelPanel = panel
        (panel.contentView as? NSHostingView<MiniBoxCenterStatusLabel>)?.rootView =
            MiniBoxCenterStatusLabel(model: model, scale: scale, leading: leading)
        let gap: CGFloat = trace ? 0 : 4 * scale
        let x = leading ? dot.frame.minX - gap - width : dot.frame.maxX + gap
        panel.setFrame(CGRect(x: x, y: dot.frame.midY - height / 2, width: width, height: height), display: true)
        panel.orderFrontRegardless()
    }

    private func makeLabel() -> CenterPanel {
        let panel = CenterPanel()
        if face.drawing == .trace {
            let host = NSHostingView(rootView: MiniBoxCenterTraceStatus(model: model).environment(\.miniboxScale, MiniBoxScaleMetrics(text: scale)))
            host.sizingOptions = []
            panel.contentView = host
            panel.title = face.name
            return panel
        }
        panel.ignoresMouseEvents = true
        let host = NSHostingView(rootView: MiniBoxCenterStatusLabel(model: model, scale: scale, leading: true))
        host.sizingOptions = []
        panel.contentView = host
        panel.title = L("Estado da Central do MiniBox")
        return panel
    }

    /// The status actions as Central actions. A letter one of the Central's own actions uses is left out.
    private func statusActions(taken: Set<Character>) -> [MiniBoxCenterAction] {
        guard let status = currentStatus else { return [] }
        return status.actions.map { item in
            let free = !taken.contains(item.key)
            return MiniBoxCenterAction(id: "status." + item.id, title: item.title, detail: item.detail,
                                       key: free ? item.key : "\0", symbol: item.symbol, color: item.tint,
                                       shortcut: free ? String(item.key).uppercased() : "", perform: item.perform)
        }
    }

    private func makeDot() -> NSPanel {
        let panel = CenterPanel()
        let view = face.drawing == .trace ? AnyView(MiniBoxCenterTraceDot(model: model, still: traceStill))
            : AnyView(MiniBoxCenterDot(model: model, scale: scale))
        let host = CenterDotHost(rootView: view)
        host.sizingOptions = []
        host.pointer = pointer
        host.onEnter = { [weak self] in
            self?.model.isHoveringDot = true
            self?.hover(true)
        }
        host.onExit = { [weak self] in
            self?.model.isHoveringDot = false
            self?.hover(false)
        }
        host.onClick = { [weak self] in self?.pressed() }
        host.onDrag = { [weak self] in self?.drag(to: $0, ended: $1) }
        host.onMenu = { [weak self] in self?.showMenu($0) }
        panel.contentView = host
        panel.title = face.name
        return panel
    }

    // MARK: Open and close

    func hover(_ inside: Bool) {
        intent?.cancel()
        guard inside, !isDragging, !model.isOpen else { return }
        // A pointer that only passes by must not open it.
        intent = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(85))
            guard !Task.isCancelled, let self, !self.isDragging, !self.model.isOpen else { return }
            if let dotPanel = self.dotPanel, dotPanel.isVisible {
                guard dotPanel.frame.insetBy(dx: -8, dy: -8).contains(self.pointer()) else { return }
            }
            self.open()
        }
    }

    func pressed() {
        intent?.cancel()
        openDirectChat()
    }

    private func openDirectChat() {
        if let chatAction = actions().first(where: { $0.id == face.clickID }) {
            if model.isOpen {
                close()
                stop()
            }
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            Task { @MainActor in
                chatAction.perform()
            }
            return
        }
        if model.isOpen {
            close()
        } else {
            model.onExpandAccessible()
        }
    }

    /// Opened by a shortcut, the actions appear around the pointer and take the keyboard: one letter starts an action.
    /// The fixed actions are there at once. The private AI fills the kept places when it has read the screen.
    public func toggleAtPointer() {
        if spatialModel.isOpen { return closeSpatialOrbit() }
        if !model.isOpen && MiniBoxSpatialConfig.load(from: defaults).enabledForCenterShortcut {
            summonSpatialOrbit()
            return
        }
        if model.isOpen { return close() }
        // Ask first: the app in front still owns the keyboard and its selection.
        MiniBoxTextBridge.rememberFrontmostExternalApp()
        let front = NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : $0.localizedName }
        open(atPointer: front ?? "", ideas: ideas?())
    }

    func open(atPointer subject: String? = nil, ideas: AsyncStream<MiniBoxCenterAction>? = nil, atClick: Bool = false, takeKeys: Bool = false) {
        MiniBoxTextBridge.rememberFrontmostExternalApp()
        let keyboard = subject != nil
        let fixed = shownActions
        // During a recording or a question its actions come first: Pausar, Parar, Ver transcrição.
        let first = statusActions(taken: Set(fixed.map(\.key)))
        let lead: Int
        let list: [MiniBoxCenterAction]
        let secondaryHidden: [MiniBoxCenterAction]
        if face.drawing == .trace {
            lead = 0
            recents = traceRecents()
            list = MiniBoxCenterTraceMenu.ordered(fixed + recents, status: first)
            secondaryHidden = []
        } else if keyboard || ideas != nil {
            let extra = ideas == nil ? 0 : Self.ideaCount
            lead = extra
            list = first + (0..<extra).map(MiniBoxCenterAction.waiting) + fixed
            secondaryHidden = []
        } else {
            lead = 0
            let split = Self.orbitalActions(from: fixed, status: first, expanded: model.showsMore, first: face.first)
            list = split.visible
            secondaryHidden = split.hidden
        }
        guard !list.isEmpty else { return }
        intent?.cancel()
        stop()
        hiddenActions = secondaryHidden

        let area = keyboard ? visible : dotPanel.flatMap { $0.isVisible ? $0.screen?.visibleFrame : nil } ?? visible
        let mouse = pointer()
        let room = area.insetBy(dx: MiniBoxCenterLayout.inset(scale), dy: MiniBoxCenterLayout.inset(scale))
        let dot: CGPoint
        if keyboard || atClick {
            dot = CGPoint(x: min(room.maxX, max(room.minX, mouse.x)), y: min(room.maxY, max(room.minY, mouse.y)))
        } else if isDragging, let frame = dotPanel?.frame {
            dot = CGPoint(x: frame.midX, y: frame.midY)
        } else if let frame = dotPanel?.frame, dotPanel?.isVisible == true, area.contains(CGPoint(x: frame.midX, y: frame.midY)) {
            dot = CGPoint(x: frame.midX, y: frame.midY)
        } else {
            dot = dotCenter(in: area)
        }
        let accessible = keyboard || takeKeys
        let pinnedAccessible = takeKeys && !keyboard
        model.isAccessibleOpen = pinnedAccessible
        model.hot = pinnedAccessible ? list.indices.first(where: { !list[$0].isWaiting }) : nil
        model.subject = subject
        model.gone = []
        model.actions = list
        if face.drawing == .trace {
            openTrace(above: dot, area: area, takeKeys: accessible || dotPanel?.isVisible == true, asCard: !accessible && !atClick)
            return
        }
        model.layout = MiniBoxCenterLayout(count: list.count, lead: lead + first.count, dot: dot, area: area, scale: scale)
        motion.start(list.count, at: dot)
        model.drops = motion.drops
        model.isOpen = true
        origin = mouse
        pointerCounts = !accessible
        outside = 0

        let panel = CenterPanel()
        panel.takesKeys = accessible
        panel.card = accessible
        panel.onKey = { [weak self] in self?.handle($0) ?? false }
        panel.onResign = { [weak self] in self?.close() }
        // It covers the screen, and only an action under the pointer receives a click. All other clicks go to the app behind.
        panel.ignoresMouseEvents = true
        let host = CenterBloomHost(rootView: MiniBoxCenterBloom(model: model))
        host.peekRectInWindow = { [weak self] in
            guard let self, let panel = self.bloomPanel, let screenRect = self.model.peekFrame else { return nil }
            return panel.convertFromScreen(screenRect)
        }
        host.onClick = { [weak self] in
            guard let self, let hot = model.canPick(model.hot) else { return }
            pick(hot)
        }
        host.sizingOptions = []
        panel.contentView = host
        panel.title = L("Ações: \(face.name)")
        panel.setFrame(area, display: true)
        bloomPanel = panel
        installOutsideDismissMonitors(for: panel)
        panel.orderFrontRegardless()
        if accessible { panel.makeKey() }
        dotPanel?.orderFrontRegardless()
        labelPanel?.orderOut(nil)
        lastFrame = 0
        link = panel.contentView?.displayLink(target: self, selector: #selector(frame))
        link?.add(to: .main, forMode: .common)
        guard let ideas else { return }
        let offset = first.count
        thinking = Task { [weak self] in
            guard let model = self?.model, !Task.isCancelled else { return }
            let id = UUID()
            model.signal(.started(id))
            var next = 0
            defer { model.signal(next > 0 && !Task.isCancelled ? .finished(id) : .cancelled(id)) }
            for await idea in ideas {
                guard model.isOpen, !Task.isCancelled, next < Self.ideaCount else { return }
                model.actions[offset + next] = idea
                next += 1
            }
            guard !Task.isCancelled, next < Self.ideaCount else { return }
            model.gone = Set((offset + next)..<(offset + Self.ideaCount))
        }
    }

    private func openTrace(above dot: CGPoint, area: CGRect, takeKeys: Bool, asCard: Bool) {
        model.layout = nil
        model.hot = asCard ? MiniBoxCenterTraceCard.parts(model.actions, face: face).order.first : 0
        model.traceIsCard = asCard
        model.isOpen = true
        model.traceWaiting = nil
        model.traceClosed = false
        model.traceSearch = nil
        let front = NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : $0 }
        model.traceFront = front.flatMap { app in app.localizedName.flatMap { name in app.icon.map { (name, $0) } } }
        let panel = CenterPanel()
        panel.takesKeys = takeKeys
        panel.card = true
        panel.onKey = { [weak self] in self?.handle($0) ?? false }
        panel.onResign = { [weak self] in self?.close() }
        panel.appearance = nil
        panel.title = L("Ações do Veto")
        bloomPanel = panel
        if asCard { placeCard(beside: dot, area: area) }
        if !model.traceIsCard { placeMenu(above: dot, area: area) }
        labelPanel?.orderOut(nil)
        installOutsideDismissMonitors(for: panel)
        if takeKeys {
            panel.orderFrontRegardless()
            panel.makeKey()
            outside = 0
            lastFrame = 0
            followPointer()
        }
        if let traceCount {
            thinking = Task { [weak self] in
                let count = await traceCount()
                guard !Task.isCancelled, let self, model.isOpen else { return }
                model.traceWaiting = count
                model.traceClosed = count == nil
            }
        }
    }

    private func followPointer() {
        link?.invalidate()
        link = bloomPanel?.contentView?.displayLink(target: self, selector: #selector(frame))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 15, preferred: 15)
        link?.add(to: .main, forMode: .common)
    }

    /// At the height of the dot, with the first action right beside it: the pointer only goes sideways.
    private func placeCard(beside dot: CGPoint, area: CGRect) {
        let toLeft = dot.x > area.midX
        model.traceAnchor = UnitPoint(x: toLeft ? 1 : 0, y: 0)
        let host = NSHostingView(rootView: MiniBoxCenterTraceCard(model: model) { [weak self] in self?.showWholeTrace() }
            .environment(\.miniboxScale, MiniBoxScaleMetrics(text: scale)))
        let size = host.fittingSize, side = 30 + MiniBoxCenterTraceCard.gap
        // On a small display with large text the whole menu opens: it scrolls, and the card does not.
        guard size.height <= area.height - 16, size.width <= area.width - side - 30 else { return model.traceIsCard = false }
        host.sizingOptions = []
        bloomPanel?.contentView = host
        // What is happening now comes over the first action, and does not push it away from the dot.
        let now = CGFloat(MiniBoxCenterTraceCard.parts(model.actions, face: face).now.count)
        let top = dot.y + (12 + 34 + (now == 0 ? 0 : now * 44 + 13)) * scale
        let y = max(area.minY + 8, min(top - size.height, area.maxY - 8 - size.height))
        bloomPanel?.setFrame(CGRect(x: toLeft ? dot.x - side - size.width : dot.x + side, y: y, width: size.width, height: size.height), display: true)
    }

    private func placeMenu(above dot: CGPoint, area: CGRect) {
        let host = NSHostingView(rootView: MiniBoxCenterTraceMenu(model: model) { [weak self] in self?.backFromTrace() }
            .environment(\.miniboxScale, MiniBoxScaleMetrics(text: scale)))
        host.sizingOptions = []
        bloomPanel?.contentView = host
        model.traceColumns = MiniBoxCenterTraceMenu.columns(in: area.size, scale: scale)
        let size = MiniBoxCenterTraceMenu.size(model.actions, in: area.size, scale: scale)
        let fitsAbove = dot.y + 38 + size.height <= area.maxY
        let fitsBelow = dot.y - 38 - size.height >= area.minY
        let side = dot.x > area.midX ? dot.x - size.width - 38 : dot.x + 38
        let proposedX = fitsAbove || fitsBelow ? dot.x - size.width / 2 : side
        let x = max(area.minX, min(proposedX, area.maxX - size.width))
        let proposedY = fitsAbove ? dot.y + 38 : fitsBelow ? dot.y - 38 - size.height : dot.y - size.height / 2
        let y = max(area.minY, min(proposedY, area.maxY - size.height))
        model.traceAnchor = UnitPoint(x: min(1, max(0, (dot.x - x) / size.width)), y: min(1, max(0, 1 - (dot.y - y) / size.height)))
        bloomPanel?.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), display: true)
    }

    private var tracePlace: (dot: CGPoint, area: CGRect) {
        let frame = dotPanel?.frame ?? bloomPanel?.frame ?? .zero
        return (CGPoint(x: frame.midX, y: frame.midY), dotPanel?.screen?.visibleFrame ?? visible)
    }

    /// A reading that began or ended while the card is open changes its first lines.
    private func refreshCard() {
        guard model.isOpen, bloomPanel != nil else { return }
        let place = tracePlace
        placeCard(beside: place.dot, area: place.area)
        if !model.traceIsCard { placeMenu(above: place.dot, area: place.area) }
        if link != nil { followPointer() }
    }

    /// From the card to every action. It was asked for with a click, so it stays until a choice, esc or a click outside.
    func showWholeTrace(searching: Bool = false) {
        guard model.isOpen, model.traceIsCard, bloomPanel != nil else { return }
        let place = tracePlace
        model.traceIsCard = false
        model.hot = 0
        model.traceSearch = searching ? "" : nil
        model.isAccessibleOpen = true
        placeMenu(above: place.dot, area: place.area)
        if link != nil { followPointer() }
    }

    private func backFromTrace() {
        if model.traceSearch != nil { model.traceSearch = nil; model.hot = 0; return }
        close()
    }

    func openAccessibleMenu() {
        open(atPointer: nil, ideas: nil, atClick: false, takeKeys: true)
    }

    private func installOutsideDismissMonitors(for panel: CenterPanel) {
        let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: presses, handler: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.model.isOpen else { return }
                let pt = self.pointer()
                if self.dotPanel?.frame.contains(pt) == true { return }
                if self.model.peekFrame?.insetBy(dx: -8, dy: -8).contains(pt) == true { return }
                // Passive hover panels pass non-hovered clicks through; dismissing cleanly prevents stranded blooms.
                if self.bloomPanel?.ignoresMouseEvents == true || self.model.hot == nil {
                    self.close()
                }
            }
        }) { outsideMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: presses, handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.model.isOpen else { return }
                let pt = self.pointer()
                if self.model.peekFrame?.insetBy(dx: -8, dy: -8).contains(pt) == true { return }
                if event.window !== self.bloomPanel, event.window !== self.dotPanel {
                    self.close()
                } else if event.window === self.bloomPanel, self.model.hot == nil, self.model.traceSearch == nil {
                    self.close()
                }
            }
            return event
        }) { outsideMonitors.append(local) }
    }

    private func updateHoverPeek(for hot: Int?, layout: MiniBoxCenterLayout) {
        guard !model.isAccessibleOpen, model.isOpen else {
            clearHoverPeek()
            return
        }
        guard let hot, model.actions.indices.contains(hot), layout.slots.indices.contains(hot),
              let builder = model.actions[hot].hoverPeek else {
            clearHoverPeek()
            return
        }
        if model.peekAnchorIndex == hot, model.activePeek != nil {
            return
        }
        clearHoverPeek()
        peekDwellTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled, let self, self.model.isOpen, self.model.hot == hot,
                  let currentLayout = self.model.layout,
                  self.model.actions.indices.contains(hot),
                  currentLayout.slots.indices.contains(hot) else {
                return
            }
            guard let peek = builder() else { return }
            self.model.activePeek = peek
            self.model.peekAnchorIndex = hot
            self.model.peekFrame = MiniBoxCenterLayout.peekFrame(
                for: currentLayout.slots[hot],
                rowCount: peek.rows.count,
                in: currentLayout.area,
                scale: currentLayout.scale
            )
        }
    }

    private func clearHoverPeek() {
        peekDwellTask?.cancel()
        peekDwellTask = nil
        if model.activePeek != nil || model.peekAnchorIndex != nil || model.peekFrame != nil {
            model.activePeek = nil
            model.peekAnchorIndex = nil
            model.peekFrame = nil
        }
    }

    /// One picture of the screen: read the pointer, then move every icon a little.
    @objc private func frame(_ link: CADisplayLink) {
        guard let panel = bloomPanel else { return stop() }
        let time = lastFrame == 0 ? 1.0 / 60 : link.timestamp - lastFrame
        lastFrame = link.timestamp
        let mouse = pointer()
        if face.drawing == .trace {
            let near = panel.frame.insetBy(dx: -12, dy: -12).contains(mouse) ||
                dotPanel?.frame.insetBy(dx: -12, dy: -12).contains(mouse) == true
            outside = near ? 0 : outside + time
            if !model.isAccessibleOpen && outside > 0.38 { close() }
            return
        }
        if hypot(mouse.x - origin.x, mouse.y - origin.y) > 4 { pointerCounts = true }
        guard let layout = model.layout else { return stop() }
        let reads = model.isOpen && pointerCounts && !isDragging
        let inPeekZone: Bool = {
            guard reads,
                  model.activePeek != nil,
                  let anchor = model.peekAnchorIndex,
                  let peekRect = model.peekFrame,
                  layout.slots.indices.contains(anchor) else {
                return false
            }
            return MiniBoxCenterLayout.isPointerInPeekCorridor(
                mouse,
                satellite: layout.slots[anchor].point,
                peekFrame: peekRect,
                scale: layout.scale
            )
        }()
        if reads {
            let detectedHot = layout.action(at: mouse, now: model.hot).flatMap { model.gone.contains($0) ? nil : $0 }
            let hot: Int? = inPeekZone ? model.peekAnchorIndex : detectedHot
            if hot != model.hot {
                model.hot = hot
                if hot != nil {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                updateHoverPeek(for: hot, layout: layout)
            }
            if !model.isAccessibleOpen {
                let onDot = dotPanel?.frame.insetBy(dx: -12, dy: -12).contains(mouse) == true
                outside = (layout.isNear(mouse) || onDot || inPeekZone) ? 0 : outside + time
                if outside > 0.38 { close() }
            }
        }
        let ignores = !(reads && (model.canPick(model.hot) != nil || inPeekZone) && model.isOpen)
        if panel.ignoresMouseEvents != ignores { panel.ignoresMouseEvents = ignores }
        let isMoving = motion.step(time, layout, hot: model.hot, pointer: reads ? mouse : nil, isOpen: model.isOpen,
                                   showsNames: !isDragging, gone: model.gone, waiting: model.waiting, isCalm: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if motion.drops != model.drops { model.drops = motion.drops }
        if !isMoving, !model.isOpen {
            stop()
        } else if !isMoving, model.isOpen {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 15, preferred: 15)
        } else {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
    }

    private func stop() {
        thinking?.cancel()
        clearHoverPeek()
        for monitor in outsideMonitors { NSEvent.removeMonitor(monitor) }
        outsideMonitors.removeAll()
        activity.isCalmCardVisible = false
        model.showsMore = false
        model.isAccessibleOpen = false
        hiddenActions = []
        link?.invalidate()
        link = nil
        bloomPanel?.onResign = nil
        bloomPanel?.orderOut(nil)
        bloomPanel = nil
    }

    func close() {
        guard model.isOpen else { return }
        thinking?.cancel()
        clearHoverPeek()
        model.isOpen = false
        model.hot = nil
        model.isAccessibleOpen = false
        bloomPanel?.onResign = nil
        bloomPanel?.ignoresMouseEvents = true
        if bloomPanel?.takesKeys == true {
            bloomPanel?.resignKey()
            bloomPanel?.takesKeys = false
        }
        if face.drawing == .trace { stop() }
        placeLabel()
    }

    func pick(_ index: Int) {
        guard model.isOpen, model.canPick(index) != nil else { return }
        let action = model.actions[index]
        if action.id == MiniBoxCenterModel.moreToggleActionID {
            toggleMoreActions()
            return
        }
        // close() clears key eligibility before the exit transition finishes.
        let tookKeys = bloomPanel?.takesKeys == true
        close()
        if tookKeys { stop() }
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            action.perform()
        }
    }

    private func toggleMoreActions() {
        guard model.isOpen, let existing = model.layout else { return }
        model.showsMore.toggle()
        let fixed = shownActions
        let first = statusActions(taken: Set(fixed.map(\.key)))
        let split = Self.orbitalActions(from: fixed, status: first, expanded: model.showsMore, first: face.first)
        hiddenActions = split.hidden
        model.actions = split.visible
        model.layout = MiniBoxCenterLayout(count: split.visible.count, lead: first.count, dot: existing.dot, area: existing.area, scale: scale)
        motion.resize(to: split.visible.count, at: existing.dot)
        model.drops = motion.drops
        model.hot = nil
        outside = 0
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    func handle(_ event: NSEvent) -> Bool {
        let count = model.actions.count
        guard count > 0 else { return false }
        if face.drawing == .trace {
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "f" {
                if model.traceIsCard { showWholeTrace(searching: true) } else { model.traceSearch = "" }
                return true
            }
            if model.traceSearch != nil {
                let matches = model.traceMatches
                switch event.keyCode {
                case 53: backFromTrace()
                case 36, 76:
                    if let hot = model.canPick(model.hot), matches.contains(hot) { pick(hot) }
                case 125, 126:
                    guard !matches.isEmpty else { return true }
                    let current = matches.firstIndex(of: model.hot ?? -1) ?? 0
                    model.hot = matches[(current + (event.keyCode == 125 ? 1 : -1) + matches.count) % matches.count]
                default: return false
                }
                return true
            }
        }
        if face.drawing == .trace, model.traceIsCard, (123...126).contains(event.keyCode) || event.keyCode == 48 {
            model.hot = MiniBoxCenterTraceCard.move(model.hot, by: event.keyCode == 48 ? 125 : event.keyCode, in: MiniBoxCenterTraceCard.parts(model.actions, face: face).order)
            return true
        }
        if face.drawing == .trace, (123...126).contains(event.keyCode) {
            model.hot = MiniBoxCenterTraceMenu.move(model.hot, by: event.keyCode, in: model.actions, columns: model.traceColumns)
            return true
        }
        switch event.keyCode {
        case 53: face.drawing == .trace ? backFromTrace() : close()
        case 36, 49, 76: pick(model.canPick(model.hot) ?? model.actions.firstIndex { $0.id == face.clickID } ?? count - 1)
        case 125, 124, 48: model.hot = ((model.hot ?? -1) + 1) % count
        case 126, 123: model.hot = ((model.hot ?? 0) + count - 1) % count
        default:
            guard let letter = event.charactersIgnoringModifiers?.lowercased().first else { return false }
            if let index = model.actions.firstIndex(where: { $0.key == letter }) {
                pick(index)
                return true
            }
            if let hidden = hiddenActions.first(where: { $0.key == letter }) {
                close()
                stop()
                Task {
                    try? await Task.sleep(for: .milliseconds(60))
                    hidden.perform()
                }
                return true
            }
            return false
        }
        return true
    }

    // MARK: - Spatial Gaze & Hand Orbit (⌥⇧G)

    static let panelActionID = MiniBoxPanelController.openActionID

    public static func spatialOrbitActions(from all: [MiniBoxCenterAction]) -> [MiniBoxCenterAction] {
        var result: [MiniBoxCenterAction] = []
        var usedIDs: Set<String> = []
        for action in all where action.id.hasPrefix("status.") && !action.isWaiting {
            result.append(action)
            usedIDs.insert(action.id)
        }
        let preferredOrder = [
            "ticker",
            "accounts",
            "fleet",
            "snapshot",
            "place.meetings",
            "place.studio",
            "place.replay",
        ]
        for targetID in preferredOrder where result.count < 8 {
            if let match = all.first(where: { $0.id == targetID && !usedIDs.contains($0.id) && !$0.isWaiting }) {
                result.append(match)
                usedIDs.insert(match.id)
            }
        }
        for action in all where result.count < 8 && !usedIDs.contains(action.id) && !action.isWaiting && action.id != panelActionID {
            result.append(action)
            usedIDs.insert(action.id)
        }
        return result
    }

    static let spatialMacID = "spatial.mac"
    static let spatialBackID = "spatial.back"

    /// The controls of the Mac are one item of the strip. The first item there goes back.
    static func spatialLayers(actions: [MiniBoxCenterAction]) -> (veto: [MiniBoxCenterAction], mac: [MiniBoxCenterAction]) {
        let mac = MiniBoxCenterAction(
            id: spatialMacID, title: "Mac", detail: L("Som, mídia e mesas"), key: "\0",
            symbol: "macbook", color: MiniBoxTheme.signalGreen
        ) {}
        let back = MiniBoxCenterAction(
            id: spatialBackID, title: L("Voltar"), detail: L("Aos atalhos do \(MiniBoxHost.name)"), key: "\0",
            symbol: "chevron.backward", color: MiniBoxTheme.FloatingOrb.causticCyan
        ) {}
        return (actions + [mac], [back] + MiniBoxSystemControl.makeCenterActions())
    }

    public func summonSpatialOrbit(requestPermission: Bool = true) {
        if spatialPanel?.isVisible == true && spatialModel.isOpen {
            closeSpatialOrbit()
            return
        }

        MiniBoxTextBridge.rememberFrontmostExternalApp()
        close()
        stop()
        closeSpatialOrbit()

        let mouse = pointer()
        let activeScreen = screen(for: mouse)
        let area = activeScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let displayID = (activeScreen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { "display-\($0.uint32Value)" } ?? "main"

        let fixed = shownActions
        let first = statusActions(taken: Set(fixed.map(\.key)))
        // The panel has its own fixed item, so it takes the place of no shortcut.
        let panelItem = fixed.filter { $0.id == Self.panelActionID }
        let chosen = Self.spatialOrbitActions(from: first + fixed)
        guard !chosen.isEmpty else { return }
        let (actions, macActions) = Self.spatialLayers(actions: chosen + panelItem)
        spatialVetoFocus = nil

        let config = MiniBoxSpatialConfig.load(from: defaults)
        let activeHotkey = MiniAppRegistry.persistedHotkey(
            forActionID: Self.spatialActionID,
            defaultHotkey: Self.defaultSpatialHotkey,
            defaults: defaults
        ) ?? Self.defaultSpatialHotkey
        let hotkeyText = activeHotkey.displayString
        let requiredMods = activeHotkey.modifierFlags
        let modifiersHeld = !requiredMods.isEmpty && NSEvent.modifierFlags.contains(requiredMods)
        let startHoldMode = config.holdReleaseEnabled && modifiersHeld
        spatialRequiredModifiers = startHoldMode ? requiredMods : []
        spatialLastProcessedSeq = 0
        spatialLastProcessedTime = -1

        spatialModel.prepare(
            actions: actions,
            macActions: macActions,
            isHoldMode: startHoldMode,
            hotkeyLabel: hotkeyText,
            launcherMode: config.launcherMode,
            handSwipeSensitivity: config.handSwipeSensitivity
        )
        spatialModel.leanSign = config.invertHandSwipeX ? -1 : 1
        spatialModel.lesson = defaults.bool(forKey: Key.steered) ? nil : SpatialLesson()
        spatialModel.availableWidth = area.width - 24
        spatialModel.onPick = { [weak self] idx in self?.confirmSpatial(idx, kind: .pointer) }
        spatialModel.onDismiss = { [weak self] in self?.closeSpatialOrbit() }
        spatialModel.onAdjustSensitivity = { [weak self] value in self?.updateSpatialSwipeSensitivity(value) }
        spatialModel.onHoverIndex = { [weak self] idx in self?.hoverSpatialIndex(idx) }
        spatialModel.onStepSelection = { [weak self] delta in self?.stepSpatialSelection(delta) }
        spatialModel.onToggleLayer = { [weak self] in self?.toggleSpatialLayer() }

        onSpatialChange?(true)
        let panel = CenterPanel()
        panel.takesKeys = true
        panel.card = true
        panel.hasShadow = false
        panel.onKey = { [weak self] in self?.handleSpatialKey($0) ?? false }
        panel.onResign = { [weak self] in
            guard let self else { return }
            if self.spatialModel.cameraStatus == .permissionNotDetermined {
                return
            }
            self.closeSpatialOrbit()
        }

        let host = CenterCardHost(
            rootView: MiniBoxSpatialLauncherView(model: spatialModel)
                .miniBoxDisplay(showsToast: false)
        )
        host.sizingOptions = []
        let fitting = host.fittingSize
        let dockFallbackW = max(680, CGFloat(actions.count) * 90 + 44) * scale
        let fallbackW: CGFloat = config.launcherMode == .handSwipeMenu ? dockFallbackW : 580 * scale
        let fallbackH: CGFloat = config.launcherMode == .handSwipeMenu ? 310 * scale : 620 * scale
        let width = max(360, min(area.width - 24, ceil(fitting.width > 0 ? fitting.width : fallbackW)))
        let height = max(240, min(area.height - 24, ceil(fitting.height > 0 ? fitting.height : fallbackH)))
        let rect = CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
        panel.setFrame(MiniBoxWindowPlacement.fit(rect, on: area, margin: 12), display: true)
        panel.contentView = host
        spatialPanel = panel

        spatialMouseOrigin = mouse
        spatialLastMousePos = mouse
        spatialMouseMovedAt = nil

        let now = CACurrentMediaTime()
        spatialEngine = SpatialLauncherEngine(
            sectorCount: actions.count,
            displayID: displayID,
            config: config,
            summonedAt: now,
            isHoldMode: startHoldMode
        )
        spatialPipeline.start(
            preferBuiltInCamera: config.preferBuiltInCamera,
            requestPermissionIfNeeded: requestPermission,
            handOnly: config.launcherMode == .handSwipeMenu
        )
        let initialCam = spatialPipeline.latestSnapshot()
        spatialModel.cameraStatus = initialCam.status
        if initialCam.status == .permissionNotDetermined {
            panel.level = .floating
        }

        let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: presses, handler: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.spatialModel.cameraStatus != .permissionNotDetermined else { return }
                self.closeSpatialOrbit()
            }
        }) {
            spatialMonitorTokens.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: presses, handler: { [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window !== self.spatialPanel { self.closeSpatialOrbit() }
            }
            return event
        }) {
            spatialMonitorTokens.append(local)
        }

        panel.orderFrontRegardless()
        panel.makeKey()

        spatialLastFrameTime = 0
        let displayLink = panel.contentView?.displayLink(target: self, selector: #selector(spatialFrame))
        displayLink?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        displayLink?.add(to: .main, forMode: .common)
        spatialLink = displayLink
    }

    public func releaseSpatialOrbit() {
        guard spatialModel.isOpen,
              spatialModel.confirmedIndex == nil,
              var engine = spatialEngine else {
            return
        }
        let event = engine.handleShortcutRelease(at: CACurrentMediaTime())
        spatialEngine = engine
        spatialModel.isHoldMode = engine.isHoldMode
        if case let .fire(sector, kind) = event {
            confirmSpatial(sector, kind: kind)
        }
    }

    public func closeSpatialOrbit() {
        spatialConfirmTask?.cancel()
        spatialConfirmTask = nil
        spatialFlashTask?.cancel()
        spatialFlashTask = nil
        for token in spatialMonitorTokens { NSEvent.removeMonitor(token) }
        spatialMonitorTokens.removeAll()
        spatialLink?.invalidate()
        spatialLink = nil
        if let times = spatialEngine?.steering.times {
            SpatialHandReport.write("steering", times: times, pipeline: spatialPipeline)
        }
        spatialPipeline.stop()
        spatialEngine = nil
        spatialModel.isOpen = false
        spatialModel.confirmedIndex = nil
        spatialModel.lastActionFlashID = nil
        spatialModel.dismissProgress = 0
        spatialModel.activeGestureLabel = nil
        guard let closing = spatialPanel else { return }
        closing.onResign = nil
        closing.orderOut(nil)
        spatialPanel = nil
        onSpatialChange?(false)
    }

    private func toggleSpatialLayer() {
        guard spatialModel.isOpen,
              spatialModel.confirmedIndex == nil,
              !spatialModel.macActions.isEmpty else {
            return
        }
        spatialFlashTask?.cancel()
        spatialFlashTask = nil

        let nextLayer: SpatialDockLayer = (spatialModel.activeLayer == .veto) ? .mac : .veto
        if nextLayer == .mac { spatialVetoFocus = spatialModel.focusedIndex }
        spatialModel.activeLayer = nextLayer
        let count = spatialModel.actions.count
        if nextLayer == .veto, let spatialVetoFocus, spatialModel.actions.indices.contains(spatialVetoFocus) {
            spatialModel.focusedIndex = spatialVetoFocus
        }
        let centerSlot = spatialModel.focusedIndex ?? (count > 1 ? count / 2 : 0)
        spatialEngine?.setSectorCount(count, focused: centerSlot)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)

        if let panel = spatialPanel {
            let activeScreen = panel.screen ?? screen(for: pointer())
            let area = activeScreen?.visibleFrame ?? visible
            let dockFallbackW = max(680, CGFloat(count) * 90 + 44) * scale
            panel.contentView?.layoutSubtreeIfNeeded()
            let fitting = panel.contentView?.fittingSize ?? .zero
            let desiredW: CGFloat = spatialModel.launcherMode == .handSwipeMenu
                ? dockFallbackW
                : (fitting.width > 0 ? fitting.width : 580 * scale)
            let desiredH: CGFloat = fitting.height > 0
                ? fitting.height
                : (spatialModel.launcherMode == .handSwipeMenu ? 310 * scale : 620 * scale)
            let width = max(360, min(area.width - 24, ceil(desiredW)))
            let height = max(240, min(area.height - 24, ceil(desiredH)))
            let rect = CGRect(
                x: panel.frame.midX - width / 2,
                y: panel.frame.midY - height / 2,
                width: width,
                height: height
            )
            panel.setFrame(MiniBoxWindowPlacement.fit(rect, on: area, margin: 12), display: true)
        }
    }

    @objc private func spatialFrame(_ link: CADisplayLink) {
        guard let panel = spatialPanel, spatialModel.isOpen else { return closeSpatialOrbit() }
        let dt = spatialLastFrameTime == 0 ? (1.0 / 60.0) : max(1.0 / 240.0, min(1.0 / 20.0, link.timestamp - spatialLastFrameTime))
        spatialLastFrameTime = link.timestamp

        let mouse = pointer()
        if hypot(mouse.x - spatialLastMousePos.x, mouse.y - spatialLastMousePos.y) > 2.5 {
            if hypot(mouse.x - spatialMouseOrigin.x, mouse.y - spatialMouseOrigin.y) > 14 {
                spatialMouseMovedAt = link.timestamp
            }
            spatialLastMousePos = mouse
        }

        let cam = spatialPipeline.latestSnapshot()
        spatialModel.cameraStatus = cam.status
        if cam.status != .permissionNotDetermined && panel.level != .statusBar {
            panel.level = .statusBar
        }

        if let engine = spatialEngine,
           engine.isHoldMode,
           !spatialRequiredModifiers.isEmpty,
           !NSEvent.modifierFlags.contains(spatialRequiredModifiers) {
            releaseSpatialOrbit()
            if spatialModel.confirmedIndex != nil || !spatialModel.isOpen { return }
        }

        if spatialModel.confirmedIndex == nil {
            let mouseOverrideRecent = spatialMouseMovedAt.map { link.timestamp - $0 < 0.45 } ?? false
            if let sample = cam.sample, var engine = spatialEngine {
                let isFreshFrame = sample.sequenceNumber != 0
                    ? (sample.sequenceNumber != spatialLastProcessedSeq)
                    : (sample.timestamp != spatialLastProcessedTime)
                var res: (event: SpatialEngineEvent, snapshot: SpatialEngineSnapshot)
                if isFreshFrame {
                    spatialLastProcessedSeq = sample.sequenceNumber
                    spatialLastProcessedTime = sample.timestamp
                    res = engine.step(sample: sample)
                } else {
                    res = engine.advanceDwellTick(dt: dt)
                }
                if res.event == .none || res.event == .sectorChanged(res.snapshot.focusedSector) {
                    let moved = engine.steer(to: link.targetTimestamp)
                    res = (moved.event == .none ? res.event : moved.event, moved.snapshot)
                }
                spatialEngine = engine

                spatialModel.launcherMode = res.snapshot.launcherMode
                spatialModel.modality = res.snapshot.modality
                spatialModel.hasPupils = res.snapshot.hasPupils
                spatialModel.isCalibratingNeutral = res.snapshot.isCalibratingNeutral
                spatialModel.isPinched = res.snapshot.isPinched
                spatialModel.handDetected = res.snapshot.handDetected
                spatialModel.isPinchArmed = res.snapshot.isPinchArmed
                spatialModel.pinchProgress = res.snapshot.pinchProgress
                spatialModel.pinchTargetLocked = res.snapshot.pinchTargetLocked
                spatialModel.confidence = res.snapshot.confidence
                spatialModel.dwellProgress = res.snapshot.dwellProgress
                spatialModel.swipeProgress = res.snapshot.swipeProgress
                spatialModel.handRailPosition = res.snapshot.handRailPosition
                spatialModel.pinchAperture = res.snapshot.pinchAperture
                spatialModel.handNormalizedX = res.snapshot.handNormalizedX
                spatialModel.dismissProgress = res.snapshot.dismissProgress
                if spatialModel.steering != res.snapshot.steering { spatialModel.steering = res.snapshot.steering }
                if var lesson = spatialModel.lesson {
                    let isFirstTime = lesson.observe(sample.hand, res.snapshot.steering.phase, at: link.timestamp)
                    if lesson != spatialModel.lesson { spatialModel.lesson = lesson }
                    if isFirstTime { defaults.set(true, forKey: Key.steered) }
                }
                spatialModel.activeGestureLabel = res.snapshot.activeGestureLabel
                if res.snapshot.lastSwipeDirection != 0 {
                    spatialModel.lastSwipeDirection = res.snapshot.lastSwipeDirection
                }

                if res.snapshot.launcherMode == .handSwipeMenu {
                    spatialModel.focusedIndex = res.snapshot.focusedSector
                    if case let .sectorChanged(newSector) = res.event, newSector != nil {
                        spatialModel.swipeFlashUntil = link.timestamp + 0.28
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                } else if res.snapshot.modality == .hand || res.snapshot.handDetected || !mouseOverrideRecent {
                    spatialModel.pointerVector = res.snapshot.filteredVector
                    spatialModel.focusedIndex = res.snapshot.focusedSector
                    if case let .sectorChanged(newSector) = res.event, newSector != nil {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                }
                if case let .fire(sector, kind) = res.event {
                    confirmSpatial(sector, kind: kind)
                } else if case .dismiss = res.event {
                    closeSpatialOrbit()
                    return
                }
            }

            if spatialModel.launcherMode == .gazeOrbit,
               !cam.status.isUsable || mouseOverrideRecent,
               let engine = spatialEngine {
                let radius = max(120.0, Double(min(panel.frame.width, panel.frame.height)) * 0.34)
                let vec = CGPoint(
                    x: max(-1.2, min(1.2, (mouse.x - panel.frame.midX) / radius)),
                    y: max(-1.2, min(1.2, (mouse.y - panel.frame.midY) / radius))
                )
                let hovered = engine.resolveSector(for: vec, current: spatialModel.focusedIndex)
                if hovered != spatialModel.focusedIndex {
                    spatialModel.focusedIndex = hovered
                    if hovered != nil {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                }
                spatialModel.pointerVector = vec
            }
        }

        spatialModel.stepPhysics(dt: dt, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    private func confirmSpatial(_ index: Int, kind _: SpatialConfirmKind) {
        guard spatialModel.isOpen,
              spatialModel.confirmedIndex == nil,
              spatialModel.actions.indices.contains(index) else {
            return
        }
        let action = spatialModel.actions[index]
        if action.id == Self.spatialMacID || action.id == Self.spatialBackID {
            spatialModel.focusedIndex = index
            spatialEngine?.resetAfterRepeatableFire()
            toggleSpatialLayer()
            return
        }
        if spatialModel.activeLayer == .mac && action.isRepeatable {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            spatialModel.focusedIndex = index
            spatialModel.lastActionFlashID = action.id
            spatialModel.confirmFlashProgress = 0
            spatialEngine?.resetAfterRepeatableFire()
            action.perform()

            spatialFlashTask?.cancel()
            spatialFlashTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(320))
                guard let self, !Task.isCancelled else { return }
                if self.spatialModel.lastActionFlashID == action.id {
                    self.spatialModel.lastActionFlashID = nil
                }
            }
            return
        }

        spatialPipeline.stop()
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        spatialModel.focusedIndex = index
        spatialModel.confirmedIndex = index
        spatialModel.confirmFlashProgress = 0

        spatialConfirmTask?.cancel()
        spatialConfirmTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(95))
            guard let self, !Task.isCancelled else { return }
            self.closeSpatialOrbit()
            action.perform()
        }
    }

    private func recenterSpatialGaze() {
        guard var engine = spatialEngine else { return }
        let snap = spatialPipeline.latestSnapshot()
        engine.resetNeutralPoseFromCurrent(face: snap.sample?.face)
        spatialEngine = engine
        spatialModel.pointerVector = .zero
        spatialModel.focusedIndex = nil
        spatialModel.dwellProgress = 0
        spatialModel.recenteredFlashUntil = CACurrentMediaTime() + 0.75
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func updateSpatialSwipeSensitivity(_ rawValue: Double) {
        let clamped = min(1.0, max(0.05, rawValue))
        spatialModel.handSwipeSensitivity = clamped
        var updated = MiniBoxSpatialConfig.load(from: defaults)
        updated.handSwipeSensitivity = clamped
        updated.save(to: defaults)
        spatialEngine?.updateConfig(updated)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func hoverSpatialIndex(_ idx: Int) {
        guard spatialModel.confirmedIndex == nil, spatialModel.actions.indices.contains(idx) else { return }
        if spatialModel.focusedIndex != idx {
            let count = spatialModel.actions.count
            let railPos = count > 1 ? Double(idx) / Double(count - 1) : 0.5
            spatialModel.focusedIndex = idx
            spatialModel.handRailPosition = railPos
            spatialModel.displayedRailPosition = railPos
            spatialEngine?.setFocusedSector(idx)
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    private func stepSpatialSelection(_ delta: Int) {
        let count = spatialModel.actions.count
        guard count > 0, spatialModel.confirmedIndex == nil else { return }
        let current = spatialModel.focusedIndex ?? 0
        let next = ((current + delta) % count + count) % count
        let railPos = count > 1 ? Double(next) / Double(count - 1) : 0.5
        spatialModel.focusedIndex = next
        spatialModel.handRailPosition = railPos
        spatialModel.displayedRailPosition = railPos
        spatialModel.lastSwipeDirection = delta >= 0 ? 1 : -1
        spatialModel.swipeFlashUntil = CACurrentMediaTime() + 0.24
        spatialEngine?.setFocusedSector(next)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func handleSpatialKey(_ event: NSEvent) -> Bool {
        let count = spatialModel.actions.count
        guard count > 0 else { return false }
        switch Int(event.keyCode) {
        case kVK_Escape:
            closeSpatialOrbit()
        case kVK_Space:
            if spatialModel.launcherMode == .gazeOrbit {
                recenterSpatialGaze()
            } else if let focused = spatialModel.focusedIndex {
                confirmSpatial(focused, kind: .keyboard)
            }
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let focused = spatialModel.focusedIndex {
                confirmSpatial(focused, kind: .keyboard)
            }
        case kVK_Tab:
            toggleSpatialLayer()
        case kVK_RightArrow, kVK_DownArrow:
            stepSpatialSelection(1)
        case kVK_LeftArrow, kVK_UpArrow:
            stepSpatialSelection(-1)
        case kVK_ANSI_Minus, kVK_ANSI_KeypadMinus:
            let presets = HandSwipeSensitivityPreset.allCases
            let cur = HandSwipeSensitivityPreset.nearest(to: spatialModel.handSwipeSensitivity)
            if let idx = presets.firstIndex(of: cur), idx > 0 {
                updateSpatialSwipeSensitivity(presets[idx - 1].sensitivityValue)
            }
        case kVK_ANSI_Equal, kVK_ANSI_KeypadPlus:
            let presets = HandSwipeSensitivityPreset.allCases
            let cur = HandSwipeSensitivityPreset.nearest(to: spatialModel.handSwipeSensitivity)
            if let idx = presets.firstIndex(of: cur), idx < presets.count - 1 {
                updateSpatialSwipeSensitivity(presets[idx + 1].sensitivityValue)
            }
        default:
            if let chars = event.charactersIgnoringModifiers?.lowercased(), let ch = chars.first {
                if let num = Int(String(ch)), num >= 1, num <= count {
                    confirmSpatial(num - 1, kind: .keyboard)
                    return true
                }
                if let idx = spatialModel.actions.firstIndex(where: { $0.key == ch }) {
                    confirmSpatial(idx, kind: .keyboard)
                    return true
                }
                if ch == "r", spatialModel.launcherMode == .gazeOrbit {
                    recenterSpatialGaze()
                    return true
                }
            }
            return false
        }
        return true
    }

    // MARK: Place and choices

    /// While the dot moves, the icons follow it and change form with the place. A drop near an edge sticks to it.
    private func drag(to point: CGPoint, ended: Bool) {
        guard let panel = dotPanel else { return }
        isDragging = !ended
        intent?.cancel()
        if !model.isOpen, !ended { open() }
        model.hot = nil
        outside = 0
        let targetScreen = screen(for: point)
        let area = targetScreen?.visibleFrame ?? visible
        let room = area.insetBy(dx: MiniBoxCenterLayout.inset(scale), dy: MiniBoxCenterLayout.inset(scale))
        var center = CGPoint(x: min(room.maxX, max(room.minX, point.x)), y: min(room.maxY, max(room.minY, point.y)))
        if ended {
            let pull = 44 * scale
            if center.x - room.minX < pull { center.x = room.minX } else if room.maxX - center.x < pull { center.x = room.maxX }
            if center.y - room.minY < pull { center.y = room.minY } else if room.maxY - center.y < pull { center.y = room.maxY }
            defaults.set(Double((center.x - room.minX) / max(1, room.width)), forKey: Key.x)
            defaults.set(Double((center.y - room.minY) / max(1, room.height)), forKey: Key.y)
            screenFollower.syncCurrent(screenKey: screenKey(for: targetScreen))
        }
        if model.isOpen {
            model.layout = MiniBoxCenterLayout(count: model.actions.count, dot: center, area: area, scale: scale)
            if let bloomPanel, bloomPanel.frame != area { bloomPanel.setFrame(area, display: true) }
        }
        let place = CGPoint(x: center.x - panel.frame.width / 2, y: center.y - panel.frame.height / 2)
        let updatedFrame = CGRect(origin: place, size: panel.frame.size)
        guard ended else {
            panel.setFrameOrigin(place)
            activity.orbFrame = updatedFrame
            activity.orbScreenVisibleFrame = area
            return
        }
        activity.orbFrame = updatedFrame
        activity.orbScreenVisibleFrame = area
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrameOrigin(place)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.activity.orbFrame = updatedFrame
                self?.activity.orbScreenVisibleFrame = area
                self?.placeLabel()
            }
        }
    }

    private func showMenu(_ event: NSEvent) {
        guard let view = dotPanel?.contentView else { return }
        close()
        let menu = NSMenu()
        if let chat = actions().first(where: { $0.id == face.clickID }) {
            let chatItem = NSMenuItem(title: face.clickTitle, action: #selector(openDirectChatFromMenu), keyEquivalent: "")
            chatItem.representedObject = chat.shortcut
            chatItem.target = self
            menu.addItem(chatItem)
        }
        let expandItem = NSMenuItem(title: L("Abrir menu de ações"), action: #selector(openAccessibleFromMenu), keyEquivalent: "")
        expandItem.target = self
        menu.addItem(expandItem)

        let quickActions = shownActions
        if !quickActions.isEmpty {
            let quickRoot = NSMenuItem(title: L("Ações rápidas"), action: nil, keyEquivalent: "")
            let quickSub = NSMenu(title: L("Ações rápidas"))
            for action in quickActions {
                let title = action.shortcut.isEmpty ? action.title : "\(action.title) (\(action.shortcut))"
                let item = NSMenuItem(title: title, action: #selector(performQuickActionFromMenu), keyEquivalent: "")
                item.representedObject = action.id
                item.target = self
                quickSub.addItem(item)
            }
            quickRoot.submenu = quickSub
            menu.addItem(quickRoot)
        }

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: L("O que aparece aqui")))
        for action in actions() {
            let item = NSMenuItem(title: action.title, action: #selector(toggleAction), keyEquivalent: "")
            item.representedObject = action.id
            item.state = removed.contains(action.id) ? .off : .on
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let hide = NSMenuItem(title: L("Esconder o ponto"), action: #selector(hideDot), keyEquivalent: "")
        hide.target = self
        menu.addItem(hide)
        onMenu?(menu)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    @objc private func openDirectChatFromMenu() {
        openDirectChat()
    }

    @objc private func openAccessibleFromMenu() {
        openAccessibleMenu()
    }

    @objc private func performQuickActionFromMenu(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String,
              let action = actions().first(where: { $0.id == id }) else { return }
        action.perform()
    }

    @objc private func toggleAction(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        setShown(removed.contains(id), id)
    }

    func setShown(_ shown: Bool, _ id: String) {
        var ids = removed
        if shown { ids.remove(id) } else { ids.insert(id) }
        defaults.set(ids.sorted(), forKey: Key.removed)
    }

    @objc private func hideDot() {
        isDotVisible = false
        ToastHUD.shared.show(title: L("Ponto escondido"), subtitle: face.wayBack, symbolName: "eye.slash")
    }
}

/// A clear panel over every app and space. Only the card and pointer menu take keys.
// minibox-audit:ignore APPKIT-004 -- The dot moves by its own drag gesture and the options close by themselves
private final class CenterPanel: NSPanel {
    var takesKeys = false
    var card = false

    override func sendEvent(_ event: NSEvent) {
        if card, event.type == .keyDown, onKey(event) { return }
        super.sendEvent(event)
    }
    var onKey: (NSEvent) -> Bool = { _ in false }
    var onResign: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if !onKey(event) { super.keyDown(with: event) }
    }

    override func resignKey() {
        super.resignKey()
        onResign?()
    }
}

private final class CenterCardHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A click anywhere on an action, its name or the way to it starts it. `Button` stays for VoiceOver.
private final class CenterBloomHost: NSHostingView<MiniBoxCenterBloom> {
    var onClick: () -> Void = {}
    var peekRectInWindow: () -> CGRect? = { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let rect = peekRectInWindow() {
            let winPoint = convert(point, to: nil)
            if rect.contains(winPoint) {
                return super.hitTest(point)
            }
        }
        return self
    }
    override func mouseDown(with event: NSEvent) {
        if let rect = peekRectInWindow(), rect.contains(event.locationInWindow) {
            super.mouseDown(with: event)
            return
        }
        onClick()
    }
}

/// Tells a click from a drag, and sees the pointer while another app is in front.
private final class CenterDotHost: NSHostingView<AnyView> {
    var onEnter: () -> Void = {}
    var onExit: () -> Void = {}
    var onClick: () -> Void = {}
    var onDrag: (CGPoint, Bool) -> Void = { _, _ in }
    var onMenu: (NSEvent) -> Void = { _ in }
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    private var start: CGPoint?
    private var offset = CGVector.zero
    private var isMoving = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self && area.options.contains(.activeAlways) { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onEnter() }
    override func mouseExited(with event: NSEvent) { onExit() }
    override func rightMouseDown(with event: NSEvent) { onMenu(event) }

    override func mouseDown(with event: NSEvent) {
        guard let frame = window?.frame else { return }
        let point = pointer()
        start = point
        offset = CGVector(dx: frame.midX - point.x, dy: frame.midY - point.y)
        isMoving = false
    }

    private func move(_ point: CGPoint, ended: Bool) {
        onDrag(CGPoint(x: point.x + offset.dx, y: point.y + offset.dy), ended)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let now = pointer()
        if !isMoving, hypot(now.x - start.x, now.y - start.y) < 5 { return }
        isMoving = true
        move(now, ended: false)
    }

    override func mouseUp(with event: NSEvent) {
        if isMoving { move(pointer(), ended: true) } else if start != nil { onClick() }
        start = nil
        isMoving = false
    }
}
