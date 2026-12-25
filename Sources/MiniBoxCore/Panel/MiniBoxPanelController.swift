import AppKit
import AVFoundation
import Carbon.HIToolbox
import SwiftUI

/// The big panel on one whole monitor, moved by the hand, the mouse or the keys.
///
/// The camera works only while the panel is on the screen. No picture is kept, and the hand can only do what
/// `MiniBoxPanelNavigator` allows: a line that decides always asks first.
@MainActor
public final class MiniBoxPanelController: NSObject {
    public static let openActionID = "minibox.center.panel"
    static let displayKey = "minibox.painel.display"

    let model: MiniBoxPanelModel
    private(set) var place: MiniBoxPanelPlace
    private let widgets: @MainActor () -> [any MiniBoxPanelWidget]
    private let defaults: UserDefaults
    private let pipeline = MiniBoxSpatialCameraPipeline()
    private let voice: MiniBoxVoiceDictationController
    private var engine: SpatialLauncherEngine?
    private var window: PanelWindow?
    private var link: CADisplayLink?
    private var refreshing: Task<Void, Never>?
    private var cameraStart: Task<Void, Never>?
    private var lastSequence: UInt64 = 0
    private var handGate = MiniBoxPanelHandGate()
    /// The person wants the camera. It can still be off for a moment, while the ⌥⇧G strip or a dark screen needs it off.
    private var wantsCamera = true
    private var pauses: Set<Pause> = []
    private enum Pause { case strip, screen }

    public init(defaults: UserDefaults = .standard, widgetsKey: String = "minibox.painel.widgets", widgets: @escaping @MainActor () -> [any MiniBoxPanelWidget]) {
        self.defaults = defaults
        self.widgets = widgets
        model = MiniBoxPanelModel(defaults: defaults, widgetsKey: widgetsKey)
        place = MiniBoxPanelPlace(chosen: defaults.string(forKey: Self.displayKey))
        voice = MiniBoxVoiceDictationController(defaults: defaults)
        super.init()
        model.onLeave = { [weak self] in self?.close() }
        model.onMonitor = { [weak self] in self?.askForMonitor() }
        model.onCamera = { [weak self] in self?.toggleCamera() }
        model.onOpenOutside = { [weak self] in self?.makeRoomForWindow() }
        model.onListen = { [weak self] in self?.listen($0) }
        voice.onTranscript = { [weak self] words, _ in self?.model.draft = words }
    }

    public var isOpen: Bool { window != nil || place.isWaiting }

    /// Opening the panel never asks for the camera. The question of macOS comes only after a click on "Câmera".
    nonisolated static func startsCamera(_ status: AVAuthorizationStatus) -> Bool { status != .notDetermined }

    public func toggle() { if isOpen { close() } else { open() } }

