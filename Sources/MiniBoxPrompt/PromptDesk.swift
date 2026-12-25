import AppKit
import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

/// ⌥⇧M. Takes what is in the message box, or what the person says, reads the conversation it goes to, and puts a good prompt in its place.
/// ⌥⇧B is the same window for who wants to talk first: it opens listening and asks one thing at a time while the prompt grows.
/// Nothing is ever sent.
@MainActor
public final class PromptDesk {
    let session: PromptSession
    private var panel: PromptPanel?
    private var field: MiniBoxReplyField?
    private var window: MiniBoxWindowSeen?
    /// The draft was a selected part of the field: only that part changes.
    private var isPart = false
    private var request = 0
    private let finder = MiniBoxPlaceFinder()
    private var environment = ""

    private let store: PromptStore?

    /// `keepsWork` writes each prompt to the disk of this Mac, so that it can be found again. A test keeps nothing.
    public convenience init(defaults: UserDefaults = .standard, keepsWork: Bool = false) {
        self.init(defaults: defaults, store: keepsWork ? .standard : nil)
    }

    init(defaults: UserDefaults, store: PromptStore?) {
        self.store = store
        session = PromptSession(defaults: defaults, store: store)
        // One switch in the settings says if anything is kept.
        session.canKeep = { PresentationHistory.shared.isOn }
        session.onDeliver = { [weak self] in self?.deliver() }
    }

    public var isOpen: Bool { panel?.isVisible == true }
    public func toggle(isTalk: Bool = false) { if isOpen, session.isTalk == isTalk { close() } else { open(isTalk: isTalk) } }

    var appName: String { field?.shortName ?? "" }
    /// Nothing was in the message box, so there is nothing to change: the words say what will happen.
    private(set) var isNew = false

    public func open(isTalk: Bool = false) { open(isTalk: isTalk, resuming: nil) }

    private func open(isTalk: Bool, resuming found: PromptRecord?) {
        let pointer = NSEvent.mouseLocation, app = MiniBoxTextBridge.resolveExternalApplication()
        window = MiniBoxTextBridge.frontWindow()
        request += 1
        let mine = request, window = window, finder = finder
        field?.release(); field = nil; isPart = false; isNew = false
        // In a call the microphone would hear the call.
        let canListen = session.isListening || !PresentationVoice.microphoneIsOpen()
        session.look(isTalk: isTalk)
        if let found { session.resume(found) }
        session.isMicrophoneTaken = !canListen
        show(near: pointer)
        // It hears from the first word, also while it still reads the conversation.
        if isTalk, canListen, found == nil { session.toggleListening() }
        Task { [weak self] in await self?.session.findBrains() }
        Task { [weak self] in
            async let seen = Task.detached { () -> (MiniBoxPlace?, [MiniBoxPlaceFinder.Conversation], String) in
                let place = window.map(finder.find)
                return (place, place?.thread == nil ? [] : finder.recentConversations(besides: place?.thread), finder.environment)
            }.value
            // The copy of a selection needs the app in front, so it comes before the search for the field.
            let selected = await SelectedTextIngestor.captureSelectedText()?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let field: MiniBoxReplyField? = if let app { await MiniBoxReplyField.find(in: app, near: pointer) } else { nil }
            let (place, others, environment) = await seen
            guard let self, self.request == mine, self.isOpen else { field?.release(); return }
            self.field = field
            self.environment = environment
            self.isNew = field?.isEmpty == true
            let written = self.isNew ? "" : field?.previousText ?? ""
            self.isPart = !selected.isEmpty && MiniBoxReplyField.holds(written, selected)
            var here = PromptPlace(app: window?.app ?? "", project: place?.project ?? "", conversation: place?.conversation ?? "", messages: place?.messages ?? [])
            if here.messages.isEmpty, let app { here.screen = await MiniBoxWindowText.read(app, at: pointer, byPointer: false)?.text ?? "" }
            guard self.request == mine, self.isOpen else { return }
            self.panel?.makeKey()
            // Something selected in the conversation while a draft waits in the box is what the draft talks about.
            let isAbout = !selected.isEmpty && !written.isEmpty && !self.isPart
            if isAbout { here.marked = selected }
            let draft = selected.isEmpty || isAbout ? written : selected
            self.session.begin(found == nil ? draft : "", at: here, others: others.map { .init(id: $0.id, project: $0.project, title: $0.title) })
            // Opened with nothing to read: the person came to talk.
            if draft.isEmpty, canListen, found == nil, !self.session.isListening, !self.session.isEarOff, !self.session.hasText { self.session.toggleListening() }
        }
    }

