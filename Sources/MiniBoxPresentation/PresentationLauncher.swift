import AppKit
import MiniBoxCore

/// A reading that was already made, as the start page and the dot show it: what it concluded and what it still asks.
package struct PresentationRecent: Identifiable, Sendable {
    package let id: UUID
    package var title: String
    package var ask: String?
    /// "Pede algo de você", or how many choices the reply waits for. Empty when nothing waits.
    package var waits = ""
    package var place: String
    package var opened: Date
    package var open: @MainActor @Sendable () -> Void

    package init(id: UUID = UUID(), title: String, ask: String? = nil, waits: String = "", place: String, opened: Date = Date(), open: @escaping @MainActor @Sendable () -> Void) {
        self.id = id; self.title = title; self.ask = ask; self.waits = waits; self.place = place; self.opened = opened; self.open = open
    }

    init(_ record: PresentationRecord, open: @escaping @MainActor @Sendable () -> Void) {
        let choices = record.openChoices
        self.init(id: record.id, title: record.title, ask: record.replied == nil ? record.deck?.ask : nil,
                  waits: choices == 0 ? "" : choices == 1 ? L("1 escolha sua") : L("\(choices) escolhas suas"),
                  place: record.source.name, opened: record.opened, open: open)
    }

    package var when: String {
        let day = MiniBoxMoment.group(opened), time = MiniBoxMoment.label(opened)
        return day == L("Hoje") || day == L("Ontem") ? day + ", " + time : time
    }
    package var detail: String { [waits, place, when].filter { !$0.isEmpty }.joined(separator: " · ") }
}

