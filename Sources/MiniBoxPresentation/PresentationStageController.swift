import AppKit
import MiniBoxCore
import os
import SwiftUI

/// Owns the windows of the presentation: the one with the conclusion, which can be the full screen, a window or a column,
/// and one for each subject when they are spread out. They open on the display under the pointer, never activate the app
/// and never switch Space.
@MainActor
package final class PresentationStageController {
    package let model: PresentationStageModel
    /// The stage was closed by the reader: whatever is still being captured for it must stop.
    package var onClosed: () -> Void = {}
    package var onResultVisible: () -> Void = {}
    package var resultVisible: Bool {
        guard let panel else { return false }
        return panel.isVisible && !panel.isMiniaturized && panel.isOnActiveSpace && panel.occlusionState.contains(.visible)
    }

    package func revealResult() {
        guard let panel, model.status == .ready else { return }
        // From the dot or from its card, it opens in one way: here, with the keyboard, and the card leaves.
        if model.isAside { return show(near: NSEvent.mouseLocation, claimKey: true) }
        panel.showInActiveSpaceWithoutSwitching(level: level, ignoresCycle: true, claimKey: true)
        model.isShown = true
        if resultVisible { onResultVisible() }
    }

    private var panel: PresentationPanel?
    private var cards: [Int: PresentationPanel] = [:]
    /// The tools at the bottom of the display, while the subjects are spread out.
    private var tools: PresentationPanel?
    /// Moves the windows of the subjects, the conclusion and the tools.
    private let flow = PresentationFlow()
    /// The order of the windows on the display. Dragging one changes it.
    private var order: [Int] = []
    /// The windows the reader took to another display stay there.
    private var away: Set<Int> = []
    /// A point of the display where the subjects are spread out.
    private var spot: CGPoint?
    /// What the main window has the shape of now.
    private var shape: (place: PresentationPreferences.Place, hasRoom: Bool, sheet: Bool, short: Bool)?
    private var placing = false
    /// The Veto window that had the keyboard before the stage. Nil when it belonged to another app.
    private weak var keyBefore: NSWindow?
    /// Where the answer can be written, in the app the text came from.
    private var field: MiniBoxReplyField?

    package func takeReplyField() -> MiniBoxReplyField? {
        defer { field = nil }
        return field
    }
    private var search: Task<Void, Never>?
    private var watch = 0
    private let newsWindow = VetoNewsWindow()
    /// How the news of a reading that is out of sight gets to the reader. Tests have no window.
    lazy var onAsideNews: (PresentationStageModel.AsideNews, _ open: @escaping @MainActor () -> Void) -> Void = { [weak self, newsWindow] in
        // Over an open page the bottom has its buttons.
        newsWindow.show($0, atTop: self?.isVisible == true, open: $1)
    }
    /// The card has the words of a private text and the display may be shared, so in a call only the dot says it. A reading that
    /// lost its place to another one is then in the history, which the dot shows too.
    var isInCall: @MainActor () -> Bool = { PresentationVoice.microphoneIsOpen() }
    /// Opens a reading that ended while another one was on the page.
    lazy var onOpenPromised: (PresentationRecord) -> Void = { [weak self] in self?.present($0, near: NSEvent.mouseLocation) }
    /// Open, close and who has the keyboard. Never what is on the stage.
    private static let log = Logger(subsystem: "com.tiago.minibox", category: "presentation")

    package convenience init(preferences: PresentationPreferences = PresentationPreferences(), history: PresentationHistory? = .shared) {
        self.init(model: PresentationStageModel(writer: PresentationWriter(), preferences: preferences, history: history))
    }

    init(model: PresentationStageModel) {
        self.model = model
        model.isShown = false
        model.onClose = { [weak self] in self?.dismiss() }
        model.onStepAside = { [weak self] in self?.stepAside() }
        model.onPromised = { [weak self] news, record in
            guard let self, !isInCall() else { return }
            onAsideNews(news) { [weak self] in self?.onOpenPromised(record) }
        }
        model.onCopy = { MiniBoxTextBridge.copyToClipboard($0) }
        model.onWrite = { [weak self] in self?.write($0) }
        follow()
    }

    private var place: PresentationPreferences.Place { model.preferences.form == .folha ? .full : model.preferences.place }

    /// Room for the conclusion, three facts and a reply to be read whole, without a scroll.
    static func summarySize(on area: CGSize, text scale: CGFloat) -> CGSize {
        let available = VetoSheetForm.meia.size(on: area, text: scale)
        return CGSize(width: min(available.width, 800 * scale), height: min(available.height, 740 * scale))
    }

    private var isSmallSheet: Bool { model.compactReading || model.thing != nil }

    func readingFrame(in area: CGRect) -> CGRect {
        guard isSmallSheet else {
            if let kept = model.preferences.readingPlace.frame(on: area) { return kept }
            // The reader moved the small sheet, so the large one grows from there and does not cover the display.
            guard let from = model.preferences.summaryPlace.frame(on: area, minimum: .zero) else { return area }
            let size = VetoPlace.free(on: area.size)
            return MiniBoxWindowPlacement.clamp(CGRect(x: from.midX - size.width / 2, y: from.maxY - size.height, width: size.width, height: size.height).integral, into: area)
        }
        let size = Self.summarySize(on: area.size, text: MiniBoxDisplayScale.shared.metrics.text)
        if let kept = model.preferences.summaryPlace.frame(on: area, minimum: .zero) {
            // Its size follows the text size, so only the place is kept.
            return VetoPlace.reachable(CGRect(x: kept.midX - size.width / 2, y: kept.maxY - size.height, width: size.width, height: size.height).integral, on: [area])
        }
        return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// The place can change while it is open, also from the settings of the app; and the subjects come one by one.
    private func follow() {
        withObservationTracking { _ = (model.preferences.form, model.compactReading, model.thing, model.preferences.place, model.cards, model.family.count, model.needsRoom, model.isShown) } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        arrange()
    }

    /// Looks for the answer's field while the reader reads. The stage never activates the Veto, so the app stays in front.
    private func findField(near pointer: CGPoint) {
        forgetField()
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current else { return }
        search = Task { [weak self] in
            let found = await MiniBoxReplyField.find(in: app, near: pointer)
            guard let self, !Task.isCancelled else { found?.release(); return }
            self.field = found
            self.model.target = found?.shortName
            Self.log.notice("field for the answer: \(found != nil)")
        }
    }

    private func forgetField() {
        search?.cancel()
        search = nil
        field?.release()
        field = nil
        model.target = nil
    }

    private func write(_ text: String) {
        guard let field else { return }
        // Closing the stage must not release the field that is about to be used.
        self.field = nil
        Task {
            let isWritten = await field.write(text) { self.close() }
            field.release()
            Self.log.notice("answer written: \(isWritten)")
            ToastHUD.shared.show(title: isWritten ? L("Resposta no \(field.appName). Confira e envie.") : L("Resposta copiada. Clique no campo e cole com ⌘V."),
                                 symbolName: isWritten ? "text.cursor" : "doc.on.doc", duration: 3)
        }
    }

    /// One of the windows around the main one has the keyboard.
    private var hasKeyBeside: Bool { tools?.isKeyWindow == true || cards.values.contains(where: \.isKeyWindow) }

    package var isVisible: Bool { panel?.isVisible == true }

    /// The shortcut closes what the reader is looking at. With the pointer on another display it presents what is there.
    package func closes(at pointer: CGPoint) -> Bool {
        guard let panel, panel.isVisible else { return false }
        // Beside the other windows it is in nobody's way: the shortcut then reads what the reader works with now.
        if model.preferences.form == .folha, let area = panel.screen?.visibleFrame, !VetoPlace.covers(panel.frame, area) { return panel.isKeyWindow || panel.frame.contains(pointer) || model.status == .capturing }
        return panel.isKeyWindow || hasKeyBeside || model.status == .capturing
            || panel.isOnActiveSpace && (Self.screen(at: CGPoint(x: panel.frame.midX, y: panel.frame.midY))?.frame ?? panel.frame).contains(pointer)
    }

    /// Shows the stage while the text is still being read. Without the keyboard while a selection is read: that comes
    /// from the app in front.
    package func showReading(near pointer: CGPoint, claimKey: Bool) {
        if !isVisible || model.status != .capturing { model.beginCapture() }
        show(near: pointer, claimKey: claimKey)
    }

    package func present(_ source: PresentationSource, near pointer: CGPoint) {
        // Asked again for what is still being read out of sight: it comes back, and nothing starts over.
        if model.isAside, model.isReading(source) { return show(near: pointer, claimKey: true) }
        model.present(source)
        show(near: pointer, claimKey: true)
        findField(near: pointer)
    }

    /// From the iPhone: the app in front of the Mac has nothing to do with it, so no field of it is offered.
    package func present(fromPhone source: PresentationSource, near pointer: CGPoint) {
        forgetField()
        model.present(source)
        show(near: pointer, claimKey: false)
    }

    /// From the history. The app in front is not where this text came from, so no field of it is offered for the answer.
    package func present(_ record: PresentationRecord, near pointer: CGPoint) {
        forgetField()
        model.present(record.source, saved: record)
        show(near: pointer, claimKey: true)
    }

    package func presentEmpty(_ reason: String, near pointer: CGPoint) {
        model.showEmpty(reason)
        show(near: pointer, claimKey: true)
    }

    func present(_ thing: CopiedThing, near pointer: CGPoint) {
        model.show(thing)
        show(near: pointer, claimKey: true)
    }

    /// The wait is given back to the reader: the page leaves, the reading goes on, and the conclusion comes to them.
    func stepAside() {
        guard isVisible, model.canStepAside else { return }
        hide()
        goAside()
    }

    func goAside() {
        // It is a live reading for the dot, which shows it at work and then ready.
        model.isShown = true
        model.isAside = true
        watch += 1
        model.isAsideTold = false
        tellWhenDone(watch)
    }

    /// One watch for each time the page steps aside. It says one thing for each end: done, or not finished.
    private func tellWhenDone(_ mine: Int) {
        guard watch == mine, model.isAside else { return }
        let news = withObservationTracking { model.asideNews } onChange: { [weak self] in
            Task { @MainActor in self?.tellWhenDone(mine) }
        }
        guard let news else { model.isAsideTold = false; return }
        guard !model.isAsideTold else { return }
        model.isAsideTold = true
        guard !isInCall() else { return }
        onAsideNews(news) { [weak self] in
            guard let self, watch == mine, model.isAside else { return }
            show(near: NSEvent.mouseLocation, claimKey: true)
        }
    }

    /// Out of the way, with the request still alive.
    package func hide() {
        guard let panel, panel.isVisible else { return }
        let hadKey = panel.isKeyWindow || hasKeyBeside
        panel.orderOut(nil)
        closeCards()
        model.isShown = false
        model.hush()
        // Without this the keyboard goes to any other open window of the Veto, and not back to the app in front.
        if let keyBefore, keyBefore.isVisible {
            if hadKey { keyBefore.makeKey() }
        } else if NSWorkspace.shared.frontmostApplication != .current {
            NSApp.deactivate()
        }
        Self.log.notice("hidden, had the keyboard: \(hadKey)")
    }

    /// The reader is done with the page. The suggested reply is left in the message box they were in, when it is empty.
    /// It is never sent.
    package func dismiss() {
        guard let draft = model.draftToLeave, let field = takeReplyField() else { return close() }
        model.markReplied()
        close()
        Task {
            let isWritten = await field.leave(draft)
            field.release()
            Self.log.notice("reply left in the field: \(isWritten)")
            guard isWritten else { return }
            ToastHUD.shared.show(title: L("Resposta no \(field.shortName). Confira e envie."), symbolName: "text.cursor", duration: 5, actionTitle: L("Tirar", use: "take")) {
                Task { await MiniBoxTextBridge.undoInPreviousApp(targetPID: field.pid) }
            }
        }
    }

    package func close() {
        // Its card would open nothing. The card of another reading stays.
        if model.isAside { newsWindow.close() }
        model.isAside = false
        hide()
        NSCursor.setHiddenUntilMouseMoves(false)
        forgetField()
        model.clear()
        onClosed()
    }

    private func show(near pointer: CGPoint, claimKey: Bool) {
        let panel = panel ?? makePanel()
        self.panel = panel
        model.isAside = false
        newsWindow.close()
        // Only the full screen takes the keyboard: beside the other windows it stays where the reader is typing.
        let claimKey = claimKey && place == .full
        let here = Self.screen(at: CGPoint(x: panel.frame.midX, y: panel.frame.midY)), target = Self.screen(at: pointer) ?? here
        // Open on another display or in another Space: it comes to the reader, never the reader to it.
        if panel.isVisible, !panel.isOnActiveSpace || here != target { panel.orderOut(nil) }
        if !panel.isVisible {
            closeCards()
            keyBefore = NSApp.isActive ? NSApp.keyWindow : nil
            if let target { fit(panel, on: target) }
            panel.collectionBehavior.insert(.moveToActiveSpace)
            panel.showInActiveSpaceWithoutSwitching(level: level, ignoresCycle: true, claimKey: claimKey)
            model.isShown = true
        } else if claimKey, !panel.isKeyWindow {
            panel.makeKey()
        }
        // The arrow would sit on top of the text. It comes back with the first move of the mouse.
        if claimKey {
            NSCursor.setHiddenUntilMouseMoves(true)
            model.usesPointer = false
            claimKeyboard(of: panel)
        }
    }

    private static func screen(at point: CGPoint) -> NSScreen? {
        MiniBoxWindowPlacement.screenIndex(for: point, frames: NSScreen.screens.map(\.frame)).map { NSScreen.screens[$0] }
    }

    // MARK: Places

    /// Over the other windows, and under the menus and the messages of the system.
    private var level: NSWindow.Level { place == .full && !model.isSheetFree ? .statusBar : .floating }

    /// Gives the main window the shape of the place it is in. Nothing happens while the place is the same, so a window
    /// the reader moved stays there.
    private func fit(_ panel: PresentationPanel, on screen: NSScreen) {
        let place = place, hasRoom = place != .spread || model.needsRoom, area = screen.visibleFrame, preferences = model.preferences
        shape = (place, hasRoom, preferences.form == .folha, model.compactReading)
        placing = true
        defer { placing = false }
        let isSheet = preferences.form == .folha, sheet = isSheet ? readingFrame(in: area) : .zero
        model.isSheetFree = isSheet && !isSmallSheet && !VetoPlace.covers(sheet, area)
        let isFull = place == .full && !model.isSheetFree
        if isFull { panel.styleMask.remove(.resizable) } else { panel.styleMask.insert(.resizable) }
        panel.least = isFull || !hasRoom ? .zero : isSheet ? VetoPlace.minimum : PresentationPlacement.least
        panel.hasShadow = !isFull
        panel.level = level
        let frame: CGRect = switch place {
        case .full: isSheet ? sheet : screen.frame
        case .window: PresentationPlacement.window(preferences.windowShare, on: area)
        case .side: PresentationPlacement.side(preferences.sideShare.map { CGFloat($0) }, isLeft: preferences.sideIsLeft, on: area)
        case .spread: hasRoom ? PresentationPlacement.window(nil, on: area)
            : PresentationPlacement.conclusion(text: preferences.style(global: MiniBoxDisplayScale.shared.metrics.text).text, on: area)
        }
        spot = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
        guard panel.frame != frame else { return }
        flow.stop(panel)
        // With another size the words have other places: they come softly, and never run across the display.
        let isSoft = preferences.form != .folha && panel.isVisible && !isStill
        if isSoft { panel.alphaValue = 0 }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
        if isSoft { fade(panel, to: 1) }
    }

    private var isStill: Bool { model.preferences.motion == .still || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func fade(_ window: NSWindow, to light: CGFloat, then done: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = light > 0 ? 0.28 : 0.16
            window.animator().alphaValue = light
        } completionHandler: { MainActor.assumeIsolated(done) }
    }

    /// The reader let go of the main window: the place is kept, and the column goes to the nearest edge.
    private func keepPlace() {
        guard !placing, model.isShown, let panel, let screen = Self.screen(at: CGPoint(x: panel.frame.midX, y: panel.frame.midY)) else { return }
        let area = screen.visibleFrame, preferences = model.preferences
        switch place {
        case .full: return keepSheet(panel)
        case .window:
            preferences.windowShare = PresentationPlacement.share(of: MiniBoxWindowPlacement.fit(panel.frame, on: area, minimum: PresentationPlacement.least), in: area)
        case .side:
            preferences.sideIsLeft = panel.frame.midX < area.midX
            preferences.sideShare = Double(panel.frame.width / area.width)
        case .spread:
            if model.needsRoom { return flow.send(panel, to: MiniBoxWindowPlacement.fit(panel.frame, on: area)) }
            return gather(around: panel)
        }
        fit(panel, on: screen)
    }

    /// The sheet stays where the reader lets it go, with the size it has there.
    private func keepSheet(_ panel: PresentationPanel) {
        guard model.preferences.form == .folha else { return }
        (isSmallSheet ? model.preferences.summaryPlace : model.preferences.readingPlace).settle(panel)
        if !isSmallSheet { dress(panel) }
    }

    /// A window among the others: it can be pulled by its edges, has a shadow, and does not cover the messages of the system.
    private func dress(_ panel: PresentationPanel) {
        guard let area = Self.screen(at: CGPoint(x: panel.frame.midX, y: panel.frame.midY))?.visibleFrame ?? panel.screen?.visibleFrame else { return }
        model.isSheetFree = !VetoPlace.covers(panel.frame, area)
        if model.isSheetFree { panel.styleMask.insert(.resizable) } else { panel.styleMask.remove(.resizable) }
        panel.least = model.isSheetFree ? VetoPlace.minimum : .zero
        panel.hasShadow = model.isSheetFree
        panel.level = level
        panel.invalidateShadow()
    }

    /// Two clicks on the header: the whole display, or a window in its middle.
    private func zoomSheet() {
        guard model.preferences.form == .folha, !isSmallSheet, let panel, let area = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        if VetoPlace.covers(panel.frame, area) {
            panel.setFrame(MiniBoxWindowPlacement.centered(VetoPlace.free(on: area.size), in: area), display: true)
            keepSheet(panel)
        } else {
            panel.setFrame(area, display: true)
            keepSheet(panel)
        }
    }

    private func pickUp(_ window: NSWindow) -> CGSize? {
        guard model.preferences.form == .folha, !isSmallSheet, let size = VetoPlace.pickUp(window) else { return nil }
        model.isSheetFree = true
        window.level = level
        window.hasShadow = true
        return size
    }

    /// The conclusion or the tools were let go. On the same display they go back to their place; on another one, all come along.
    private func gather(around window: NSWindow) {
        guard let screen = Self.screen(at: CGPoint(x: window.frame.midX, y: window.frame.midY)) else { return }
        spot = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
        settle()
    }

    private func arrange() {
        guard model.isShown, let panel, panel.isVisible,
              let screen = Self.screen(at: place == .spread ? spot ?? panel.frame.origin : CGPoint(x: panel.frame.midX, y: panel.frame.midY)) else { return closeCards() }
        let hasRoom = place != .spread || model.needsRoom
        if shape?.place != place || shape?.sheet != (model.preferences.form == .folha) || shape?.short != model.compactReading {
            model.placeChanged()
            fit(panel, on: screen)
        } else if shape?.hasRoom != hasRoom {
            fit(panel, on: screen)
            panel.orderFrontRegardless()
        }
        let wanted = model.cards, family = model.family
        for (id, card) in cards where !wanted.contains(where: { $0.id == id }) {
            cards[id] = nil
            away.remove(id)
            flow.stop(card)
            if isStill { card.orderOut(nil) } else { fade(card, to: 0) { card.orderOut(nil) } }
        }
        order.removeAll { cards[$0] == nil }
        var new: Set<Int> = []
        for card in wanted {
            let known = cards[card.id], window = known ?? makeCard(card.id)
            let view = PresentationCardRoot(model: model, card: card, family: family) { [weak model] in model?.closeCard(card) }
            if let host = window.contentView as? PresentationHostingView<PresentationCardRoot> { host.rootView = view } else { window.contentView = PresentationHostingView(rootView: view) }
            guard known == nil else { continue }
            cards[card.id] = window
            order.append(card.id)
            new.insert(card.id)
            MiniBoxWindowDragInstaller.install(on: window, policy: MiniBoxWindowDragPolicy(
                onBegin: { [weak window] in window?.orderFrontRegardless() },
                onMove: { [weak self] in self?.makeWay(for: card.id, $0) }, onEnd: { [weak self] in self?.letGo(card.id, $0) }))
        }
        settle(new: new)
        // A subject opened in the main window is over the small ones.
        if model.needsRoom { panel.orderFrontRegardless() }
    }

    // MARK: The windows make room for each other

    private struct Spread { var top: CGRect, base: CGRect, ids: [Int], places: [CGRect] }

    private func spread() -> Spread? {
        guard place == .spread, let spot, let area = Self.screen(at: spot)?.visibleFrame else { return nil }
        let style = model.preferences.style(global: MiniBoxDisplayScale.shared.metrics.text)
        let top = PresentationPlacement.conclusion(text: style.text, on: area), base = PresentationPlacement.tools(style, on: area), ids = order.filter { !away.contains($0) }
        return Spread(top: top, base: base, ids: ids, places: PresentationPlacement.cards(ids.count, of: model.family.count, under: top, over: base, on: area))
    }

    /// Each window goes to its place. A new one comes up from the tools and pushes the others aside.
    private func settle(new: Set<Int> = []) {
        guard model.isShown, let panel, let spread = spread() else { tools?.orderOut(nil); return }
        flow.motion = isStill ? .still : model.preferences.motion
        if model.needsRoom {
            tools?.orderOut(nil)
        } else {
            flow.send(panel, to: spread.top)
            let window = tools ?? makeTools()
            tools = window
            if window.isVisible {
                flow.send(window, to: spread.base)
            } else {
                flow.stop(window)
                window.setFrame(spread.base, display: true)
                appear(window)
            }
        }
        let first = spread.ids.firstIndex { new.contains($0) }
        for (index, id) in spread.ids.enumerated() {
            guard let window = cards[id] else { continue }
            let goal = spread.places[index], push = first.map { Double(abs(index - $0)) * 0.03 } ?? 0
            if new.contains(id) {
                flow.send(window, to: goal, from: isStill ? goal : PresentationPlacement.start(of: goal, from: spread.base), wait: push)
                appear(window)
            } else {
                flow.send(window, to: goal, wait: push)
            }
        }
        // What comes up passes behind the tools.
        if !new.isEmpty, !model.needsRoom { tools?.orderFrontRegardless() }
    }

    /// One window is in the hand: the others open the place it is over.
    private func makeWay(for id: Int, _ window: NSWindow) {
        guard let spread = spread(), let from = spread.ids.firstIndex(of: id), Self.screen(at: CGPoint(x: window.frame.midX, y: window.frame.midY)) == spot.flatMap(Self.screen),
              let to = PresentationPlacement.nearest(window.frame, in: spread.places), to != from else { return }
        let other = spread.ids[to]
        order.removeAll { $0 == id }
        guard let index = order.firstIndex(of: other) else { return }
        order.insert(id, at: to > from ? index + 1 : index)
        settle()
    }

    /// Let go, it falls into the open place. On another display it stays where it was put, and the others close up.
    private func letGo(_ id: Int, _ window: NSWindow) {
        if Self.screen(at: CGPoint(x: window.frame.midX, y: window.frame.midY)) == spot.flatMap(Self.screen) {
            if away.remove(id) != nil { makeWay(for: id, window) }
        } else {
            away.insert(id)
            flow.send(window, to: MiniBoxWindowPlacement.fitOnScreens(window.frame, minimum: PresentationPlacement.leastCard))
        }
        settle()
    }

    private func appear(_ window: PresentationPanel) {
        window.alphaValue = isStill ? 1 : 0
        window.showInActiveSpaceWithoutSwitching(level: level, ignoresCycle: true, claimKey: false)
        if !isStill { fade(window, to: 1) }
    }

    private func closeCards() {
        flow.stopAll()
        tools?.orderOut(nil)
        for card in cards.values { card.orderOut(nil) }
        cards = [:]
        order = []
        away = []
    }

    private func makeTools() -> PresentationPanel {
        let window = PresentationPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        prepare(window)
        window.contentView = PresentationHostingView(rootView: PresentationToolsRoot(model: model))
        MiniBoxWindowDragInstaller.install(on: window, policy: MiniBoxWindowDragPolicy(onEnd: { [weak self] in self?.gather(around: $0) }))
        return window
    }

    private func makeCard(_ id: Int) -> PresentationPanel {
        let window = PresentationPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        MiniBoxWindowShellHost.prepare(window)
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.title = L("Apresentação")
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        window.layer = { .theme }
        window.onKey = { [weak model] key in
            guard let model else { return }
            switch key {
            case .close: model.onClose()
            case .next, .deeper: if let card = model.cards.first(where: { $0.id == id }) { model.openCard(card) }
            case .back, .shallower, .scroll: break
            default: model.handle(key)
            }
        }
        return window
    }

    /// Esc must work on a window that covers the whole display. If the system did not give the keyboard, ask again.
    private func claimKeyboard(of panel: PresentationPanel) {
        Task { @MainActor in
            for attempt in 0..<3 {
                try? await Task.sleep(for: .milliseconds(80))
                guard panel.isVisible else { return }
                if panel.isKeyWindow {
                    Self.log.notice("shown with the keyboard, attempt \(attempt)")
                    return
                }
                NSApp.deactivate()
                panel.makeKey()
            }
            Self.log.error("shown without the keyboard")
        }
    }

    /// Scrolls what can still move: first the window's own text, then the whole stage.
    private func scroll(_ direction: CGFloat, page: Bool) {
        guard let root = panel?.contentView else { return }
        var found: [NSScrollView] = [], queue: [NSView] = [root]
        while let view = queue.popLast() {
            if let scroll = view as? NSScrollView, scroll.window != nil, !scroll.isHiddenOrHasHiddenAncestor { found.append(scroll) }
            queue += view.subviews
        }
        for scroll in found.sorted(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
            guard let document = scroll.documentView else { continue }
            let clip = scroll.contentView, room = document.frame.height - clip.bounds.height
            let step = direction * (page ? clip.bounds.height * 0.85 : 110) * (document.isFlipped ? 1 : -1)
            let next = min(max(clip.bounds.minY + step, 0), max(0, room))
            guard room > 1, abs(next - clip.bounds.minY) > 1 else { continue }
            clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: next))
            scroll.reflectScrolledClipView(clip)
            return
        }
    }

    private func makePanel() -> PresentationPanel {
        let panel = PresentationPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        prepare(panel)
        panel.hasShadow = false
        panel.contentView = PresentationHostingView(rootView: PresentationStageRoot(model: model))
        panel.onReadingKey = { [weak self] event in
            guard let self, model.preferences.form == .folha else { return false }
            if model.readLayer == .original, [125, 126].contains(event.keyCode) {
                scroll(event.keyCode == 125 ? 1 : -1, page: false)
                return true
            }
            return model.takeReadingKey(event)
        }
        panel.onVisibility = { [weak self] in
            guard let self, resultVisible else { return }
            onResultVisible()
        }
        panel.onResized = { [weak self] in self?.keepPlace() }
        panel.onZoom = { [weak self] in self?.zoomSheet() }
        var policy = MiniBoxWindowDragPolicy(shouldAllowDrag: { [weak model] in model?.preferences.form == .folha || model?.preferences.place != .full },
                                             onEnd: { [weak self] _ in self?.keepPlace() })
        policy.pickUp = { [weak self] in self?.pickUp($0) }
        MiniBoxWindowDragInstaller.install(on: panel, policy: policy)
        return panel
    }

    /// The main window and the tools answer to the same keys.
    private func prepare(_ panel: PresentationPanel) {
        MiniBoxWindowShellHost.prepare(panel, followSystemAppearance: model.preferences.form == .folha)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.title = L("Apresentação")
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.layer = { [weak model] in model?.layer ?? .essence }
        panel.isPlaying = { [weak model] in model?.isPlaying ?? false }
        panel.usesFocus = { [weak model] in model?.usesFocus ?? false }
        panel.acceptsMouseMovedEvents = true
        panel.onPointer = { [weak model] moved in
            if model?.usesPointer != moved { model?.usesPointer = moved }
            if model?.usesFocus == true { model?.usesFocus = false }
        }
        panel.onTab = { [weak model] in model?.usesFocus = true }
        panel.onKey = { [weak self] key in
            if case .scroll(let direction, let page) = key { self?.scroll(direction, page: page) } else { self?.model.handle(key) }
        }
    }
}

