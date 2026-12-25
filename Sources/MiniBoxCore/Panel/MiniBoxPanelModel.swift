import Foundation
import Observation

/// The two looks of the panel. The same commands work in both.
public enum MiniBoxPanelDesign: String, CaseIterable, Sendable {
    case stage, bands

    public var name: String { self == .stage ? L("Palco") : L("Faixas") }
    public var symbol: String { self == .stage ? "rectangle.portrait.on.rectangle.portrait.angled" : "rectangle.split.3x1.fill" }
    static let key = "minibox.painel.design"
}

/// What the hand does now. It changes on every picture, so only the sign and the lights read it.
@MainActor @Observable
final class MiniBoxPanelHand {
    var steering = SpatialSteering.Reading()
    var isSeen = false
    /// 0 to 1 while the fingers stay together.
    var pinch = 0.0
    /// 0 to 1 while the fist stays closed.
    var fist = 0.0
    var isCameraOn = false
    var problem: String?

    /// How much the scene leans toward the next item before the choice moves.
    var lean: (x: Double, y: Double) {
        guard steering.phase == .still || steering.phase == .moving else { return (0, 0) }
        return (steering.x, steering.y)
    }

    func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<MiniBoxPanelHand, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }
}

@MainActor @Observable
final class MiniBoxPanelModel {
    struct Card: Identifiable {
        let id: String
        let name: String
        let symbol: String
        let tint: MiniBoxPanelTint
        var content: MiniBoxPanelContent
    }

    private(set) var cards: [Card] = []
    private(set) var navigator = MiniBoxPanelNavigator()
    private(set) var question: MiniBoxPanelQuestion?
    /// What the last action did. It goes away when the choice moves.
    private(set) var result: String?
    var design: MiniBoxPanelDesign {
        didSet { defaults.set(design.rawValue, forKey: MiniBoxPanelDesign.key) }
    }
    /// The words for a line that writes.
    var draft = ""
    private(set) var isListening = false
    /// Set by the text view: the text is longer than its place.
    var canScroll = false
    /// Each request moves the text one step.
    private(set) var scroll = (count: 0, step: 0)

    let hand = MiniBoxPanelHand()
    /// Where the choice of blocks is kept. Two apps that share their settings keep one choice each.
    @ObservationIgnored private let widgetsKey: String
    /// Every widget this app has. `widgets` are the ones the person wants to see, in their order.
    @ObservationIgnored private var available: [any MiniBoxPanelWidget] = []
    @ObservationIgnored private var widgets: [any MiniBoxPanelWidget] = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var onLeave: () -> Void = {}
    /// Another window is about to open.
    @ObservationIgnored var onOpenOutside: () -> Void = {}
    @ObservationIgnored var onMonitor: () -> Void = {}
    @ObservationIgnored var onCamera: () -> Void = {}
    /// Starts the dictation, or stops it.
    @ObservationIgnored var onListen: (Bool) -> Void = { _ in }

    init(defaults: UserDefaults = .standard, widgetsKey: String = "minibox.painel.widgets") {
        self.widgetsKey = widgetsKey
        self.defaults = defaults
        design = defaults.string(forKey: MiniBoxPanelDesign.key).flatMap(MiniBoxPanelDesign.init) ?? .stage
    }

    // MARK: Content

    func open(_ available: [any MiniBoxPanelWidget]) {
        self.available = available
        widgets = chosen(of: available)
        navigator = MiniBoxPanelNavigator()
        question = nil
        result = nil
        draft = ""
        isListening = false
        cards = widgets.map { Card(id: $0.id, name: $0.name, symbol: $0.symbol, tint: $0.tint, content: $0.content()) }
        widgets.forEach { $0.panelOpened() }
    }

    func close() {
        if isListening { onListen(false) }
        isListening = false
        question = nil
        widgets.forEach { $0.panelClosed() }
        widgets = []
        available = []
    }

    // MARK: Which widgets, and in what order

    /// The choice of the person. A widget that is not here now keeps its place, and a new one waits to be chosen.
    private func chosen(of available: [any MiniBoxPanelWidget]) -> [any MiniBoxPanelWidget] {
        guard let saved = defaults.stringArray(forKey: widgetsKey) else { return available.filter { !$0.startsHidden } }
        return saved.compactMap { id in available.first { $0.id == id } }
    }

