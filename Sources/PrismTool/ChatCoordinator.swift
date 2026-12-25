import AppKit
import MiniBoxCore
import MiniBoxPresentation
import Observation
import SwiftUI

/// What the Chat page shows. The conversation itself belongs to the coordinator.
@MainActor @Observable
final class ChatWindowState {
    private static let listKey = "minibox.prism.showsList"

    fileprivate(set) var session: PrismCardSession
    /// The main window that holds the view now. It is nil while another page is open.
    @ObservationIgnored weak var host: NSWindow?
    var testForceVisible: Bool?
    var isVisible: Bool { testForceVisible ?? (host?.isVisible == true) }

    var showsList: Bool {
        didSet { UserDefaults.standard.set(showsList, forKey: Self.listKey) }
    }
    /// The list over the conversation, in a window that is too narrow for both.
    var isDrawerOpen = false
    var query = ""
    var filter = PrismSessionFilter.all
    /// The row that the arrow keys chose.
    var highlighted: UUID?
    /// True while "buscar nas conversas" hangs over the window.
    var isSearchOpen = false
    /// The turn that a search result opened. The conversation scrolls to it and marks it for a moment.
    var focusTurn: ChatTurnFocus?
    @ObservationIgnored private var searchStorage: ChatSearchModel?
    /// One search per window, so a second open keeps the files it already read.
    var search: ChatSearchModel {
        if let searchStorage { return searchStorage }
        let model = ChatSearchModel()
        searchStorage = model
        return model
    }

    var showModelSwitcherPopover = false
    @ObservationIgnored var handleModelKey: ((UInt16) -> Bool)?
    var commandFocusTrigger = 0
    /// The dock icon under the pointer, or nil.
    var hoveredTool: String?
    var voiceStartTrigger = 0
    /// Set by shortcuts/handoff before opening or focusing a window so `.onAppear` and `.onChange` both arm voice reliably.
    var pendingVoiceStart = false
    /// Set by the view while it is on screen. Returns true when it was listening and sent what was said.
    var sendDictation: (() -> Bool)?

    init(session: PrismCardSession) {
        self.session = session
        showsList = UserDefaults.standard.object(forKey: Self.listKey) as? Bool ?? true
    }
}

/// A turn to bring into view. The token changes on every jump, also to the same turn.
struct ChatTurnFocus: Equatable {
    let turn: UUID
    let token = UUID()
}

/// Owns every live conversation. The Chat page, the `⌥⇧E` card and the meeting panel show the same object, so one
/// conversation never has two copies or two running requests.
@MainActor @Observable
final class ChatCoordinator {
    struct Removed: Identifiable {
        let id: UUID
        let title: String
        fileprivate let record: PrismSessionRecord
        fileprivate let image: Data?
        fileprivate let session: PrismCardSession?
        fileprivate let wasShown: Bool
        fileprivate let heard: [AudioBriefRecord]
    }

    let main: ChatWindowState
    private(set) var live: [UUID: PrismCardSession] = [:]
    /// The one anonymous conversation. Nothing else keeps it, so it ends with its window or with `endAnonymous`.
    private(set) var anonymous: PrismCardSession?
    /// The last conversation that was deleted, while "Desfazer" is on screen.
    private(set) var removed: Removed?
    /// Conversations an embedded panel shows (a meeting's "Perguntar sobre a reunião"). Their answers are in sight there.
    @ObservationIgnored private var inPanels: [UUID: Int] = [:]

    @ObservationIgnored var speak: ((_ text: String, _ source: String, _ sessionID: UUID?) -> Void)?
    /// An answer came while no window showed its conversation.
    @ObservationIgnored var onAnswerOutOfSight: ((PrismCardSession) -> Void)?

    /// The Image Studio belongs to MiniBox. An app without it does not offer it.
    @ObservationIgnored var hasImageStudio = true
    private var store: PrismSessionStore { .shared }
    /// Recent folders and the default folder of new chats.
    let folders: PrismWorkspaceStore

    init(folders: PrismWorkspaceStore = .shared) {
        self.folders = folders
        main = ChatWindowState(session: Self.blank())
        main.session.startInDefaultFolder(folders)
        bind(main.session)
        store.onChangedElsewhere = { [weak self] in self?.changedElsewhere($0) }
    }

    static func blank(isEphemeral: Bool = false) -> PrismCardSession {
        PrismCardSession(ingested: IngestedText(text: "", sourceAppName: "Quick Chat", method: "Quick Chat"), isEphemeral: isEphemeral)
    }

    // MARK: - One object for each conversation

    /// The live object, or the saved conversation read once from the disk.
    func session(id: UUID) -> PrismCardSession? {
        if let session = live[id] { return session }
        if anonymous?.sessionID == id { return anonymous }
        guard let saved = store.loadSession(id: id) else { return nil }
        let session = PrismCardSession(record: saved.record, imagePNGData: saved.imagePNGData)
        bind(session)
        return session
    }