    public func close() {
        // The words are safe, and the person has to know it, or they say everything again.
        let isKept = session.isKept && session.hasWork && !session.isUsed
        // With a draft in the message box, the window opens with that draft and not with this work.
        let how = field == nil || isNew ? L("Abra de novo e aperte ↩ para continuar.") : L("Está na página inicial do Veto.")
        end(isDelivered: false)
        if isKept { ToastHUD.shared.show(title: L("Guardei o que você fez"), subtitle: how, symbolName: "tray.and.arrow.down", duration: 3) }
    }

    /// Opened from the history: the same window, where it stopped.
    func reopen(_ id: UUID) {
        guard let found = store?.find(id) else { return }
        open(isTalk: found.isTalk, resuming: found)
    }

    /// For the settings: how many are kept, and all of them to the Trash.
    public static var keptCount: Int { PromptStore.standard.count }
    public static func trashAll() { PromptStore.standard.trashAll() }

    /// Prompts and talks are found with everything else that the person read or asked.
    public func registerSearch() {
        guard let store else { return }
        var items: [PromptRecord] = [], stamp: Date?
        MiniBoxCommandSearch.shared.registerProvider(id: "prompts") { [weak self] query in
            // The files are read again only when one of them changed, and not at each letter.
            let now = store.stamp
            if now != stamp { (items, stamp) = (store.all(), now) }
            return items.compactMap { item in
                let place = item.place, answers = item.questions.map { "\($0.text) \($0.answer)" }.joined(separator: " ")
                return MiniBoxCommandSearch.matchScore(query: query, title: item.title, subtitle: "\(item.isTalk ? "Brainstorm" : "Prompt") \(place)", extra: "\(item.draft) \(item.prompt) \(answers)").map { score in
                    MiniBoxSearchResult(
                        id: "prompt.\(item.id)", title: item.title, subtitle: [item.isTalk ? "Brainstorm" : "Prompt", place].filter { !$0.isEmpty }.joined(separator: " · "), category: .prompt,
                        symbolName: item.isTalk ? "waveform.badge.mic" : "text.badge.checkmark", score: score, date: item.changed,
                        preview: { MiniBoxSearchPreview(lead: item.waits ?? item.title, points: Array((item.prompt.isEmpty ? item.draft : item.prompt).split(whereSeparator: \.isNewline).map(String.init).prefix(12)), origin: "\(place.isEmpty ? "" : place + " · ")\(MiniBoxMoment.group(item.changed)), \(MiniBoxMoment.label(item.changed))") },
                        remove: { store.trash(item.id); items.removeAll { $0.id == item.id } },
                        perform: { self?.reopen(item.id) })
                }
            }
        }
    }

    private func end(isDelivered: Bool) {
        request += 1
        session.close(isDelivered: isDelivered)
        field?.release(); field = nil
        hide()
    }

    // MARK: Giving it

    func copy() {
        guard !session.output.isEmpty else { return }
        MiniBoxTextBridge.copyToClipboard(session.output)
        session.markGiven()
        session.notice = L("Copiado")
    }

