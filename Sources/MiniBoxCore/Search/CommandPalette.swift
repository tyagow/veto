import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

/// Other words for the same thing, in Portuguese and English.
enum SearchSynonyms {
    private static let groups: [(words: [String], targets: [String])] = [
        (["print screen", "tirar print", "print", "screenshot", "snap", "recorte", "foto", "galeria", "tela", "capture"], ["capturar", "captura"]),
        (["perguntar", "pergunta", "pesquisar", "duvida", "ask", "question", "conversa", "quick chat", "prism"], ["chat"]),
        (["em voz alta", "ler texto", "audio brief", "escutar", "narrar", "listen", "speak", "audio"], ["ouvir"]),
        (["falar", "ditar", "voice", "microfone", "mic"], ["voz", "falar"]),
        (["ocultar", "sumir", "minimizar", "aparecer", "toggle", "hide", "show", "esconder", "mostrar"], ["mostrar", "esconder"]),
        (["desenho", "desenhar", "mapa", "fluxo", "diagram", "draw"], ["diagrama"]),
        (["noticias", "alerta", "alertas", "urgente", "barra", "hud", "ticker", "news", "alert", "agentes"], ["radar"]),
        (["mcp", "claude", "codex", "cursor", "connect"], ["conectar"]),
        (["config", "configuracoes", "preferencias", "atalhos", "chave", "settings", "shortcuts"], ["ajustes"]),
        (["update", "upgrade", "changelog", "versao"], ["atualizacao", "novidades"])
    ]

    /// The same question in the words that the titles use. Nothing for an unknown word.
    static func rewrites(of query: String) -> [String] {
        let query = MiniBoxCommandSearch.folded(query)
        guard query.count >= 2 else { return [] }
        var found: [String] = []
        for group in groups {
            if group.words.contains(where: { $0 == query || (query.count >= 3 && $0.hasPrefix(query)) }) { found += group.targets }
            let words = query.split(separator: " ").map(String.init)
            for (index, word) in words.enumerated() where words.count > 1 && group.words.contains(word) {
                found += group.targets.map { target in
                    var copy = words
                    copy[index] = target
                    return copy.joined(separator: " ")
                }
            }
        }
        var seen = Set([query])
        return found.filter { seen.insert($0).inserted }
    }
}

@MainActor @Observable
final class CommandPaletteModel {
    struct Section: Identifiable {
        let title: String
        let items: [MiniBoxSearchResult]
        var id: String { title }
    }

    /// `actions` begins with what can be done. `history` begins with what was opened, by day.
    enum Layout { case actions, history }

    let layout: Layout
    private let search: MiniBoxCommandSearch
    private let now: () -> Date
    private let read: (@MainActor (String) async -> SearchReading?)?
    private let patience: Duration

    /// `read` says what a phrase means. Without it, or without an answer, the bar finds words. A test gives a longer
    /// `patience`: with many tests at once, a busy Mac would turn every answer into an offer.
    init(layout: Layout = .actions, search: MiniBoxCommandSearch = .shared, now: @escaping () -> Date = Date.init, patience: Duration = CommandPaletteModel.patience,
         read: (@MainActor (String) async -> SearchReading?)? = nil) {
        self.search = search
        self.layout = layout
        self.now = now
        self.patience = patience
        self.read = read
    }

    /// What most people start, in this order, before they type.
    static let firstActions = ["action.prism", "action.snapshot.region", "action.arrange", "place.radar", "place.snapshot", "place.settings"]