    private func bind(_ session: PrismCardSession) {
        if !session.isEphemeral { live[session.sessionID] = session }
        session.onTurnCompleted = { [weak self] in self?.answered($0) }
    }

    /// The other app wrote or deleted these conversations. The open ones show what is on the disk now, with the unsent
    /// draft of this app. One that works or belongs to a panel stays: its next save joins both.
    func changedElsewhere(_ ids: Set<UUID>) {
        for (id, old) in live where ids.contains(id) && inPanels[id] == nil && !old.isRunning && !old.isDistillingMemory
            && !old.isImageStudioVisible && old.attachedImages.isEmpty && old.summaryVoice?.isVoiceActive != true {
            guard let saved = store.loadSession(id: id) else {
                // A conversation that was never saved is not on the disk either.
                guard !old.turns.isEmpty, !old.hasDraft else { continue }
                live[id] = nil
                if main.session === old { newChat(in: main) }
                continue
            }
            let new = PrismCardSession(record: saved.record, imagePNGData: saved.imagePNGData)
            new.commandText = old.commandText
            old.onTurnCompleted = nil
            bind(new)
            if main.session === old { main.session = new }
        }
    }

    /// Conversations that nobody shows stay live only while they work or keep an unsent draft.
    private func sweep() {
        let shown = Set(inPanels.keys).union([main.session.sessionID])
        live = live.filter { id, session in
            shown.contains(id) || session.isRunning || session.isDistillingMemory || session.hasDraft
                || session.summaryVoice?.isVoiceActive == true
        }
    }

    /// Unsent questions that were never saved, so the list can show them.
    func drafts(besides shown: PrismCardSession) -> [PrismCardSession] {
        let saved = Set(store.index.map(\.id))
        return live.values.filter { $0 !== shown && !saved.contains($0.sessionID) && $0.hasDraft }.sorted { $0.createdAt > $1.createdAt }
    }

    private func answered(_ session: PrismCardSession) {
        guard !(main.session === session && main.isVisible), inPanels[session.sessionID] == nil else { return }
        onAnswerOutOfSight?(session)
        sweep()
    }

    // MARK: - Windows

    func show(_ session: PrismCardSession, in window: ChatWindowState) {
        if session.isEphemeral {
            if let old = anonymous, old !== session { end(old) }
            anonymous = session
        }
        bind(session)
        window.isDrawerOpen = false
        window.isSearchOpen = false
        window.showModelSwitcherPopover = false
        window.highlighted = nil
        window.focusTurn = nil
        if window.session !== session { window.session = session }
        sweep()
    }

    @discardableResult
    func open(_ id: UUID, in window: ChatWindowState) -> Bool {
        guard let session = session(id: id) else { return false }
        show(session, in: window)
        return true
    }

    /// The main window closed. The anonymous conversation has no copy, so it ends unless a panel still shows it.
    func windowClosed() {
        if let anonymous, inPanels[anonymous.sessionID] == nil { endAnonymous() }
        sweep()
    }

    // MARK: - New conversations

    /// Reuses an untouched empty conversation. An unsent draft stays in its own.
    /// A new chat starts in the default folder; a folder asked for here wins over it.
    @discardableResult
    func newChat(in window: ChatWindowState, workspace: String? = nil) -> PrismCardSession {
        if workspace == nil, window.session.isUntouched {
            let session = window.session
            session.setChatMode(.fast)
            if !folders.isDefaultFolder(session.workspacePath) {
                if session.profileOverride?.backend == .piCLI { session.setProfileOverride(nil) }
                if session.workspacePath != nil { session.setWorkspacePath(nil) }
                session.startInDefaultFolder(folders)
            }
            show(session, in: window)
        } else {
            let session = Self.blank()
            if let workspace { session.setWorkspacePath(workspace) } else { session.startInDefaultFolder(folders) }
            show(session, in: window)
        }
        window.commandFocusTrigger += 1
        return window.session
    }

    /// A conversation about a text or an image. The same content opens its saved answer again.
    func conversation(about ingested: IngestedText, instruction: String? = nil, refresh: Bool = false) -> PrismCardSession {
        if instruction == nil, !refresh,
           let cached = store.findCachedSession(sourceText: ingested.text, imagePNGData: ingested.imagePNGData, systemContextID: nil),
           let saved = session(id: cached.id), saved.turns.contains(where: { $0.error == nil && !$0.isInterrupted && !$0.markdown.isEmpty }) {
            saved.loadedFromCache = true
            return saved
        }
        // This text was only heard (`⌥⇧L`): explain it in the same conversation, with its audio.
        if instruction == nil, !refresh,
           let cached = store.findCachedSession(sourceText: ingested.text, imagePNGData: ingested.imagePNGData, systemContextID: nil, isAnswered: false),
           let heard = session(id: cached.id), heard.turns.isEmpty {
            heard.run(tier: .quickSummary)
            return heard
        }
        let session = PrismCardSession(ingested: ingested)
        bind(session)
        session.run(tier: .quickSummary, instruction: instruction)
        return session
    }