    public func open() {
        guard !isOpen else { window?.orderFrontRegardless(); return }
        let displays = Self.displays()
        let pointer = Self.displayUnderPointer()
        guard let display = place.open(on: displays, pointer: pointer) else { return }
        model.open(widgets())
        wantsCamera = Self.startsCamera(AVCaptureDevice.authorizationStatus(for: .video))
        pauses = []
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(displaysChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(screenWentDark), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(screenCameBack), name: name, object: nil)
        }
        // On another monitor the panel leaves the keys with the window the person writes in. One click brings them here.
        show(on: display, takesKeys: display.id == pointer)
        startRefreshing()
        if place.chosen == nil, displays.count > 1 { askForMonitor() }
    }

    public func close() {
        guard isOpen else { return }
        place.close()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        refreshing?.cancel()
        refreshing = nil
        hide()
        model.close()
        pauses = []
    }

    /// The ⌥⇧G strip uses the same camera. The panel gives it up while the strip is open.
    public func stripChanged(isOpen: Bool) { setPause(.strip, isOpen) }

    // MARK: Monitor

    static func displays() -> [MiniBoxPanelPlace.Display] {
        NSScreen.screens.map { .init(id: identity(of: $0), name: $0.localizedName, frame: $0.frame) }
    }

    /// The same monitor keeps this identity after it is turned off and on, and when it moves to another port.
    private static func identity(of screen: NSScreen) -> String {
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return "display-\(number)" }
        return CFUUIDCreateString(nil, uuid) as String
    }

    private static func displayUnderPointer() -> String? {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }.map(identity)
    }

    private func askForMonitor() {
        let displays = Self.displays()
        guard let here = displays.first(where: { $0.id == place.current }) else { return }
        guard displays.count > 1 else {
            ToastHUD.shared.show(title: L("Só há um monitor ligado"), subtitle: here.name, symbolName: "display")
            return
        }
        model.ask(MiniBoxPanelQuestion(
            title: L("Em qual monitor o painel fica?"), consequence: L("Ele volta sempre para o monitor que você escolher."),
            dismiss: L("Neste: \(here.name)"),
            choices: displays.filter { $0.id != here.id }.map { display in
                MiniBoxPanelChoice(id: display.id, title: display.name) { [weak self] in self?.choose(display.id); return nil }
            },
            onDismiss: { [weak self] in self?.choose(here.id) }
        ))
    }

    private func choose(_ id: String) {
        guard let display = Self.displays().first(where: { $0.id == id }) else { return }
        let moves = place.current != id
        place.choose(id)
        defaults.set(id, forKey: Self.displayKey)
        if moves { show(on: display, takesKeys: window?.isKeyWindow == true) }
    }

    @objc private func displaysChanged() {
        if let display = place.displaysChanged(Self.displays()) {
            show(on: display, takesKeys: window?.isKeyWindow == true)
        } else if place.isWaiting, window != nil {
            hide()
            ToastHUD.shared.show(title: L("O monitor do painel foi desligado"), subtitle: L("O painel volta quando ele ligar"), symbolName: "display.trianglebadge.exclamationmark")
        }
    }

    // MARK: Window

    private func show(on display: MiniBoxPanelPlace.Display, takesKeys: Bool) {
        if let window {
            window.setFrame(display.frame, display: true)
            window.orderFrontRegardless()
            if takesKeys { window.makeKey() }
            return
        }
        let panel = PanelWindow()
        panel.onKey = { [weak self] in self?.handle($0) ?? false }
        panel.onBack = { [weak self] in _ = self?.model.send(.back) }
        let host = PanelHost(rootView: MiniBoxPanelView(model: model).miniBoxDisplay(showsToast: false))
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(display.frame, display: true)
        window = panel
        panel.orderFrontRegardless()
        if takesKeys { panel.makeKey() }
        let link = host.displayLink(target: self, selector: #selector(frame))
        link.add(to: .main, forMode: .common)
        self.link = link
        updateCamera()
    }

    private func hide() {
        stopCamera()
        link?.invalidate()
        link = nil
        window?.orderOut(nil)
        window = nil
    }

    /// A window that opens under the panel would be invisible. The panel closes only when it covers the place of that window.
    private func makeRoomForWindow() {
        guard place.current == Self.displayUnderPointer() else { return }
        close()
    }

    private func startRefreshing() {
        refreshing = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(self?.model.isWorking == true ? 200 : 2000))
                guard !Task.isCancelled, let self else { return }
                model.refresh()
            }
        }
    }

    // MARK: Camera

    private func toggleCamera() {
        wantsCamera = !model.hand.isCameraOn
        updateCamera()
    }

    @objc private func screenWentDark() { setPause(.screen, true) }
    @objc private func screenCameBack() { setPause(.screen, false) }

    private func setPause(_ pause: Pause, _ isOn: Bool) {
        if isOn { pauses.insert(pause) } else { pauses.remove(pause) }
        updateCamera()
    }

    private func updateCamera() {
        guard window != nil, wantsCamera, pauses.isEmpty else { return stopCamera() }
        guard cameraStart == nil, engine == nil else { return }
        // The strip that opened the panel needs a moment to let the camera go.
        cameraStart = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            cameraStart = nil
            startCamera()
        }
    }

    private func startCamera() {
        guard window != nil, engine == nil else { return }
        var config = MiniBoxSpatialConfig.load(from: defaults)
        config.launcherMode = .handSwipeMenu
        var next = SpatialLauncherEngine(sectorCount: 1, config: config, summonedAt: CACurrentMediaTime(), isHoldMode: false)
        next.useFourWaySteering()
        engine = next
        lastSequence = 0
        handGate = MiniBoxPanelHandGate()
        pipeline.start(preferBuiltInCamera: config.preferBuiltInCamera, requestPermissionIfNeeded: true, handOnly: true)
        model.hand.set(\.isCameraOn, true)
    }

    private func stopCamera() {
        cameraStart?.cancel()
        cameraStart = nil
        if let engine { SpatialHandReport.write("panel", times: engine.steering.times, pipeline: pipeline) }
        engine = nil
        pipeline.stop()
        let hand = model.hand
        hand.set(\.steering, .init())
        hand.set(\.isSeen, false)
        hand.set(\.pinch, 0)
        hand.set(\.fist, 0)
        hand.set(\.isCameraOn, false)
        hand.set(\.problem, nil)
    }

    @objc private func frame(_ link: CADisplayLink) {
        if model.isListening, !voice.state.isListening, voice.state != .requestingPermission {
            model.listeningEnded(problem: voice.state.errorMessage)
        }
        guard var engine else { return }
        let camera = pipeline.latestSnapshot()
        // The question of macOS about the camera must not open under the panel.
        let level: NSWindow.Level = camera.status == .permissionNotDetermined ? .normal : .statusBar
        if window?.level != level { window?.level = level }
        model.hand.set(\.problem, camera.status.isUsable || camera.status == .idle ? nil : Self.words(for: camera.status))
        guard let sample = camera.sample else { return }
        var wantsEnter = false, wantsBack = false
        if sample.sequenceNumber != lastSequence {
            lastSequence = sample.sequenceNumber
            let step = engine.step(sample: sample)
            handGate.see(isFist: sample.hand?.isClosedFist ?? false, at: sample.timestamp)
            switch step.event {
            case .fire: wantsEnter = true
            case .dismiss: wantsBack = handGate.allowsBack(at: sample.timestamp)
            case .none, .sectorChanged: break
            }
        }
        let step = engine.steerFreely(to: link.targetTimestamp)
        self.engine = engine
        show(engine.snapshot)
        let calm: Float = engine.snapshot.handDetected ? 60 : 30
        if link.preferredFrameRateRange.preferred != calm {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: calm == 60 ? 120 : 30, preferred: calm)
        }
        // The last action can close the panel, so nothing follows it.
        if wantsBack { model.send(.back) }
        else if wantsEnter { model.send(.enter) }
        else if let step { model.send(step.command) }
    }

    private func show(_ snapshot: SpatialEngineSnapshot) {
        let hand = model.hand
        hand.set(\.steering, snapshot.steering)
        hand.set(\.isSeen, snapshot.handDetected)
        hand.set(\.pinch, snapshot.pinchProgress)
        hand.set(\.fist, snapshot.dismissProgress)
    }

    static func words(for status: SpatialCameraStatus) -> String {
        switch status {
        case .permissionNotDetermined: L("Permita a câmera na janela do macOS")
        case .permissionDenied: L("Permita a câmera nos Ajustes do Mac")
        case .cameraBusy: L("Outro app usa a câmera")
        case .noCamera: L("Nenhuma câmera ligada")
        case .stalledNoFrames: L("A câmera não manda imagem")
        default: L("Use as setas ou o mouse")
        }
    }

    // MARK: Voice and keys

    private func listen(_ isOn: Bool) {
        if isOn { voice.startListening() } else { voice.stopListening(commitFinal: false) }
    }

    private func handle(_ event: NSEvent) -> Bool {
        let isTyping = window?.firstResponder is NSText
        if event.modifierFlags.contains(.command) { return false }
        if isTyping, Int(event.keyCode) != kVK_Escape { return false }
        switch Int(event.keyCode) {
        case kVK_LeftArrow: model.send(.left)
        case kVK_RightArrow: model.send(.right)
        case kVK_UpArrow: model.send(.up)
        case kVK_DownArrow: model.send(.down)
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space: if !event.isARepeat { model.send(.enter) }
        case kVK_Escape:
            if isTyping { window?.makeFirstResponder(nil) } else if !event.isARepeat { model.send(.back) }
        case kVK_Tab: model.design = model.design == .stage ? .bands : .stage
        case kVK_ANSI_M: askForMonitor()
        case kVK_ANSI_P: if model.question == nil { model.customize() }
        case kVK_ANSI_C: toggleCamera()
        default: return false
        }
        return true
    }
}