    private func show(_ next: [any MiniBoxPanelWidget]) {
        let before = card?.id, old = Set(widgets.map(\.id)), new = Set(next.map(\.id)), here = Set(available.map(\.id))
        // What this build does not have stays in the choice, at the end.
        let away = (defaults.stringArray(forKey: widgetsKey) ?? []).filter { !here.contains($0) }
        defaults.set(next.map(\.id) + away, forKey: widgetsKey)
        widgets.filter { !new.contains($0.id) }.forEach { $0.panelClosed() }
        widgets = next
        next.filter { !old.contains($0.id) }.forEach { $0.panelOpened() }
        cards = next.map { Card(id: $0.id, name: $0.name, symbol: $0.symbol, tint: $0.tint, content: $0.content()) }
        navigator.isOpen = false
        navigator.line = 0
        navigator.widget = cards.firstIndex { $0.id == before } ?? min(navigator.widget, max(0, cards.count - 1))
    }

    /// "Personalizar": the same card as every question of the panel, so the hand, the mouse and the keys all work. It
    /// stays open until "Pronto", and the light stays where it was.
    func customize(at light: Int = 0) {
        let names = widgets.map(\.name), out = available.filter { widget in !widgets.contains { $0.id == widget.id } }
        var choices: [MiniBoxPanelChoice] = []
        for widget in widgets {
            let place = choices.count + 1
            choices.append(MiniBoxPanelChoice(id: "out.\(widget.id)", title: L("Tirar \(widget.name)")) { [weak self] in
                guard let self else { return nil }
                show(widgets.filter { $0.id != widget.id })
                customize(at: place)
                return nil
            })
        }
        for widget in out {
            let place = choices.count + 1
            choices.append(MiniBoxPanelChoice(id: "in.\(widget.id)", title: L("Pôr \(widget.name)")) { [weak self] in
                guard let self else { return nil }
                show(widgets + [widget])
                customize(at: place)
                return nil
            })
        }
        if widgets.count > 1 { choices.append(MiniBoxPanelChoice(id: "order", title: L("Mudar a ordem")) { [weak self] in self?.reorder(); return nil }) }
        ask(MiniBoxPanelQuestion(title: L("O que aparece no painel?"), consequence: names.isEmpty ? L("Agora não aparece nada.") : L("Agora, nesta ordem: \(names.joined(separator: ", "))."),
                                 dismiss: L("Pronto"), choices: choices))
        navigator.choice = min(light, choices.count)
    }

    private func reorder() {
        let choices = widgets.dropFirst().map { widget in
            MiniBoxPanelChoice(id: "first.\(widget.id)", title: L("\(widget.name) primeiro")) { [weak self] in
                guard let self else { return nil }
                show([widget] + widgets.filter { $0.id != widget.id })
                reorder()
                return nil
            }
        }
        ask(MiniBoxPanelQuestion(title: L("Qual vem primeiro?"), consequence: L("Agora, nesta ordem: \(widgets.map(\.name).joined(separator: ", "))."), dismiss: L("Pronto"), choices: choices))
    }

    var isWorking: Bool { widgets.contains { $0.isWorking } }

    /// Reads every widget again. While a widget is enlarged its lines keep their place: a line that is being read never
    /// moves because another one arrived.
    func refresh() {
        for (index, widget) in widgets.enumerated() where cards.indices.contains(index) {
            var fresh = widget.content()
            if index == navigator.widget, navigator.isOpen { fresh.lines = Self.keepingPlaces(cards[index].content.lines, fresh.lines) }
            guard fresh != cards[index].content else { continue }
            let chosen = index == navigator.widget ? line?.id : nil
            cards[index].content = fresh
            if let chosen, let place = fresh.lines.firstIndex(where: { $0.id == chosen }) { navigator.line = place }
        }
        navigator.settle(in: room)
    }