/// Follows the reading size of the whole Veto while the stage is open.
private struct PresentationStageRoot: View {
    let model: PresentationStageModel
    var body: some View {
        if model.preferences.form == .folha {
            let shape = RoundedRectangle(cornerRadius: model.isSheetFree ? MiniBoxTheme.Radius.floating : 0, style: .continuous)
            VetoReadSheet(model: model)
                .clipShape(shape)
                .overlay { if model.isSheetFree { PresentationEdge() } }
                .environment(\.miniboxScale, MiniBoxDisplayScale.shared.metrics)
                .environment(\.vetoIsHidden, !model.isShown || model.isAside)
        } else {
            oldStage
        }
    }
    private var oldStage: some View {
        let isFull = model.preferences.place == .full
        return PresentationStageView(model: model, part: model.isSpread && !model.needsRoom ? .page : .all)
            // The whole window moves it. Only the edge between two worlds is held by the hand, and then the top moves it.
            .miniBoxWindowDragHandle(headerHeight: model.holdsEdge ? 40 : nil)
            .clipShape(RoundedRectangle(cornerRadius: isFull ? 0 : MiniBoxTheme.Radius.floating, style: .continuous))
            .overlay { if !isFull { PresentationEdge() } }
            .environment(\.miniboxScale, MiniBoxDisplayScale.shared.metrics)
    }
}