private extension SpatialSteering.Step {
    var command: MiniBoxPanelNavigator.Command {
        switch axis {
        case .horizontal: sign > 0 ? .right : .left
        case .vertical: sign > 0 ? .up : .down
        }
    }
}

/// One closed fist goes back one time. The hand must open before it can go back again.
struct MiniBoxPanelHandGate: Equatable {
    static let pause = 0.9
    private var mustOpen = false
    private var lastBackAt = -Double.infinity

    mutating func see(isFist: Bool, at time: Double) {
        if !isFist, time - lastBackAt > 0.15 { mustOpen = false }
    }

    mutating func allowsBack(at time: Double) -> Bool {
        guard !mustOpen, time - lastBackAt >= Self.pause else { return false }
        mustOpen = true
        lastBackAt = time
        return true
    }
}

/// Covers one whole monitor, over the menu bar, and never makes the app active.
// minibox-audit:ignore APPKIT-004 -- It fills a whole monitor; its "Monitor" button moves it to another one
private final class PanelWindow: NSPanel {
    var onKey: (NSEvent) -> Bool = { _ in false }
    var onBack: () -> Void = {}

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        hasShadow = false
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// The whole monitor, also the part under the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey(event) { return }
        if event.type == .rightMouseDown { return onBack() }
        super.sendEvent(event)
    }
}

private final class PanelHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