    /// Puts it in the message box it came from. If the window shows another conversation now, it is only copied.
    func deliver() {
        guard !session.prompt.isEmpty, !session.waitsToGive() else { return }
        let text = session.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let field, field.isAvailable else { return copyAndTell(L("Não achei o campo de mensagem. Cole com ⌘V.")) }
        if session.isBack, !field.isEmpty, !Self.knows(session, field.previousText) { return copyAndTell(L("O campo já tem outro texto, e não apaguei. Cole com ⌘V.")) }
        // The title of a conversation is exact. In another app it may only have a mark or a count that moves.
        let isExact = !session.place.conversation.isEmpty, title = window?.title, wasNew = field.isEmpty
        Task { [weak self, isPart] in
            guard let self else { return }
            self.session.ear.stop()
            self.panel?.orderOut(nil)
            let isThere = await field.swap(text, onlySelection: isPart) { Self.isSame(MiniBoxTextBridge.frontWindow()?.title, title, isExact: isExact) }
            self.finish(isThere, text, in: field.shortName, isNew: wasNew)
        }
    }

    /// No AI answered. What was said is worth more in the message box than in a window that failed.
    func deliverDraft() {
        session.useDraft()
        deliver()
    }

    /// The text of the message box is the draft of this work, or what this work gave before.
    static func knows(_ session: PromptSession, _ written: String) -> Bool {
        [session.draft, session.prompt].contains { MiniBoxReplyField.holds($0, written) }
    }

    static func isSame(_ now: String?, _ before: String?, isExact: Bool) -> Bool {
        guard !isExact else { return now == before }
        func letters(_ text: String?) -> String { String((text ?? "").filter(\.isLetter)) }
        return letters(now) == letters(before)
    }

    /// Opens the conversation that this belongs to and leaves the prompt there. A box with something written is not touched.
    func deliver(to other: PromptWriter.Other) {
        let text = session.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let there = MiniBoxPlaceFinder.Conversation(id: other.id, project: other.project, title: other.title)
        guard !text.isEmpty, let link = there.link(environment: environment) else { return }
        Task { [weak self] in
            guard let self else { return }
            self.session.ear.stop()
            self.panel?.orderOut(nil)
            NSWorkspace.shared.open(link)
            for _ in 0..<50 {
                try? await Task.sleep(for: .milliseconds(100))
                guard MiniBoxTextBridge.frontWindow()?.title == there.windowTitle, let app = MiniBoxTextBridge.resolveExternalApplication() else { continue }
                try? await Task.sleep(for: .milliseconds(300))
                let box = await MiniBoxReplyField.find(in: app, near: NSEvent.mouseLocation)
                defer { box?.release() }
                guard let box, box.isEmpty else { break }
                return self.finish(await box.swap(text), text, in: box.shortName, isNew: true)
            }
            self.finish(false, text, in: "", isNew: true)
        }
    }

    private func finish(_ isThere: Bool, _ text: String, in app: String, isNew: Bool) {
        if !isThere { MiniBoxTextBridge.copyToClipboard(text) }
        end(isDelivered: isThere)
        ToastHUD.shared.show(title: isThere ? L("\(isNew ? L("Colocado") : L("Trocado")) no \(app)") : L("Copiei a prompt"),
                             subtitle: isThere ? isNew ? L("Nada foi enviado. Confira e envie.") : L("Nada foi enviado. ⌘Z traz o antigo.") : L("Não consegui colocar sozinho. Cole com ⌘V."),
                             symbolName: isThere ? "checkmark" : "doc.on.clipboard", duration: 4)
    }

    private func copyAndTell(_ why: String) {
        MiniBoxTextBridge.copyToClipboard(session.output)
        session.markGiven()
        ToastHUD.shared.show(title: L("Copiei a prompt"), subtitle: why, symbolName: "doc.on.clipboard", duration: 4)
    }

    // MARK: The window

    private let place = VetoPlace("prompt")