/// Reads the screen, the copy or the selection and opens the stage, for the Veto and for the Apresentação app. The newest
/// request wins; closing ends the one that is still reading.
@MainActor
package final class PresentationLauncher {
    package typealias Read = @MainActor (_ kind: PresentationSource.Kind, _ fromDot: Bool) async -> IngestedText?

    package let stage: PresentationStageController
    /// A new request begins, from the shortcut or from the stage itself.
    package var onStart: () -> Void = {}
    package var screenClipboard: (@MainActor () async -> String?)?
    private let read: Read
    /// The page of a copied link. Tests have no network.
    var readPage: @Sendable (URL, @escaping @MainActor @Sendable () -> Void) async -> LinkedPage.Outcome = { await LinkedPage.read($0, onAsk: $1) }
    /// Whether the stage is in front of the reader. Tests have no real windows.
    private let isOpen: @MainActor (CGPoint) -> Bool
    /// What the open stage was asked to show: only the same request closes it.
    private var shown: (kind: PresentationSource.Kind, online: Bool)?
    private var request = 0
    private(set) var reading: Task<Void, Never>?

    package init(stage: PresentationStageController = PresentationStageController(), read: @escaping Read = PresentationLauncher.read,
                 isOpen: (@MainActor (CGPoint) -> Bool)? = nil) {
        self.stage = stage
        self.isOpen = isOpen ?? { stage.closes(at: $0) }
        self.read = read
        stage.model.onSource = { [weak self] kind in
            // The selection is read from the app in front, so the stage steps aside for it.
            if kind == .selection { self?.stage.hide() }
            self?.start(kind, fromDot: false)
        }
        stage.onClosed = { [weak self] in self?.stopReading() }
        stage.onOpenPromised = { [weak self] in self?.open($0) }
    }

    /// `fromDot`: the pointer rests on the dot, so it does not say which window is the subject.
    /// `online`: Claude reads it, and the text leaves this Mac.
    package func present(_ kind: PresentationSource.Kind, fromDot: Bool = false, online: Bool = false) {
        if let shown, shown == (kind, online), isOpen(NSEvent.mouseLocation) { return stage.dismiss() }
        shown = (kind, online)
        start(kind, fromDot: fromDot, online: online)
    }

    /// What was opened before comes back as it was.
    package func reopen(_ id: UUID, from history: PresentationHistory = .shared) {
        let pointer = NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        onStart()
        stopReading()
        stage.model.preferences.reload()
        guard let record = history.open(id) else { return stage.presentEmpty(L("Este item não está mais no histórico."), near: pointer) }
        shown = (record.source.kind, record.online ?? false)
        stage.present(record, near: pointer)
    }

    /// It ended while another reading was on the page, and is opened from its card. It may not be in the history.
    private func open(_ record: PresentationRecord) {
        onStart()
        stopReading()
        shown = (record.source.kind, record.online ?? false)
        stage.present(record, near: NSEvent.mouseLocation)
    }

    /// The last readings, to go on from the dot or from the start page. Nothing when the person keeps no history.
    package func recent(_ count: Int, from history: PresentationHistory = .shared) -> [PresentationRecent] {
        guard history.isOn else { return [] }
        return history.all.prefix(count).map { record in
            let id = record.id
            return PresentationRecent(record) { [weak self] in self?.reopen(id, from: history) }
        }
    }

    /// What the iPhone sent, with the full reading.
    package func present(fromPhone name: String, text: String, picture: Data?) {
        let pointer = NSEvent.mouseLocation
        onStart()
        stopReading()
        stage.model.preferences.reload()
        stage.model.isOnline = false
        shown = nil
        guard !text.isEmpty else { return stage.presentEmpty(L("Não achei texto no que veio do iPhone."), near: pointer) }
        stage.present(fromPhone: PresentationSource(kind: .screen, name: name, text: text, image: picture), near: pointer)
    }

    /// What was dropped on the start page: files, a link, a picture or text.
    package func present(dropped pasteboard: NSPasteboard) {
        // Read now: the drag takes its content away when it ends.
        let kept = SelectedTextIngestor.Dropped(pasteboard)
        shown = (.clipboard, false)
        start(.clipboard, fromDot: true) { await kept.read() }
    }

    /// "Buscar em tudo" and the history find what was presented.
    package func registerSearch(in history: PresentationHistory = .shared) {
        MiniBoxCommandSearch.shared.registerProvider(id: "presentation") { [weak self] query in
            history.results(query) { self?.reopen($0, from: history) }
        }
    }

    /// What is still being read will not open the stage.
    package func stopReading() {
        request += 1
        reading?.cancel()
        reading = nil
    }

    private func start(_ kind: PresentationSource.Kind, fromDot: Bool, online: Bool = false, given: (@MainActor () async -> IngestedText?)? = nil) {
        let pointer = NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        onStart()
        stopReading()
        stage.model.preferences.reload()
        stage.model.isOnline = online
        let mine = request
        let clipboardVersion = kind == .screen && screenClipboard != nil ? NSPasteboard.general.changeCount : nil
        // While a selection is read the keyboard stays with the app in front. The photo leaves the stage out.
        if kind == .selection || kind == .clipboard { showReadingSoon(mine, near: pointer) }
        else { stage.showReading(near: pointer, claimKey: true) }
        reading = Task { [weak self, read] in
            var found = if let given { await given() } else { await read(kind, fromDot) }
            guard let self, self.request == mine, !Task.isCancelled else { return }
            // A link alone becomes what it opens. Links inside a window or a long text are only part of it.
            if let link = found, kind == .selection || kind == .clipboard, PresentationLink.isLink(link.text) {
                self.stage.showReading(near: pointer, claimKey: true)
                found = await PresentationLink.read(link) { [weak self] in self?.request == mine }
                guard self.request == mine, !Task.isCancelled else { return }
            }
            else if let copied = found, copied.imagePNGData == nil, kind == .selection || kind == .clipboard, var thing = CopiedThing.of(copied.text) {
                if thing.readsPage, let url = thing.urls.first {
                    self.stage.showReading(near: pointer, claimKey: true)
                    self.stage.model.fetching = CopiedThing.site(url)
                    let outcome = await self.readPage(url) { [weak self] in if self?.request == mine { self?.stage.model.asksForBrowser = true } }
                    guard self.request == mine, !Task.isCancelled else { return }
                    if case .page(let page) = outcome {
                        found = IngestedText(text: (page.title.isEmpty ? "" : "# \(page.title)\n") + page.text, sourceAppName: CopiedThing.site(url), method: "Link")
                    } else {
                        thing.explain(outcome)
                        thing.readsPage = false
                    }
                }
                if !thing.readsPage {
                    self.reading = nil
                    return self.stage.present(thing, near: pointer)
                }
            }
            var source = await Task.detached(priority: .userInitiated) { [found] in
                found.map { PresentationSource($0, as: kind) }
            }.value
            guard self.request == mine, !Task.isCancelled else { return }
            if let clipboardVersion, let screen = source, !screen.lines.isEmpty,
               clipboardVersion == NSPasteboard.general.changeCount {
                let clip = await self.screenClipboard?()
                guard self.request == mine, !Task.isCancelled else { return }
                if let clip, clipboardVersion == NSPasteboard.general.changeCount {
                    let combined = await screen.includingClipboard(clip, related: PresentationPlanner.related)
                    guard self.request == mine, !Task.isCancelled else { return }
                    if clipboardVersion == NSPasteboard.general.changeCount { source = combined }
                }
            }
            self.reading = nil
            if let source, !source.isEmpty {
                self.stage.present(source, near: pointer)
            } else {
                self.stage.presentEmpty(PresentationSource.missing(kind), near: pointer)
            }
        }
    }

    /// Let a fast capture pick its final size before showing the window.
    private func showReadingSoon(_ mine: Int, near pointer: CGPoint) {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, self.request == mine, self.reading != nil, self.stage.model.status != .capturing else { return }
            self.stage.showReading(near: pointer, claimKey: false)
        }
    }

    package static func read(_ kind: PresentationSource.Kind, fromDot: Bool) async -> IngestedText? {
        switch kind {
        case .screen: await SelectedTextIngestor.captureScreen(frontWindowFirst: fromDot)
        case .selection: await SelectedTextIngestor.captureSelectedText()
        case .window: await SelectedTextIngestor.captureVisibleScreenContext()
        case .clipboard: await SelectedTextIngestor.captureClipboardPicture() ?? SelectedTextIngestor.captureClipboardTextOrFile()
        }
    }
}