    @ObservationIgnored private var typing: Task<Void, Never>?
    var traceStill: () -> Bool = { false }
    var historyQuery = "" {
        didSet {
            guard historyQuery != oldValue else { return }
            typing?.cancel()
            guard historyQuery != query else { return }
            typing = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                self?.finishTyping()
            }
        }
    }

    func finishTyping() {
        typing?.cancel()
        query = historyQuery
    }

    var emptyTitle: String { isFiltered ? L("Onde eu procurei") : L("O que você ler aparece aqui") }

    func openSelection(_ run: (MiniBoxSearchResult) -> Void) {
        if layout == .history { finishTyping() }
        if let selected { run(selected) }
    }

    func askAction(_ ask: (@MainActor (MiniBoxSearchResult) -> Void)?) -> VetoAction? {
        guard layout == .history, let item = selected, item.category != .action, let ask else { return nil }
        return VetoAction(L("Perguntar sobre isto")) { ask(item) }
    }

    var showsMoreHistory = false
    private(set) var coverage = ""
    var query = "" { didSet { if query != oldValue { typed() } } }
    var category: MiniBoxSearchCategory? { didSet { if category != oldValue, !isReadingIn { hasMoved = false; readCategory = nil; refresh() } } }
    /// What the phrase means, in use now.
    private(set) var reading: SearchReading?
    /// What the phrase means, found too late to change a list that the person already looks at. A click uses it.
    private(set) var offer: SearchReading?
    /// The pointer is on the rows.
    @ObservationIgnored var isPointing = false
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var isReadingIn = false
    /// The filter that came from the phrase. It goes away with the phrase.
    @ObservationIgnored private var readCategory: MiniBoxSearchCategory?
    static let pause: Duration = .milliseconds(220)
    /// After this time without a key, the person is reading the list or is about to press ↩.
    static let patience: Duration = .milliseconds(1_100)
    /// The arrows chose a row, so results that come later leave it selected.
    @ObservationIgnored private var hasMoved = false
    private(set) var sections: [Section] = []
    private(set) var preview: MiniBoxSearchPreview?
    private(set) var counts: [MiniBoxSearchCategory: Int] = [:]
    var selectedID: String? { didSet { if selectedID != oldValue { preview = selected?.preview?() } } }
    var focusTrigger = 0
    var isPresented = false

    var results: [MiniBoxSearchResult] { sections.flatMap(\.items) }
    var selected: MiniBoxSearchResult? { results.first { $0.id == selectedID } }
    var isFiltered: Bool { !query.isEmpty || category != nil }
    var categories: [MiniBoxSearchCategory] { MiniBoxSearchCategory.allCases.filter { counts[$0, default: 0] > 0 || $0 == category } }

    func reset() {
        showsMoreHistory = false
        historyQuery = ""
        query = ""
        category = nil
        hasMoved = false
        refresh()
        focusTrigger += 1
    }

    private func typed() {
        if layout == .history { historyQuery = query; showsMoreHistory = false }
        reader?.cancel()
        hasMoved = false
        reading = nil
        offer = nil
        if let readCategory, category == readCategory { setCategory(nil) }
        readCategory = nil
        if layout == .history, !query.isEmpty, let period = SearchReading(periodOnly: query, now: now()) {
            use(period)
            return
        }
        refresh()
        let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // One word is a word to find.
        guard let read, phrase.count <= 300, phrase.split(separator: " ").count > 1 else { return }
        let start = ContinuousClock.now
        reader = Task { [weak self] in
            try? await Task.sleep(for: Self.pause)
            guard !Task.isCancelled, let found = await read(phrase), let self, !Task.isCancelled else { return }
            if hasMoved || isPointing || category != nil || ContinuousClock.now - start > patience { if changes(found) { offer = found } } else { use(found) }
        }
    }

    func use(_ found: SearchReading) {
        offer = nil
        hasMoved = false
        reading = found
        if let wanted = found.category, matches("").contains(where: { $0.category == wanted }) {
            readCategory = wanted
            setCategory(wanted)
        } else if found.category != nil || found.rowID != nil { setCategory(nil) }
        refresh()
    }

    /// The whole list again, without the time that the phrase said.
    func dropPeriod() {
        reading?.period = nil
        refresh()
    }

    private func setCategory(_ wanted: MiniBoxSearchCategory?) {
        isReadingIn = true
        category = wanted
        isReadingIn = false
    }

    private func changes(_ found: SearchReading) -> Bool { found.rowID.map { $0 != results.first?.id } ?? (found.category != category || found.period != nil) }

    /// A few words for the reading: "Refinados · Ontem", or the row that answers it.
    func name(of found: SearchReading) -> String {
        if let id = found.rowID { return (results + search.choices()).first { $0.id == id }.map { $0.title.components(separatedBy: ":")[0] } ?? L("Usar") }
        return [found.category?.title, found.period?.name].compactMap { $0 }.joined(separator: " · ")
    }

    /// Results that took longer to find take their place in the list.
    func refreshWithMore() { refresh(keepsSelection: hasMoved) }

    func refresh(keepsSelection: Bool = false) {
        var all = matches(query), title = ""
        if let reading { (all, title) = read(all, as: reading) }
        if layout == .history {
            if query.isEmpty { all.removeAll { $0.category == .action && $0.date == nil } }
            else if reading?.rowID == nil {
                all.removeAll { $0.id == "refine.write" || $0.id.hasPrefix("prism.quickchat.") }
            }
        }
        counts = Dictionary(grouping: all, by: \.category).mapValues(\.count)
        if layout == .history, query.isEmpty {
            sections = days(category.map { wanted in all.filter { $0.category == wanted } } ?? all)
        } else if isFiltered {
            sections = [Section(title: title, items: category.map { wanted in all.filter { $0.category == wanted } } ?? all)]
        } else {
            let first = Self.firstActions.compactMap { id in all.first { $0.id == id } }
            // What has a date comes first, the newest one on top. The others keep their order.
            let recent = Array(all.filter { $0.category != .action }.enumerated()
                .sorted { ($0.element.date ?? .distantPast, $1.offset) > ($1.element.date ?? .distantPast, $0.offset) }.map(\.element).prefix(5))
            let used = Set((first + recent).map(\.id))
            sections = [Section(title: L("Comece por aqui"), items: first), Section(title: L("Recentes"), items: recent),
                        Section(title: L("Tudo"), items: all.filter { !used.contains($0.id) })]
        }
        sections.removeAll { $0.items.isEmpty }
        if layout == .history && isFiltered && sections.isEmpty {
            let totals = VetoSearchCoverage.counts(search.search(query: "", limit: .max))
            coverage = totals.isEmpty ? L("O histórico está vazio") : L("Procurei em: ") + totals.map { "\($0.0.title) \($0.1)" }.joined(separator: " · ")
        }
        if !keepsSelection || selected == nil { selectedID = results.first?.id }
        preview = selected?.preview?()
    }

    /// What was opened, by day, and what can be done after it.
    private func days(_ all: [MiniBoxSearchResult]) -> [Section] {
        let now = now(), opened = all.filter { $0.date != nil }.sorted { $0.date! > $1.date! }
        var found: [Section] = []
        for item in opened {
            let title = MiniBoxMoment.group(item.date!, now: now)
            if found.last?.title == title { found[found.count - 1] = Section(title: title, items: found[found.count - 1].items + [item]) } else { found.append(Section(title: title, items: [item])) }
        }
        return found + [Section(title: L("Fazer"), items: all.filter { $0.date == nil })]
    }

    /// Takes the selected one out of the history. The next one is selected.
    func remove(_ item: MiniBoxSearchResult) {
        guard let remove = item.remove else { return }
        let ids = results.map(\.id), index = ids.firstIndex(of: item.id) ?? 0
        remove()
        refresh(keepsSelection: true)
        if !ids.isEmpty, selected == nil || selectedID == results.first?.id { selectedID = results.isEmpty ? nil : results[min(index, results.count - 1)].id }
    }

    /// Each result one time, with its best score. A result that only a synonym finds comes a little later.
    private func matches(_ query: String) -> [MiniBoxSearchResult] {
        var best = Dictionary(search.search(query: query, limit: .max).map { ($0.id, (item: $0, score: $0.score)) }, uniquingKeysWith: { old, _ in old })
        for other in SearchSynonyms.rewrites(of: query) {
            // The row that asks the Chat carries the typed words, so it never comes from a synonym.
            for item in search.search(query: other, limit: .max) where !item.id.hasPrefix("prism.quickchat.") {
                if best[item.id].map({ $0.score < item.score - 4 }) ?? true { best[item.id] = (item, item.score - 4) }
            }
        }
        return best.values.sorted { $0.score != $1.score ? $0.score > $1.score : $0.item.date != $1.item.date ? $0.item.date ?? .distantPast > $1.item.date ?? .distantPast : ($0.item.title, $0.item.id) < ($1.item.title, $1.item.id) }.map(\.item)
    }

    /// The rows that answer the phrase come first. The title says when a part of it was not found.
    private func read(_ all: [MiniBoxSearchResult], as reading: SearchReading) -> ([MiniBoxSearchResult], String) {
        if let id = reading.rowID {
            guard let row = all.first(where: { $0.id == id }) ?? search.choices().first(where: { $0.id == id }) else { return (all, "") }
            // A title that has the words is a better answer to a question than a new question.
            if reading.intent == .ask || reading.intent == .web, all.contains(where: { $0.date != nil && $0.score >= 65 }) { return (all, "") }
            return ([row] + all.filter { $0.id != id }, "")
        }
        let actions = all.filter { $0.category == .action }
        func opened(_ words: String) -> [MiniBoxSearchResult] {
            matches(words).filter { item in
                item.category != .action && item.date != nil && (reading.period?.contains(item.date!) ?? true) && (category == nil || item.category == category)
            }
        }
        func byDate(_ items: [MiniBoxSearchResult]) -> [MiniBoxSearchResult] { items.sorted { $0.date! > $1.date! } }
        let words = reading.words
        if !words.isEmpty {
            let every = opened(words.joined(separator: " "))
            if !every.isEmpty { return (every + actions, "") }
            var hits: [String: (item: MiniBoxSearchResult, count: Int)] = [:]
            for word in Set(words) where words.count > 1 { for item in opened(word) { hits[item.id] = (item, (hits[item.id]?.count ?? 0) + 1) } }
            let most = hits.values.map(\.count).max() ?? 0
            if most > 0 { return (byDate(hits.values.filter { $0.count == most }.map(\.item)) + actions, "") }
            if category == nil, reading.period == nil { return (all, "") }
        }
        let rest = byDate(opened(""))
        return (rest + actions, words.isEmpty || rest.isEmpty ? "" : L("Nada com “\(words.joined(separator: " "))”. O resto:"))
    }

    func move(_ step: Int) {
        let ids = results.map(\.id)
        guard !ids.isEmpty else { return }
        hasMoved = true
        let now = selectedID.flatMap(ids.firstIndex) ?? 0
        selectedID = ids[(now + step + ids.count) % ids.count]
    }

    func cycleCategory(_ step: Int) {
        let options = [nil] + categories.map(Optional.some)
        let now = options.firstIndex(of: category) ?? 0
        category = options[(now + step + options.count) % options.count]
    }

    /// Escape goes back one step. False when there is nothing left to undo.
    func goBack() -> Bool {
        if showsMoreHistory { showsMoreHistory = false; return true }
        if !query.isEmpty { query = "" } else if category != nil { category = nil } else { return false }
        return true
    }
}