    private func show(near pointer: CGPoint) {
        let screens = NSScreen.screens
        guard let index = MiniBoxWindowPlacement.screenIndex(for: pointer, frames: screens.map(\.frame)) else { return }
        let area = screens[index].visibleFrame, size = VetoSheetForm.meia.size(on: area.size, text: MiniBoxDisplayScale.shared.metrics.text)
        let window = panel ?? make()
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        // In the corner until the person moves it. Then it opens where they left it.
        window.setFrame(place.frame(on: area) ?? CGRect(x: area.maxX - size.width - 14, y: area.minY + 14, width: size.width, height: size.height), display: true)
        // The selection still belongs to the app in front until it is read.
        window.orderFrontRegardless()
        window.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
    }

    private func make() -> PromptPanel {
        let window = PromptPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        MiniBoxWindowShellHost.prepare(window, followSystemAppearance: true)
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.hasShadow = true
        window.title = "Prompt"
        window.level = .floating
        window.onEscape = { [weak self] in self?.close() }
        window.onDeliver = { [weak self] in self?.deliver() }
        window.onKey = { [weak self] in self?.press($0) ?? false }
        window.onCommandKey = { [weak self] in self?.press(command: $0) ?? false }
        let host = NSHostingView(rootView: PromptSheet(session: session, desk: self).miniBoxDisplay())
        host.sizingOptions = []
        window.contentView = host
        MiniBoxWindowDragInstaller.install(on: window, policy: MiniBoxWindowDragPolicy(onEnd: place.settle))
        panel = window
        return window
    }

    private func hide() {
        let hadKey = panel?.isKeyWindow == true
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        if hadKey, NSWorkspace.shared.frontmostApplication != .current { NSApp.deactivate() }
    }

    /// ⌘D is the microphone, as in the other windows. ⌘1, ⌘2 and ⌘3 say how far a talk goes, ⌘0 ends it, and then they say what to take from it. In a prompt they change the text.
    func press(command key: String) -> Bool {
        if key == "d" { session.toggleListening(); return true }
        if !session.isTalk, !session.isFirst, let number = Int(key), PromptTouch.allCases.indices.contains(number - 1) {
            session.press(PromptTouch.allCases[number - 1])
            return true
        }
        if session.isAtEnd, let number = Int(key), PromptForm.allCases.indices.contains(number - 1) {
            session.show(PromptForm.allCases[number - 1])
            return true
        }
        guard session.isTalk, let number = Int(key), (0...PromptLevel.allCases.count).contains(number) else { return false }
        if number == 0 { session.finish() } else { session.go(to: PromptLevel.allCases[number - 1]) }
        return true
    }

    /// A number answers the first open question, and 0 leaves it.
    func press(_ key: String) -> Bool {
        guard let open = session.open, let number = Int(key) else { return false }
        if number == 0 { session.skip(open); return true }
        guard open.answers.indices.contains(number - 1) else { return false }
        session.answer(open, open.answers[number - 1])
        return true
    }
}

// minibox-audit:ignore APPKIT-004 -- The class only: the one site that makes it installs MiniBoxWindowDragInstaller
final class PromptPanel: NSPanel {
    var onEscape: () -> Void = {}
    var onDeliver: () -> Void = {}
    var onKey: (String) -> Bool = { _ in false }
    var onCommandKey: (String) -> Bool = { _ in false }
    /// The keys are shown beside the answers, so they work also when the cursor waits in the empty field.
    private var isWriting: Bool { (firstResponder as? NSTextView).map { !$0.isFieldEditor || !$0.string.isEmpty } ?? false }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape() }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 53 { return onEscape() }
            if flags == .command, event.keyCode == 36 || event.keyCode == 76 { return onDeliver() }
            if flags == .command, let key = event.charactersIgnoringModifiers, onCommandKey(key) { return }
            if flags.isEmpty, !isWriting, let key = event.charactersIgnoringModifiers, onKey(key) { return }
            if MiniBoxNonActivatingKeyHelper.handleStandardEditShortcut(event, from: self) { return }
        }
        super.sendEvent(event)
    }
}