    func openAnonymous(in window: ChatWindowState) {
        show(anonymous ?? Self.blank(isEphemeral: true), in: window)
        window.commandFocusTrigger += 1
    }

    /// Forgets the anonymous conversation and stops its request. There is no undo.
    func endAnonymous() {
        guard let session = anonymous else { return }
        anonymous = nil
        end(session)
        if main.session === session { newChat(in: main) }
    }

    private func end(_ session: PrismCardSession) {
        for turn in session.turns { MiniBoxDesktopCard.close(id: turn.id) }
        session.onTurnCompleted = nil
        session.cancel()
    }

    // MARK: - Conversations about a meeting (or card, or moment)

    /// The one conversation about this context: the live object, else the newest saved one, else a new one. A new one
    /// reaches the history only with its first question. Each call brings the text and the title up to date.
    func conversation(for context: MiniBoxChatContext) -> PrismCardSession {
        let open = live.values.filter { $0.contextReference?.id == context.id }.max { $0.createdAt < $1.createdAt }
        let saved = open == nil
            ? store.index.filter { $0.contextReference?.id == context.id }.max { $0.updatedAt < $1.updatedAt }.flatMap { self.session(id: $0.id) }
            : nil
        let session = open ?? saved ?? Self.blank()
        ChatContextBridge.attach(context, to: session)
        bind(session)
        return session
    }

    /// An embedded panel shows the conversation, so its answers need no notice and it stays live.
    func panelOpened(_ session: PrismCardSession) {
        bind(session)
        inPanels[session.sessionID, default: 0] += 1
    }

    func panelClosed(_ session: PrismCardSession) {
        let count = (inPanels[session.sessionID] ?? 1) - 1
        inPanels[session.sessionID] = count > 0 ? count : nil
        sweep()
    }

    /// "Abrir no Chat": the main window goes on with the conversation about the context.
    @discardableResult
    func openInMain(_ context: MiniBoxChatContext) -> PrismCardSession {
        let session = conversation(for: context)
        show(session, in: main)
        main.commandFocusTrigger += 1
        return session
    }

    /// The sources start to read now, so that the first question finds them ready.
    func openAssistant(in window: ChatWindowState) {
        MiniBoxKnowledge.shared.prepare()
        show(conversation(for: Assistant.context), in: window)
        window.commandFocusTrigger += 1
    }

    // MARK: - Delete, undo, pin

    func delete(_ id: UUID) {
        if anonymous?.sessionID == id { return endAnonymous() }
        let session = live.removeValue(forKey: id)
        // Stop the request first. A later stop would save the conversation again.
        if let session { end(session) }
        let saved = store.loadSession(id: id)
        let order = store.sortedIndex.map(\.id)
        let position = order.firstIndex(of: id) ?? 0
        store.deleteSession(id: id)
        let next = order.filter { $0 != id }
        let wasShown = main.session.sessionID == id
        if wasShown {
            let neighbor = next.isEmpty ? nil : next[min(position, next.count - 1)]
            if neighbor.map({ open($0, in: main) }) != true { newChat(in: main) }
        }
        guard let saved else { return }
        let heard = AudioBriefConfigStore.shared.forget(text: saved.record.sourceText, answers: saved.record.turns.map(\.markdown),
                                                        audioFilePath: saved.record.audioFilePath, usedElsewhere: Set(store.index.compactMap(\.audioFilePath)))
        removed = Removed(id: id, title: saved.record.title, record: saved.record, image: saved.imagePNGData,
                          session: session, wasShown: wasShown, heard: heard)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if self?.removed?.id == id { self?.removed = nil }
        }
    }

    func undoDelete() {
        guard let removed else { return }
        self.removed = nil
        store.restoreSession(removed.record, imagePNGData: removed.image)
        AudioBriefConfigStore.shared.putBack(removed.heard)
        if let session = removed.session { bind(session) }
        if removed.wasShown { open(removed.id, in: main) }
        sweep()
    }

    func togglePin(_ id: UUID) {
        if let session = live[id] { session.toggleSessionPin() } else { store.togglePin(id: id) }
    }
}

extension PrismCardSession {
    var hasDraft: Bool { !commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var hasSource: Bool { hasOriginalSourceText || ingested.hasImage }
    /// Nothing was asked, written or attached.
    var isUntouched: Bool { turns.isEmpty && !hasSource && !hasDraft && !isEphemeral }
}

/// Reads the keys of its own window before AppKit's field editor takes the arrows and Escape.
struct ChatKeyMonitor: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void = { _ in }
    let onKey: (NSEvent) -> Bool

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ probe: Probe, context: Context) {
        probe.onKey = onKey
        probe.onWindow = onWindow
    }

    final class Probe: NSView {
        var onKey: ((NSEvent) -> Bool)?
        var onWindow: ((NSWindow?) -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            onWindow?(window)
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
                return self.onKey?(event) == true ? nil : event
            }
        }
    }
}
