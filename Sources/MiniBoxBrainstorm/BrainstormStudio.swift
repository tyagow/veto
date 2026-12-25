import AppKit
import MiniBoxCore
import MiniBoxPresentation
import UniformTypeIdentifiers

/// The brainstorm studio, as the app opens it. The shortcut opens it with the selected text, writes when it is open, and
/// closes it when the person was already writing.
@MainActor
public final class BrainstormStudio {
    let session: BrainstormSession
    let stage: BrainstormStage
    /// Reads the selected text without touching what was copied.
    var readSelection: () async -> IngestedText? = { await SelectedTextIngestor.captureSelectedText() }
    private var request = 0

    package init(preferences: PresentationPreferences) {
        session = BrainstormSession()
        stage = BrainstormStage(session: session, preferences: preferences)
        wire()
    }

    init(session: BrainstormSession, preferences: PresentationPreferences) {
        self.session = session
        stage = BrainstormStage(session: session, preferences: preferences)
        wire()
    }

    private func wire() {
        session.onClose = { [weak self] in self?.close() }
        session.onOpen = { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: $0)]) }
        session.onCopy = { MiniBoxTextBridge.copyToClipboard($0) }
        session.onSave = { [weak self] in self?.save($0, $1) }
        session.onRead = { await Self.read($0) }
        stage.onMicrophone = { [weak self] in self?.toggleMicrophone() }
    }

    public var onWrite: (@MainActor (String) -> Void)? {
        didSet { stage.onWrite = onWrite }
    }

    public var currentID: UUID { session.record.id }

    public func openPlan(_ id: UUID) {
        reopen(id)
        if session.record.id == id { session.showsPlan = true }
    }

    public var isOpen: Bool { stage.isShown }
    public var voice: MiniBoxTalkVoice { session.voice }

    /// From the settings. With the studio open it changes at once.
    public func choose(_ voice: MiniBoxTalkVoice.Choice) {
        if stage.isShown { session.speak(with: voice) } else { session.voice.choice = voice }
    }

    public func toggle() {
        guard stage.isShown else { return open() }
        if stage.isTyping { close() } else { stage.write() }
    }

    package func open(reading: PresentationSource) {
        request += 1
        session.deafen()
        session.begin(with: BrainstormSource(name: reading.name, text: reading.lines.joined(separator: "\n")), copied: nil)
        stage.preferences.reload()
        stage.show(near: NSEvent.mouseLocation)
    }

    public func open() {
        let pointer = NSEvent.mouseLocation
        open(copied: Self.copied()) { stage.show(near: pointer) }
    }

    func open(copied: String?, show: () -> Void) {
        session.deafen()
        request += 1
        let mine = request
        session.begin(with: nil, copied: copied)
        session.reading()
        stage.preferences.reload()
        show()
        Task { [weak self, readSelection] in
            let found = await readSelection()
            guard let self, self.request == mine, self.session.status == .reading else { return }
            let text = found?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self.session.begin(with: text.isEmpty ? nil : BrainstormSource(name: L("Texto marcado · \(found?.sourceAppName ?? "")"), text: text), copied: copied)
            self.stage.write()
        }
    }

    /// A talk of the history, as it was. The microphone waits for the person.
    public func reopen(_ id: UUID) {
        if stage.isShown { close() }
        guard let record = session.store.all().first(where: { $0.id == id }) else { return }
        request += 1
        stage.preferences.reload()
        session.goOn(with: record)
        stage.show(near: NSEvent.mouseLocation)
    }

    /// The history finds the talks, with their plans.
    public func registerSearch() {
        var read: (at: ContinuousClock.Instant, talks: [BrainstormRecord])?
        MiniBoxCommandSearch.shared.registerProvider(id: "studio") { [weak self] query in
            guard let self else { return [] }
            if read.map({ $0.at.duration(to: .now) > .seconds(1) }) ?? true { read = (.now, session.store.all()) }
            return (read?.talks ?? []).filter { !$0.isEmpty }.compactMap { talk in
                let plan = talk.board.hasPlan, said = talk.turns.map(\.text)
                return MiniBoxCommandSearch.matchScore(query: query, title: talk.title, subtitle: plan ? L("com plano") : "", extra: said.joined(separator: " ")).map { score in
                    MiniBoxSearchResult(
                        id: "studio.\(talk.id)", title: talk.title, subtitle: plan ? L("Com plano") : L("\(said.count) falas"), category: .studio, symbolName: "lightbulb", score: score, date: talk.changed,
                        preview: { MiniBoxSearchPreview(lead: talk.title, points: Array(said.suffix(5)), origin: L("Estúdio · \(MiniBoxMoment.group(talk.changed)), \(MiniBoxMoment.label(talk.changed))")) },
                        remove: { [weak self] in self?.session.store.trash(talk.id); read = nil }
                    ) { [weak self] in self?.reopen(talk.id) }
                }
            }
        }
    }

    public func close() {
        request += 1
        session.end()
        stage.hide()
    }

    private func toggleMicrophone() {
        session.hush()
        if session.isListening { session.deafen() } else { session.listen() }
    }

    /// The first words of the copy, to offer it. It is used only when the person asks.
    private static func copied() -> String? {
        guard let text = MiniBoxTextBridge.readSafeClipboardText()?.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " "), !text.isEmpty else { return nil }
        return text.count > 34 ? text.prefix(32).trimmingCharacters(in: .whitespaces) + "…" : text
    }

    private static func read(_ kind: PresentationSource.Kind) async -> BrainstormSource? {
        guard let found = await PresentationLauncher.read(kind, fromDot: true) else { return nil }
        let name = switch kind {
        case .clipboard: L("O que copiei")
        case .selection: L("Texto marcado · \(found.sourceAppName)")
        case .screen, .window: L("Janela · \(found.sourceAppName)")
        }
        return BrainstormSource(name: name, text: found.text, image: found.imagePNGData)
    }

    private func save(_ name: String, _ text: String) {
        let panel = NSSavePanel()
        panel.title = L("Salvar o plano")
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") + ".md"
        panel.level = NSWindow.Level(BrainstormStage.level.rawValue + 1)
        panel.begin { answer in
            guard answer == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                ToastHUD.shared.show(title: L("Plano salvo"), subtitle: url.lastPathComponent, symbolName: "checkmark", duration: 3)
            } catch { ToastHUD.shared.show(title: L("Não consegui salvar: \(error.localizedDescription)"), symbolName: "exclamationmark.triangle", duration: 5) }
        }
        panel.showHere()
    }
}