/// "Buscar em tudo" of MiniBox, and the history of the app for text and ideas. One bar, one list.
@MainActor
public final class CommandPaletteController: NSObject, NSWindowDelegate {
    nonisolated static let size = NSSize(width: 624, height: 464)
    /// With room for what the selected one says.
    nonisolated static let historySize = NSSize(width: 880, height: 520)
    public var onAsk: (@MainActor (MiniBoxSearchResult) -> Void)?
    package var traceStill: () -> Bool {
        get { model.traceStill }
        set { model.traceStill = newValue }
    }
    private let model: CommandPaletteModel
    private let historyPlace = VetoPlace("history")
    private var panel: NSWindow?
    private var keyMonitor: Any?

    /// `showsHistory`: begins with what was opened before, and says what the selected one is about.
    public init(showsHistory: Bool = false) {
        model = CommandPaletteModel(layout: showsHistory ? .history : .actions, read: { await SearchReader.shared.read($0) })
        super.init()
    }

    public var isVisible: Bool { panel?.isVisible == true }

    public func toggle() { if panel?.isVisible == true { dismiss() } else { show() } }

    public func show() {
        MiniBoxTextBridge.rememberFrontmostExternalApp()
        let screens = NSScreen.screens
        let hasPreview = model.layout == .history
        guard var target = Self.placement(text: MiniBoxDisplayScale.shared.metrics.text, pointer: NSEvent.mouseLocation,
                                          screens: screens.map { ($0.frame, $0.visibleFrame) },
                                          size: hasPreview ? Self.historySize : Self.size, share: hasPreview ? 0.64 : 0.5,
                                          line: hasPreview ? Self.historyFieldLine : Self.fieldLine) else { return }
        if hasPreview {
            let area = screens[target.index].visibleFrame
            target.frame = historyPlace.frame(on: area) ?? area
        }
        let panel = panel ?? makePanel(frame: target.frame)
        self.panel = panel
        if panel.isVisible && !panel.isOnActiveSpace {
            panel.orderOut(nil)
        }
        // Keep the legacy glass visible only under the legacy title bar.
        panel.titlebarAppearsTransparent = hasPreview || !MiniBoxCalmLook.isOn
        panel.setFrame(target.frame, display: false)
        model.isPresented = true
        model.reset()
        SearchReader.shared.open()
        MiniBoxCommandSearch.shared.onMore[ObjectIdentifier(self)] = { [weak model] in model?.refreshWithMore() }
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.panel?.isKeyWindow == true else { return event }
                return self.handle(event) ? nil : event
            }
        }
        // Non-activating panel: moves to the active Space on open, then pins there without activating MiniBox.
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.level = .floating
        panel.setFrame(target.frame, display: true)
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak panel] in
            guard let panel, panel.isVisible else { return }
            panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        }
    }

    public func dismiss() {
        model.isPresented = false
        MiniBoxCommandSearch.shared.onMore[ObjectIdentifier(self)] = nil
        keyMonitor.map(NSEvent.removeMonitor)
        keyMonitor = nil
        panel?.orderOut(nil)
    }

    public func windowDidResignKey(_ notification: Notification) {
        guard let panel, !panel.styleMask.contains(.fullScreen) else { return }
        // The history that was moved beside the other windows stays there while the person works in them.
        if model.layout == .history, let area = panel.screen?.visibleFrame, !VetoPlace.covers(panel.frame, area) { return }
        dismiss()
    }

    public func windowWillClose(_ notification: Notification) { dismiss() }

    nonisolated static let minimum = CGSize(width: 420, height: 300)

    /// Hit-test the entire display, including its menu bar and Dock. Place only in the usable area.
    nonisolated static func placement(text: CGFloat, pointer: CGPoint, screens: [(frame: CGRect, visible: CGRect)],
                                      size: NSSize = size, share: CGFloat = 0.5, line: CGFloat = fieldLine)
        -> (index: Int, frame: CGRect)? {
        guard !screens.isEmpty,
              let index = MiniBoxWindowPlacement.screenIndex(for: pointer, frames: screens.map(\.frame)) else { return nil }
        let screen = screens[index].visible
        let scale = min(max(1, text), 1.15)
        let width = max(minimum.width, min(MiniBoxWindowLayout.grid(size.width * scale), screen.width * share))
        let height = max(minimum.height, min(MiniBoxWindowLayout.grid(size.height * scale), screen.height * 0.6))
        guard let placed = MiniBoxWindowPlacement.nearCursor(
            size: CGSize(width: width, height: height),
            pointer: pointer,
            screens: screens,
            minimum: minimum,
            topOffset: line
        ) else { return nil }
        return (placed.screenIndex, placed.frame)
    }

    /// From the panel's top edge to the middle of its search field, at 1.0×.
    nonisolated static let fieldLine: CGFloat = 52
    /// The history has no title bar.
    nonisolated static let historyFieldLine: CGFloat = 26

    private func makePanel(frame: CGRect) -> NSWindow {
        let isBare = model.layout == .history
        let panel = CommandPalettePanel(contentRect: frame,
                             styleMask: (isBare ? MiniBoxWindowPolicy.style : MiniBoxWindowPolicy.style.subtracting(.fullSizeContentView)).union(.nonactivatingPanel),
                             backing: .buffered, defer: false)
        panel.title = isBare ? L("Histórico") : L("Buscar em tudo")
        MiniBoxWindowShellHost.prepare(panel, followSystemAppearance: isBare)
        panel.delegate = self
        var asked: (@MainActor (MiniBoxSearchResult) -> Void)?
        if isBare, let onAsk { asked = { [weak self] result in self?.dismiss(); onAsk(result) } }
        let view = CommandPaletteView(model: model, onRun: { [weak self] in self?.run($0) }, onAsk: asked, close: { [weak self] in self?.dismiss() })
        let host = NSHostingView(rootView: view.miniBoxDisplay(showsToast: false))
        host.sizingOptions = []
        if isBare {
            // Only the bar: Esc closes it, so the three buttons and their strip are noise.
            host.safeAreaRegions = []
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(button)?.isHidden = true }
        }
        panel.contentView = host
        MiniBoxWindowDragInstaller.install(on: panel, policy: isBare ? historyPlace.dragging() : .default)
        // No saved frame: a size the user once dragged larger must not make every later search open giant.
        MiniBoxWindowPolicy.shared.install(panel, key: nil, minimum: Self.minimum)
        if isBare { MiniBoxWindowPolicy.shared.letGo(panel, follow: historyPlace.follow) }
        return panel
    }

    private func run(_ item: MiniBoxSearchResult) {
        if item.staysOpen {
            item.perform()
            return model.refresh(keepsSelection: true)
        }
        dismiss()
        Task { @MainActor in item.perform() }
    }

    private func handle(_ event: NSEvent) -> Bool {
        switch Int(event.keyCode) {
        case kVK_DownArrow: model.move(1)
        case kVK_UpArrow: model.move(-1)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            model.openSelection(run)
        // With words in the field, ⌘⌫ belongs to the field.
        case kVK_Delete where event.modifierFlags.contains(.command) && model.query.isEmpty: model.selected.map(model.remove)
        case kVK_Escape:
            if model.layout == .history && model.historyQuery != model.query { model.historyQuery = ""; model.finishTyping() }
            else if !model.goBack() { dismiss() }
        case kVK_Tab: model.cycleCategory(event.modifierFlags.contains(.shift) ? -1 : 1)
        default: return false
        }
        return true
    }
}

