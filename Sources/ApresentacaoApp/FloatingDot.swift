import AppKit
import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

/// The living dot of MiniBox, with only what this app does. It follows the pointer to each display, a click presents
/// the window in front and resting on it opens the options. It never activates the app, so the selection stays as it is.
@MainActor
final class FloatingDot {
    private enum Key { static let x = "minibox.center.x", y = "minibox.center.y" }
    static let face = MiniBoxCenterFace(
        name: PresentationHost.name, mark: "rectangle.3.group.fill", clickID: "screen", clickTitle: L("Ler esta janela"),
        clickHint: L("Clique para ler a janela da frente."), first: ["explain", "refine", "prompt", "listen", "chat"],
        wayBack: L("Abra o Veto de novo para ver as configurações"), drawing: .trace)

    let center: MiniBoxCenterController
    private var thinking: UUID?
    private weak var launcher: PresentationLauncher?
    private let activity: MiniBoxCenterActivity

    /// Its place is its own: the settings of MiniBox, which this app reads, have the place of the other dot.
    init(defaults: UserDefaults = UserDefaults(suiteName: "com.tiago.apresentacao.dot") ?? .standard, miniBox: UserDefaults? = MiniBoxNeighbor.defaults,
         activity: MiniBoxCenterActivity = .shared, actions: @escaping () -> [MiniBoxCenterAction]) {
        if defaults.object(forKey: Key.y) == nil {
            let place = Self.beside(x: miniBox?.object(forKey: Key.x) as? Double, y: miniBox?.object(forKey: Key.y) as? Double)
            defaults.set(place.x, forKey: Key.x)
            defaults.set(place.y, forKey: Key.y)
        }
        self.activity = activity
        center = MiniBoxCenterController(defaults: defaults, activity: activity, face: Self.face, actions: actions)
        center.onMenu = { menu in
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem(title: L("Sair do \(PresentationHost.name)")) { NSApp.terminate(nil) })
        }
    }

    /// Both dots follow the pointer, so the first place is under the one of MiniBox, or over it when there is no room below.
    static func beside(x: Double?, y: Double?) -> (x: Double, y: Double) {
        let y = y ?? 0.6
        return (x ?? 1, y >= 0.16 ? y - 0.16 : y + 0.16)
    }

    var isVisible: Bool {
        get { center.isDotVisible }
        set { center.isDotVisible = newValue }
    }

    func start(following model: PresentationStageModel, launcher: PresentationLauncher? = nil) {
        self.launcher = launcher
        launcher?.stage.onResultVisible = { [weak self] in self?.clearResult() }
        center.traceStill = { [weak model] in model?.preferences.motion == .still }
        center.start()
        follow(model)
    }

    /// The light turns around the dot while the private AI works, and the dot says when it is done.
    private func follow(_ model: PresentationStageModel) {
        let status = withObservationTracking { (model.status, model.sourceName, model.readingIsShown) } onChange: { [weak self, weak model] in
            Task { @MainActor in if let model { self?.follow(model) } }
        }
        let open = status.2 && (launcher?.stage.isVisible ?? true)
        // A minimized result is still a live reading. A closed stage clears its source.
        let live = status.2 && (open || status.1 != nil)
        let state = live ? status.0 : .empty
        show(state)
        update(state, source: status.1, visible: launcher?.stage.resultVisible ?? true,
               stop: { [weak launcher] in launcher?.stopReading(); launcher?.stage.close() },
               retry: { [weak model] in model?.retry() },
               reveal: { [weak launcher] in launcher?.stage.revealResult() })
    }

    func clearResult() {
        activity.set(nil, for: "veto.pronto")
    }

    func update(_ status: PresentationStageModel.Status, source: String?, visible: Bool,
                stop: @escaping @MainActor @Sendable () -> Void,
                retry: @escaping @MainActor @Sendable () -> Void,
                reveal: @escaping @MainActor @Sendable () -> Void) {
        typealias Action = MiniBoxCenterStatus.Action
        let reading: MiniBoxCenterStatus?
        var ready: MiniBoxCenterStatus?
        switch status {
        case .capturing, .thinking:
            let label = status == .capturing ? L("Lendo a janela") : L("Lendo · ") + (source ?? L("janela"))
            reading = .init(kind: .transcribing, label: label, actions: [
                Action(id: "stop", title: L("Parar"), key: "x", symbol: "stop", tint: .primary, perform: stop)
            ])
        case .local:
            reading = .init(kind: .asking, label: L("Não terminei de ler"), actions: [
                Action(id: "retry", title: L("Tentar de novo"), key: "z", symbol: "arrow.clockwise", tint: .primary, perform: retry)
            ])
        case .ready:
            reading = nil
            if !visible {
                ready = .init(kind: .asking, label: L("A leitura de ") + (source ?? L("sua janela")) + L(" está pronta"), actions: [
                    Action(id: "reveal", title: L("Abrir ↩"), key: "u", symbol: "macwindow", tint: .primary, perform: reveal)
                ])
            }
        case .empty:
            reading = nil
        }
        activity.set(reading, for: "veto.ler")
        activity.set(ready, for: "veto.pronto")
    }

    func show(_ status: PresentationStageModel.Status) {
        if status == .thinking {
            guard thinking == nil else { return }
            let id = UUID()
            thinking = id
            MiniBoxCenterController.signal(.started(id))
        } else if let id = thinking {
            thinking = nil
            MiniBoxCenterController.signal(status == .ready ? .finished(id) : .cancelled(id))
        }
    }
}