private struct PresentationToolsRoot: View {
    let model: PresentationStageModel
    var body: some View {
        PresentationStageView(model: model, part: .tools)
            .miniBoxWindowDragHandle()
            .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.floating, style: .continuous))
            .overlay { PresentationEdge() }
            .environment(\.miniboxScale, MiniBoxDisplayScale.shared.metrics)
    }
}

private struct PresentationCardRoot: View {
    let model: PresentationStageModel, card: PresentationCard, family: [PresentationScreen.Window]
    let onClose: () -> Void

    var body: some View {
        PresentationCardView(model: model, card: card, family: family, onClose: onClose)
            .miniBoxWindowDragHandle()
            .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.floating, style: .continuous))
            .overlay { PresentationEdge() }
            .environment(\.miniboxScale, MiniBoxDisplayScale.shared.metrics)
    }
}

/// A light page over a light page needs a line around it.
private struct PresentationEdge: View {
    var body: some View {
        RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.floating, style: .continuous).strokeBorder(.black.opacity(0.22), lineWidth: 1).allowsHitTesting(false)
    }
}

package final class PresentationHostingView<Content: View>: NSHostingView<Content> {
    package required init(rootView: Content) {
        super.init(rootView: rootView)
        sizingOptions = []
        safeAreaRegions = []
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    package override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// minibox-audit:ignore APPKIT-004 -- The class only: both sites that make one install MiniBoxWindowDragInstaller
final class PresentationPanel: NSPanel, NSWindowDelegate {
    /// The smallest size the reader can pull it to. SwiftUI puts `minSize` back to zero each time it lays out the content.
    var least = CGSize.zero
    /// The reader changed its size and let go.
    var onResized: (() -> Void)?
    var onZoom: (() -> Void)?
    override func zoom(_ sender: Any?) { onZoom?() }
    var onReadingKey: ((NSEvent) -> Bool)?
    var onKey: ((PresentationStageModel.Key) -> Void)?
    /// True when the mouse moves, false when a key is used.
    var onPointer: ((Bool) -> Void)?
    /// Tab gives the space bar to the button with the focus ring.
    var onTab: (() -> Void)?
    var usesFocus: () -> Bool = { false }
    var layer: () -> PresentationLayer = { .essence }
    /// The space bar holds what plays by itself.
    var isPlaying: () -> Bool = { false }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backing, defer: flag)
        delegate = self
    }

    var onVisibility: (() -> Void)?
    func windowDidChangeOcclusionState(_ notification: Notification) { onVisibility?() }
    func windowDidDeminiaturize(_ notification: Notification) { onVisibility?() }

    func windowDidEndLiveResize(_ notification: Notification) { onResized?() }

    func windowWillResize(_ sender: NSWindow, to size: NSSize) -> NSSize {
        NSSize(width: max(size.width, least.width), height: max(size.height, least.height))
    }

    /// The whole display, menu bar and Dock included.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// The app's menu is asked before the window gets a command key, and ⌘, there opens the settings of the whole Veto.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        take(event) || super.performKeyEquivalent(with: event)
    }

    /// A field that is being written in gets the letters, the numbers, the space and the arrows, which would otherwise move
    /// the reading. Tab, the page keys and the size of the text still answer.
    private func belongsToText(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, (firstResponder as? NSTextView)?.isEditable == true, ![48, 116, 121].contains(event.keyCode) else { return false }
        return !(event.modifierFlags.contains(.command) && "+=-0,".contains(event.charactersIgnoringModifiers ?? " "))
    }

    private func take(_ event: NSEvent) -> Bool {
        if event.type == .keyDown, onReadingKey?(event) == true { return true }
        if belongsToText(event) { return false }
        guard event.type == .keyDown,
              let key = PresentationStageModel.key(code: event.keyCode, characters: event.charactersIgnoringModifiers ?? "",
                                                   modifiers: event.modifierFlags, layer: layer(), usesFocus: usesFocus(), isPlaying: isPlaying()) else {
            if event.type == .keyDown, event.keyCode == 48 { onTab?() }
            return false
        }
        onPointer?(false)
        onKey?(key)
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .mouseMoved { onPointer?(true) }
        if take(event) { return }
        if MiniBoxNonActivatingKeyHelper.handleStandardEditShortcut(event, from: self) { return }
        super.sendEvent(event)
    }
}