struct CommandPaletteView: View {
    @AppStorage(MiniBoxCalmLook.key) private var calmLook = false
    @Environment(\.miniboxScale) private var metrics
    @Bindable var model: CommandPaletteModel
    let onRun: (MiniBoxSearchResult) -> Void
    var onAsk: (@MainActor (MiniBoxSearchResult) -> Void)? = nil
    var close: () -> Void = {}
    @FocusState private var isFocused: Bool
    private typealias Ink = MiniBoxTheme.Obsidian

    var body: some View {
        Group {
            if model.layout == .history {
                VetoHistoryLines(model: model, focus: $isFocused, onRun: onRun, onAsk: onAsk, close: close)
            } else if calmLook {
                CalmCommandPalette(model: model, focus: $isFocused, onRun: onRun)
            } else {
                legacyPalette
            }
        }
        .onAppear(perform: focus)
        .onChange(of: model.focusTrigger) { focus() }
        // A message that arrives while the search is open appears without a new search.
        .onChange(of: model.isPresented ? MiniBoxCalmRadar.shared.revision : nil) { old, new in
            if old != nil, new != nil { model.refresh(keepsSelection: true) }
        }
    }

    private var legacyPalette: some View {
        VStack(spacing: 0) {
            field
            line
            if model.isFiltered { HStack { ScrollView(.horizontal) { categories }; SearchReadingChip(model: model).padding(.trailing, metrics.space(14)) }.fixedSize(horizontal: false, vertical: true) }
            if model.results.isEmpty { nothing } else { list }
            line
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .miniBoxWindowShell(.system)
    }

    private var line: some View { Rectangle().fill(Ink.line).frame(height: 1) }

    private func focus() {
        Task { @MainActor in
            isFocused = false
            await Task.yield()
            isFocused = true
        }
    }

    private var field: some View {
        HStack(spacing: metrics.space(12)) {
            Image(systemName: "magnifyingglass").font(metrics.iconFont(17, weight: .semibold)).foregroundStyle(Ink.muted)
            TextField(L("O que você quer fazer?"), text: $model.query).textFieldStyle(.plain)
                .font(metrics.font(18)).foregroundStyle(Ink.ink).focused($isFocused)
            if !model.query.isEmpty {
                Button { model.query = ""; focus() } label: { Image(systemName: "xmark.circle.fill").font(metrics.font(15)).foregroundStyle(Ink.faint) }
                    .buttonStyle(.plain).miniBoxIconLabel(name: L("Limpar"), side: .bottom)
            }
        }
        .padding(.horizontal, metrics.space(18)).frame(height: metrics.controlHeight(56))
        .miniBoxWindowDragHandle()
    }

    private var categories: some View {
        HStack(spacing: metrics.space(6)) {
            chip(L("Tudo"), nil, count: model.counts.values.reduce(0, +))
            ForEach(model.categories) { chip($0.title, $0, count: model.counts[$0, default: 0]) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, metrics.space(14)).padding(.top, metrics.space(10))
    }

    private func chip(_ title: String, _ category: MiniBoxSearchCategory?, count: Int) -> some View {
        let isOn = model.category == category
        return Button { model.category = category } label: {
            HStack(spacing: metrics.space(6)) {
                Text(title).fontWeight(.semibold).foregroundStyle(isOn ? Ink.ink : Ink.muted)
                Text("\(count)").monospacedDigit().foregroundStyle(Ink.faint)
            }
            .font(metrics.font(.callout)).lineLimit(1).fixedSize()
            .padding(.horizontal, metrics.space(11)).frame(height: metrics.controlHeight(28))
            .background(.white.opacity(isOn ? 0.15 : 0.05), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: metrics.space(2)) {
                    ForEach(model.sections) { section in
                        if !section.title.isEmpty {
                            Text(section.title).font(metrics.font(.caption).weight(.semibold)).foregroundStyle(Ink.faint)
                                .padding(.horizontal, metrics.space(10)).padding(.top, metrics.space(8))
                        }
                        ForEach(section.items) { item in
                            CommandPaletteRow(item: item, isSelected: item.id == model.selectedID) { onRun(item) }.id(item.id)
                        }
                    }
                }
                .padding(metrics.space(8))
            }
            .onChange(of: model.selectedID) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .frame(maxHeight: .infinity)
    }

    private var nothing: some View {
        VStack(spacing: metrics.space(8)) {
            Text(model.query.isEmpty ? L("Nada aqui ainda") : L("Nada com “\(model.query)”"))
                .font(metrics.font(17, weight: .bold)).foregroundStyle(Ink.ink)
            Text(L("Tente outra palavra.")).font(metrics.font(.body)).foregroundStyle(Ink.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: metrics.space(14)) {
            Text(L("↑↓ escolher"))
            Text(model.selectedID?.hasPrefix("prism.quickchat.") == true ? L("↩ enviar") : L("↩ abrir"))
            Text(L("Tab filtrar"))
            Spacer(minLength: 0)
            Text(model.isFiltered ? L("Esc voltar") : L("Esc fechar"))
        }
        .font(metrics.font(.caption)).foregroundStyle(Ink.faint).lineLimit(1)
        .padding(.horizontal, metrics.space(18)).frame(height: metrics.controlHeight(34))
        .miniBoxWindowDragHandle()
    }
}

private struct CommandPaletteRow: View {
    @Environment(\.miniboxScale) private var metrics
    let item: MiniBoxSearchResult
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false
    private typealias Ink = MiniBoxTheme.Obsidian

    private var isShortcut: Bool { item.badge?.contains { "⌘⌥⌃⇧".contains($0) } == true }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        Button(action: action) {
            HStack(spacing: metrics.space(12)) {
                Image(systemName: item.symbolName).font(metrics.iconFont(14, weight: .semibold)).foregroundStyle(item.accent)
                    .frame(width: metrics.icon(24))
                Text(item.title).font(metrics.font(14, weight: .medium)).foregroundStyle(Ink.ink).layoutPriority(1)
                Text(item.subtitle).font(metrics.font(.callout)).foregroundStyle(Ink.faint)
                Spacer(minLength: metrics.space(8))
                if let badge = item.badge {
                    Text(badge).font(metrics.font(.callout).weight(isShortcut ? .semibold : .regular))
                        .foregroundStyle(isShortcut ? Ink.muted : Ink.faint).fixedSize()
                }
            }
            .lineLimit(1)
            .padding(.horizontal, metrics.space(10)).frame(height: metrics.controlHeight(36))
            .background(.white.opacity(isSelected ? 0.13 : isHovering ? 0.06 : 0), in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// "Buscar em tudo" types like a window but opens like a panel: it takes the keyboard without activating MiniBox.
final class CommandPalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override init(contentRect: NSRect, styleMask: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        MiniBoxWindowPolicy.shared.isLetGo(self) ? VetoPlace.reachable(frameRect, on: MiniBoxWindowPlacement.screens)
            : MiniBoxWindowPlacement.constrain(frameRect, in: self) { super.constrainFrameRect(frameRect, to: screen) }
    }
}