    static func keepingPlaces(_ old: [MiniBoxPanelLine], _ fresh: [MiniBoxPanelLine]) -> [MiniBoxPanelLine] {
        guard !old.isEmpty else { return fresh }
        let byID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return old.map { line in
            if let now = byID[line.id] { return now }
            // The line is gone from its source: the text stays to be read, and it offers nothing any more.
            var gone = line
            gone.move = nil
            return gone
        }
    }

    var card: Card? { cards.indices.contains(navigator.widget) ? cards[navigator.widget] : nil }
    var line: MiniBoxPanelLine? {
        guard let lines = card?.content.lines, lines.indices.contains(navigator.line) else { return nil }
        return lines[navigator.line]
    }

    var room: MiniBoxPanelNavigator.Room {
        .init(widgets: cards.count, lines: card?.content.lines.count ?? 0, canAct: line?.move != nil,
              choices: question?.choices.count ?? 0, wraps: design == .stage, canScroll: navigator.isOpen && canScroll)
    }

    // MARK: Commands

    @discardableResult
    func send(_ command: MiniBoxPanelNavigator.Command) -> MiniBoxPanelNavigator.Effect {
        // An empty panel has one thing to offer.
        if cards.isEmpty, question == nil, command == .enter { customize(); return .none }
        let before = line?.id
        let effect = navigator.apply(command, in: room)
        if effect != .none, effect != .act { result = nil }
        if line?.id != before || effect == .closed { stopWriting() }
        switch effect {
        case .none, .moved, .opened: break
        case .closed: refresh()
        case .scroll(let step): scroll = (scroll.count + 1, step)
        case .act: act()
        case .dismissed: answer(nil)
        case .chose(let index): answer(index)
        case .leave: onLeave()
        }
        return effect
    }

    /// The mouse chooses directly.
    func pick(widget index: Int) {
        guard question == nil, !navigator.isOpen, cards.indices.contains(index), index != navigator.widget else { return }
        navigator.widget = index
        navigator.line = 0
        result = nil
    }

    func pick(line index: Int) {
        guard question == nil, let lines = card?.content.lines, lines.indices.contains(index) else { return }
        if navigator.line != index {
            navigator.line = index
            navigator.isReading = false
            result = nil
            stopWriting()
        }
        if !navigator.isOpen { send(.enter) }
    }

    func pick(choice index: Int) {
        guard question != nil else { return }
        navigator.choice = index
        send(.enter)
    }

    func ask(_ next: MiniBoxPanelQuestion) {
        question = next
        navigator.ask()
    }

    private func act() {
        guard let move = line?.move else { return }
        switch move.kind {
        case .open(let perform):
            onOpenOutside()
            perform()
        case .decide(let next):
            ask(next)
        case .write:
            if isListening { finishListening() } else { startListening() }
        }
    }

    private func answer(_ index: Int?) {
        guard let asked = question else { return }
        question = nil
        guard let index, asked.choices.indices.contains(index) else {
            asked.onDismiss?()
            return
        }
        result = asked.choices[index].perform()
        refresh()
    }

    // MARK: Writing and speaking

    func startListening() {
        guard !isListening else { return }
        draft = ""
        isListening = true
        onListen(true)
    }

    /// The microphone stopped by itself.
    func listeningEnded(problem: String?) {
        guard isListening else { return }
        isListening = false
        if let problem { result = problem } else { askToSend() }
    }

    private func finishListening() {
        isListening = false
        onListen(false)
        askToSend()
    }

    /// Spoken words are shown first. A gesture alone never sends them.
    private func askToSend() {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { result = L("Não ouvi nada. Tente de novo."); return }
        ask(MiniBoxPanelQuestion(title: L("Enviar esta pergunta?"), consequence: "“\(words)”", choices: [
            MiniBoxPanelChoice(id: "send", title: L("Sim, enviar")) { [weak self] in self?.sendDraft(); return nil }
        ]))
    }

    /// Enter in the text field sends: the person typed the words.
    func sendDraft() {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, case let .write(_, perform)? = line?.move?.kind else { return }
        if isListening { onListen(false); isListening = false }
        draft = ""
        result = nil
        perform(words)
        refresh()
    }

    private func stopWriting() {
        if isListening { onListen(false) }
        isListening = false
        draft = ""
    }
}
