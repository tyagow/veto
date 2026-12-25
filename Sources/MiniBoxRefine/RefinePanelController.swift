import AppKit
import Carbon.HIToolbox
import Foundation
import MiniBoxCore
import Observation
import SwiftUI

/// Live state for the floating two-step Refine panel (`⌥⇧R`).
@MainActor
@Observable
public final class RefinePanelState {
    public enum Stage: Equatable {
        case pick
        case result
        case history
        case editor(RefineTemplate)
    }

    enum Delivery: Equatable { case placed(pid_t), copied }
    var delivery: Delivery?
    var writing = false
    var writePage = VetoWritePage.base
    var seen: MiniBoxCapturedScreenContext?
    var replyField: (any RefineReplyField)?
    var previousText = ""
    var backToPlan: (() -> Void)?
    var fromPlan: Bool { backToPlan != nil }
    public var stage: Stage = .pick
    public var captured = MiniBoxCapturedSelection(text: "", source: .empty, sourceAppName: "")
    public var inputText: String = ""
    public var isEditingInput: Bool = false
    public var query: String = ""
    public var selectedTemplateID: String?
    public var engineOverride: RefineEnginePreference?

    // Step 2 (Result / Streaming)
    public var activeTemplate: RefineTemplate?
    public var activeAdHocInstruction: String?
    public var outputText: String = ""
    public var statusText: String = ""
    public var errorText: String?
    public var isRunning: Bool = false
    public var showOriginal: Bool = false
    public var adjustmentText: String = ""
    public var lastEngineLabel: String = ""
    public var lastElapsedMs: Int = 0

    /// "Com contexto", when the person asked for it.
    public var deep: RefineDeepRun?
    public var showsDeep = false
    /// The window at the moment of the shortcut: the person may go to another one while the AI works.
    @ObservationIgnored public var window: MiniBoxWindowSeen?

    /// The version on the screen is the one that is copied or pasted.
    public var shownOutput: String { showsDeep ? (deep?.status == .ready ? deep?.text ?? "" : "") : outputText }

    /// A light version was asked for. "Com contexto" can come first, and then there is none.
    public var hasLight: Bool { activeTemplate != nil || activeAdHocInstruction != nil }

    public let voice = MiniBoxVoiceDictationController()
    @ObservationIgnored private var voiceBaseText: String = ""

    public init() {
        voice.onTranscript = { [weak self] text, _ in
            guard let self else { return }
            let base = self.voiceBaseText.trimmingCharacters(in: .whitespacesAndNewlines)
            let spoken = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if base.isEmpty {
                self.inputText = spoken
            } else if spoken.isEmpty {
                self.inputText = base
            } else {
                self.inputText = base + " " + spoken
            }
        }
    }

    public var effectiveInput: String {
        inputText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var wordCount: Int {
        effectiveInput.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    public var activeActionTitle: String {
        if let activeTemplate { return activeTemplate.name }
        if let adHoc = activeAdHocInstruction, !adHoc.isEmpty { return adHoc }
        return L("Refinado")
    }

    public var activeActionSymbol: String {
        activeTemplate?.symbolName ?? "sparkles"
    }

    public var prefersPastePrimary: Bool {
        let delivery = activeTemplate?.defaultDelivery ?? .replaceOrCopy
        return delivery == .replaceOrCopy && captured.canPasteBack
    }

    public func prepare(with captured: MiniBoxCapturedSelection, defaultEngine: RefineEnginePreference?, writing: Bool = false) {
        stopDictationIfNeeded()
        self.captured = captured
        self.inputText = captured.text
        self.isEditingInput = captured.isEmpty
        self.query = ""
        self.selectedTemplateID = nil
        self.engineOverride = defaultEngine
        self.writing = writing
        self.stage = writing ? .result : .pick
        self.writePage = .base
        self.seen = nil
        self.replyField?.release()
        self.replyField = nil
        self.previousText = captured.text
        self.backToPlan = nil
        self.delivery = nil
        self.activeTemplate = nil
        self.activeAdHocInstruction = nil
        self.outputText = ""
        self.statusText = ""
        self.errorText = nil
        self.isRunning = false
        self.showOriginal = false
        self.adjustmentText = ""
        self.lastEngineLabel = ""
        self.lastElapsedMs = 0
        self.deep = nil
        self.showsDeep = writing
        self.window = nil
    }

    public func toggleDictation() {
        if voice.state.isListening {
            voice.stopListening()
        } else {
            isEditingInput = true
            voiceBaseText = inputText
            voice.startListening()
        }
    }

    public func stopDictationIfNeeded() {
        if voice.state.isListening || voice.state == .requestingPermission {
            voice.stopListening()
        }
    }
}

/// Manages the lightweight floating `NSPanel` for two-step refinement, Turbo delivery (`⇧1`–`⇧6`),
/// safe paste-back into the previous macOS app, and Chat handoff.
@MainActor
public final class RefinePanelController {
    public nonisolated static let defaultPanelSize = CGSize(width: 640, height: 530)
    public nonisolated static let minimumPanelSize = CGSize(width: 520, height: 380)
    /// Aligns the header/search zone cleanly under the pointer (AppKit Y grows upward).
    public nonisolated static let cursorTopOffset: CGFloat = 64
    public nonisolated static let screenMargin: CGFloat = 12

    public static let shared = RefinePanelController()

    public let store: RefineStore
    public let state = RefinePanelState()

    private var panel: RefineFloatingPanel?
    private var runTask: Task<Void, Never>?
    private var keyMonitor: Any?
    private var focusRequestToken: Int = 0
    private let makeDeep: RefineDeepRun.Make
    private let presentsPanel: Bool
    /// The ones still at work, also after another text was opened.
    private var deepRuns: [RefineDeepRun] = []

    public convenience init(store: RefineStore = .shared) {
        self.init(store: store, makeDeep: { try await RefineContextEngine.make(engine: $0) })
    }

    init(store: RefineStore, presentsPanel: Bool = true, makeDeep: @escaping RefineDeepRun.Make) {
        self.store = store
        self.makeDeep = makeDeep
        self.presentsPanel = presentsPanel
    }

    public var isVisible: Bool {
        panel?.isVisible == true
    }

    /// Computes a frame anchored solely to the mouse cursor on the cursor's display,
    /// clamped inside that display's visible area so edges/corners remain fully usable.
    public nonisolated static func cursorRelativeFrame(
        size: CGSize = defaultPanelSize,
        pointer: CGPoint,
        screens: [(frame: CGRect, visible: CGRect)],
        minimum: CGSize = minimumPanelSize,
        margin: CGFloat = screenMargin
    ) -> (screenIndex: Int, frame: CGRect)? {
        MiniBoxWindowPlacement.nearCursor(
            size: size,
            pointer: pointer,
            screens: screens,
            minimum: minimum,
            margin: margin,
            topOffset: cursorTopOffset
        )
    }

    public func presentAnswer(_ text: String, sourcePID: pid_t?, canPasteBack: Bool, backToPlan: (() -> Void)? = nil) {
        if let backToPlan {
            runTask?.cancel()
            store.reload()
            let captured = MiniBoxCapturedSelection(text: text, source: .empty, sourceAppName: "Pensar", sourceAppPID: sourcePID, canPasteBack: canPasteBack)
            state.prepare(with: captured, defaultEngine: .deepM5, writing: true)
            state.showsDeep = false
            state.backToPlan = backToPlan
            state.outputText = text
            return show(at: NSEvent.mouseLocation)
        }
        present(captured: MiniBoxCapturedSelection(
            text: text, source: .selection, sourceAppName: "Chat",
            sourceAppPID: sourcePID, canPasteBack: canPasteBack && sourcePID != nil
        ))
    }

    public func openCapturingFrontmost(startDictating: Bool = false) {
        let invocationPointer = NSEvent.mouseLocation, window = MiniBoxTextBridge.frontWindow()
        Task { @MainActor in
            let captured = await MiniBoxTextBridge.captureFrontmostSelectionOrClipboard()
            // Back to what is being written with context, when there is no other text to refine.
            if !startDictating, self.returns(to: captured) { return self.show(at: invocationPointer) }
            if startDictating {
                self.present(captured: captured, startDictating: true, anchorPointer: invocationPointer)
                self.state.window = window
            } else {
                self.prepareWriting(captured, window: window)
                self.show(at: invocationPointer)
            }
        }
    }

    func prepareWriting(_ captured: MiniBoxCapturedSelection, window: MiniBoxWindowSeen?) {
        runTask?.cancel()
        store.reload()
        state.prepare(with: captured, defaultEngine: .deepM5, writing: true)
        state.window = window
        if !state.effectiveInput.isEmpty { startDeep() }
    }

    public func writeFromReading(draft: String, source: String, name: String, field: MiniBoxReplyField? = nil) {
        prepareReading(draft: draft, source: source, name: name, field: field)
        show(at: NSEvent.mouseLocation)
    }

    /// A reply the reader already decided: it goes to the field as it is, with no other round of the model. Without a field it is copied.
    public func useReply(_ text: String, name: String, field: MiniBoxReplyField?) {
        prepareReply(text, name: name, field: field)
        Task {
            await placeReply(text, opens: false)
            // The page has closed and no panel opens, so something has to say where the words are.
            guard case .placed(let pid) = state.delivery, let field else {
                ToastHUD.shared.show(title: L("Resposta copiada. Cole com ⌘V."), symbolName: "doc.on.clipboard", duration: 4)
                return
            }
            ToastHUD.shared.show(title: L("Resposta no \(field.shortName). Confira e envie."), symbolName: "text.cursor", duration: 5, actionTitle: L("Desfazer")) {
                Task { await MiniBoxTextBridge.undoInPreviousApp(targetPID: pid) }
            }
        }
    }

    func prepareReply(_ text: String, name: String, field: (any RefineReplyField)?) {
        runTask?.cancel()
        store.reload()
        state.prepare(with: MiniBoxCapturedSelection(text: text, source: .empty, sourceAppName: field?.appName ?? name, sourceAppPID: field?.pid, canPasteBack: field != nil),
                      defaultEngine: .deepM5, writing: true)
        state.showsDeep = false
        state.replyField = field
        state.outputText = text
    }

    func prepareReading(draft: String, source: String, name: String, field: (any RefineReplyField)?) {
        runTask?.cancel()
        store.reload()
        let selection = MiniBoxCapturedSelection(text: draft, source: .empty, sourceAppName: field?.appName ?? name,
                                                 sourceAppPID: field?.pid, canPasteBack: field != nil)
        state.prepare(with: selection, defaultEngine: .deepM5, writing: true)
        state.replyField = field
        startDeep(seen: MiniBoxCapturedScreenContext(text: source, sourceAppName: name, windowTitle: name))
    }

    func writeAction(_ action: VetoWriteEvent, choices: [MiniBoxPlaceFinder.Project]) {
        switch action {
        case .close: dismiss()
        case .stop:
            state.deep?.stop()
            deepRuns.removeAll { $0.status == .stopped }
            dismiss()
        case .deliver: pasteAndClose()
        case .copy: copyAndClose()
        case .undo: undoDelivery()
        case .contextual, .retry: startDeep(in: state.deep?.chosenAgain)
        case .light:
            state.deep?.stop()
            deepRuns.removeAll { $0.status == .stopped }
            if let template = store.template(forSlot: 5) { triggerTemplate(template) }
        case .format(let id):
            guard let format = store.templates.first(where: { $0.id == id }) else { return }
            if state.showsDeep {
                state.activeTemplate = format
                startDeep(in: state.deep?.chosenAgain)
            } else { triggerTemplate(format) }
        case .project(let id):
            guard let project = choices.first(where: { $0.folder.path == id }) else { return }
            startDeep(in: project)
        case .draft(let text):
            state.inputText = text
            startDeep()
        case .complete(let question, let answer):
            state.inputText += "\n\(question): \(answer)"
            startDeep(in: state.deep?.chosenAgain)
        case .backToPlan:
            dismiss()
            state.backToPlan?()
        }
    }

    public func present(
        captured: MiniBoxCapturedSelection,
        startDictating: Bool = false,
        anchorPointer: CGPoint? = nil
    ) {
        let pointer = anchorPointer ?? NSEvent.mouseLocation
        runTask?.cancel()
        store.reload()
        state.prepare(with: captured, defaultEngine: store.globalEngineOverride)
        if startDictating {
            state.isEditingInput = true
        }
        show(at: pointer)
        if startDictating {
            state.toggleDictation()
        }
    }

    /// A refined text from the history, with the text it came from.
    public func reopen(_ item: RefineHistoryItem) {
        present(captured: MiniBoxCapturedSelection(text: item.originalText, source: .clipboard, sourceAppName: item.sourceAppName))
        state.activeAdHocInstruction = item.templateName
        state.outputText = item.refinedText
        state.lastEngineLabel = item.engineLabel
        state.lastElapsedMs = item.elapsedMs
        state.stage = .result
    }

    /// "Buscar em tudo" and the history find what was refined.
    public func registerSearch() {
        MiniBoxCommandSearch.shared.registerProvider(id: "refine") { [weak self] query in
            guard let self else { return [] }
            if query.isEmpty { store.reload() }
            let draft = query.split(separator: " ").count < 2 ? [] : [MiniBoxSearchResult(
                id: "refine.write", title: L("Escrever com o Refinar: “\(query.count > 56 ? query.prefix(54) + "…" : query[...])”"), subtitle: L("Você escolhe o formato"),
                category: .action, symbolName: "square.and.pencil", badge: L("Refinar"), score: 15
            ) { [weak self] in self?.present(captured: MiniBoxCapturedSelection(text: query, source: .clipboard, sourceAppName: "Busca")) }]
            return draft + store.history.compactMap { item in
                let lines = MiniBoxPlainText.text(item.refinedText).split(whereSeparator: \.isNewline).map(String.init), text = lines.joined(separator: " · ")
                return MiniBoxCommandSearch.matchScore(query: query, title: String(text.prefix(140)), subtitle: "\(item.templateName) \(item.sourceAppName)", extra: "\(text) \(item.originalText)").map { score in
                    MiniBoxSearchResult(
                        id: "refine.\(item.id)", title: String(text.prefix(140)), subtitle: "\(item.templateName) · \(item.sourceAppName)", category: .refine,
                        symbolName: item.templateSymbol, score: score, date: item.createdAt,
                        preview: { MiniBoxSearchPreview(lead: item.templateName, points: Array(lines.prefix(12)), origin: "\(item.sourceAppName) · \(MiniBoxMoment.group(item.createdAt)), \(MiniBoxMoment.label(item.createdAt))") },
                        remove: { [weak self] in self?.store.removeHistory(item.id) }
                    ) { [weak self] in self?.reopen(item) }
                }
            }
        }
    }

    /// The same draft, or nothing new selected, while a version with context is at work or was not seen.
    func returns(to captured: MiniBoxCapturedSelection) -> Bool {
        guard let deep = state.deep, deep.status == .working || deep.status == .ready && !deep.isSeen else { return false }
        let text = captured.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return captured.source != .selection || text.isEmpty || text == deep.draft
    }

    private func show(at pointer: CGPoint) {
        guard presentsPanel else { return }
        if state.delivery == nil, state.deep?.status == .ready { state.showsDeep = true; state.deep?.isSeen = true }
        ensurePanel(at: pointer)
        if let panel, panel.isVisible && !panel.isOnActiveSpace {
            panel.orderOut(nil)
        }
        isPlaced = false
        positionPanel(at: pointer)
        installMonitors()

        guard let panel else { return }
        // Non-activating current-Space panel: enters active Space at the cursor, then pins to this Space so drags stay put.
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.level = .floating
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak panel] in
            guard let panel, panel.isVisible else { return }
            panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        }
        focusRequestToken += 1
    }

    public func dismiss() {
        runTask?.cancel()
        state.stopDictationIfNeeded()
        state.replyField?.release()
        state.replyField = nil
        removeMonitors()
        panel?.orderOut(nil)
    }

    public func triggerTemplate(_ template: RefineTemplate, turbo: Bool = false) {
        state.stopDictationIfNeeded()
        let text = state.effectiveInput
        guard !text.isEmpty else {
            state.errorText = L("Selecione, copie ou dite um texto primeiro.")
            state.isEditingInput = true
            return
        }

        if turbo {
            runTurbo(input: text, template: template)
            return
        }

        keepFirstDeep(of: text)
        state.activeTemplate = template
        state.activeAdHocInstruction = nil
        state.showOriginal = false
        state.adjustmentText = ""
        state.errorText = nil
        state.outputText = ""
        state.showsDeep = false
        state.stage = .result
        if isVisible { positionPanel(at: NSEvent.mouseLocation) }
        executeRun(input: text, template: template, adHoc: nil, previousOutput: nil, followUp: nil)
    }

    public func triggerAdHoc(_ instruction: String) {
        state.stopDictationIfNeeded()
        let clean = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let text = state.effectiveInput
        guard !text.isEmpty else {
            state.errorText = L("Selecione, copie ou dite um texto primeiro.")
            state.isEditingInput = true
            return
        }

        keepFirstDeep(of: text)
        state.activeTemplate = nil
        state.activeAdHocInstruction = clean
        state.showOriginal = false
        state.adjustmentText = ""
        state.errorText = nil
        state.outputText = ""
        state.showsDeep = false
        state.stage = .result
        if isVisible { positionPanel(at: NSEvent.mouseLocation) }
        executeRun(input: text, template: nil, adHoc: clean, previousOutput: nil, followUp: nil)
    }

    public func regenerate() {
        guard !state.isRunning else { return }
        let text = state.effectiveInput
        guard !text.isEmpty else { return }
        state.showOriginal = false
        state.errorText = nil
        state.outputText = ""
        executeRun(
            input: text,
            template: state.activeTemplate,
            adHoc: state.activeAdHocInstruction,
            previousOutput: nil,
            followUp: nil
        )
    }

    public func applyFollowUpAdjustment() {
        let adjustment = state.adjustmentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !adjustment.isEmpty, !state.isRunning else { return }
        let prev = state.outputText
        let original = state.effectiveInput
        guard !original.isEmpty else { return }

        state.adjustmentText = ""
        state.showOriginal = false
        state.errorText = nil
        executeRun(
            input: original,
            template: state.activeTemplate,
            adHoc: state.activeAdHocInstruction,
            previousOutput: prev,
            followUp: adjustment
        )
    }

    // MARK: - With context

    /// The version with context of the text that is in the panel now, at work or ready.
    var deepOfThisDraft: RefineDeepRun? {
        state.deep.flatMap { $0.draft == state.effectiveInput && [.working, .ready].contains($0.status) ? $0 : nil }
    }

    /// From the first screen, with no format chosen. What was typed in the field says the style.
    public func openDeep() {
        state.stopDictationIfNeeded()
        guard !state.effectiveInput.isEmpty else {
            state.errorText = L("Selecione, copie ou dite um texto primeiro.")
            state.isEditingInput = true
            return
        }
        state.errorText = nil
        state.stage = .result
        if isVisible { state.writing = true; positionPanel(at: NSEvent.mouseLocation) }
        if deepOfThisDraft != nil { return showTab(deep: true) }
        startDeep()
    }

    /// A format chosen after "Com contexto" adds the light version beside it. A second format is another text.
    private func keepFirstDeep(of text: String) {
        if state.hasLight || state.deep?.draft != text { state.deep = nil }
    }

    /// Starts the version with context. The light one stays as it is, in its own tab.
    public func startDeep(in project: MiniBoxPlaceFinder.Project? = nil, seen: MiniBoxCapturedScreenContext? = nil) {
        if let seen { state.seen = seen }
        let context = state.seen
        state.writePage = .base
        let draft = state.effectiveInput
        guard !draft.isEmpty else { return }
        state.deep?.stop()
        let run = RefineDeepRun(draft: draft), window = state.window, title = state.activeActionTitle, symbol = state.activeActionSymbol
        let source = state.captured.sourceAppName, typed = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
        state.deep = run
        state.showsDeep = true
        deepRuns.removeAll { $0.status == .stopped }
        deepRuns.append(run)
        run.start(window: window, chosen: project, style: state.activeTemplate.map { "\($0.name): \($0.tagline)" } ?? state.activeAdHocInstruction ?? (typed.isEmpty ? nil : typed),
                  engine: state.engineOverride, make: makeDeep, photo: {
            if let context { return context }
            // Only the window of the shortcut: another one that is now in front is not the place of the text.
            guard let window, await MiniBoxTextBridge.resolveExternalApplication()?.processIdentifier == window.pid else { return nil }
            return await MiniBoxTextBridge.captureFrontmostExternalWindow()
        }) { [weak self] run in
            guard let self else { return }
            self.deepRuns.removeAll { $0 === run }
            if run.status == .ready {
                self.store.recordHistory(RefineHistoryItem(templateName: title + L(" com contexto"), templateSymbol: symbol, sourceAppName: source.isEmpty ? "Clipboard" : source,
                                                           originalText: run.draft, refinedText: run.text, engineLabel: run.engineLabel, elapsedMs: run.elapsedMs))
            }
            let isHere = self.isVisible && self.state.deep === run
            if isHere, self.state.showsDeep { run.isSeen = true }
            if !isHere && self.presentsPanel { self.tell(run) }
        }
    }

    /// The panel is closed, so a small notice says that it ended.
    private func tell(_ run: RefineDeepRun) {
        let isOpen = state.deep === run
        switch run.status {
        case .ready:
            ToastHUD.shared.show(title: L("Texto com contexto pronto"), subtitle: isOpen ? L("⌥⇧R mostra. Nada mudou no seu texto.") : L("Está no histórico do Refinar."),
                                 symbolName: "checkmark.circle.fill", accent: MiniBoxTheme.Calm.accentInk.color)
        case .failed(let problem):
            ToastHUD.shared.show(title: L("Não consegui refinar com contexto"), subtitle: problem, symbolName: "exclamationmark.triangle.fill", accent: MiniBoxTheme.Calm.warning.color)
        case .working, .stopped: break
        }
    }

    public func showTab(deep: Bool) {
        guard deep else { state.showsDeep = false; return }
        guard let run = state.deep else { return startDeep() }
        state.showsDeep = true
        if run.status == .ready { run.isSeen = true }
    }

    public var canOpenChat: Bool { MiniBoxHandoff.shared.onOpenQuickChatWithContext != nil }

    public func deliverPrimary() {
        let output = state.shownOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty else { return }
        if state.prefersPastePrimary {
            pasteAndClose(output)
        } else {
            copyAndClose(output)
        }
    }

    public func copyAndClose(_ text: String? = nil) {
        let content = (text ?? state.shownOutput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        MiniBoxTextBridge.copyToClipboard(content)
        dismiss()
        ToastHUD.shared.show(
            title: L("Copiado para o clipboard"),
            subtitle: L("Aperte ⌘V onde quiser colar"),
            symbolName: "doc.on.doc.fill",
            accent: MiniBoxTheme.signalGreen
        )
    }

    public func pasteAndClose(_ text: String? = nil) {
        let content = (text ?? state.shownOutput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        let targetPID = state.captured.sourceAppPID
        if state.seen != nil {
            Task { await placeReply(content) }
            return
        }
        let original = state.captured.text, wasLong = state.showsDeep || state.writing
        Task { @MainActor in
            // After a minute the person may have selected other words: those must not be lost.
            if wasLong {
                let now = await MiniBoxTextBridge.captureSelectionOnly()
                guard Self.isSameSelection(now, as: original, pid: targetPID) else {
                    MiniBoxTextBridge.copyToClipboard(content)
                    self.state.delivery = .copied
                    return
                }
            }
            let pasted = await MiniBoxTextBridge.pasteIntoPreviousApp(content, targetPID: targetPID) { [weak self] in
                self?.dismiss()
            }
            guard self.state.captured.sourceAppPID == targetPID, self.state.captured.text == original else { return }
            self.state.delivery = pasted ? targetPID.map(RefinePanelState.Delivery.placed) : .copied
            self.show(at: NSEvent.mouseLocation)
        }
    }

    func placeReply(_ content: String, opens: Bool = true, copy: (String) -> Void = { MiniBoxTextBridge.copyToClipboard($0) }) async {
        guard let field = state.replyField, field.pid == state.captured.sourceAppPID, field.isAvailable else {
            copy(content)
            state.delivery = .copied
            return
        }
        state.previousText = field.previousText
        let placed = await field.write(content) { self.panel?.orderOut(nil) }
        guard field === state.replyField else { return }
        state.delivery = placed ? .placed(field.pid) : .copied
        if opens { show(at: NSEvent.mouseLocation) }
    }

    @discardableResult
    func undoDelivery(using undo: @escaping @MainActor (pid_t) async -> Bool = MiniBoxTextBridge.undoInPreviousApp) -> Task<Void, Never>? {
        guard case .placed(let pid) = state.delivery else { return nil }
        state.delivery = nil
        dismiss()
        return Task {
            if !(await undo(pid)) {
                ToastHUD.shared.show(title: L("Não consegui desfazer. Use ⌘Z no campo original."), symbolName: "arrow.uturn.backward")
            }
        }
    }


    nonisolated static func isSameSelection(_ now: MiniBoxCapturedSelection?, as original: String, pid: pid_t?) -> Bool {
        now?.sourceAppPID == pid && now?.text.trimmingCharacters(in: .whitespacesAndNewlines) == original.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func openInChat() {
        let output = state.shownOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty else { return }
        let title = state.activeActionTitle
        dismiss()
        _ = MiniBoxHandoff.shared.openQuickChatWithContext(prompt: output, title: title)
    }

    // MARK: - Execution

    private func executeRun(
        input: String,
        template: RefineTemplate?,
        adHoc: String?,
        previousOutput: String?,
        followUp: String?
    ) {
        runTask?.cancel()
        state.isRunning = true
        let enginePref = state.engineOverride ?? template?.enginePreference ?? .auto
        state.statusText = L("Refinando (\(enginePref.shortLabel))…")

        let currentState = state
        let currentStore = store
        let sourceAppName = state.captured.sourceAppName

        runTask = Task { @MainActor in
            do {
                let result = try await RefineEngine.run(
                    input: input,
                    template: template,
                    adHocInstruction: adHoc,
                    previousOutput: previousOutput,
                    followUpAdjustment: followUp,
                    engineOverride: currentState.engineOverride,
                    onStatus: { status in
                        Task { @MainActor in
                            if currentState.isRunning { currentState.statusText = status }
                        }
                    },
                    onPartial: { partial in
                        Task { @MainActor in
                            if currentState.isRunning { currentState.outputText = partial }
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                currentState.outputText = result.text
                currentState.lastEngineLabel = result.engineLabel
                currentState.lastElapsedMs = result.elapsedMs
                currentState.statusText = ""
                currentState.isRunning = false

                currentStore.recordHistory(RefineHistoryItem(
                    templateName: currentState.activeActionTitle,
                    templateSymbol: currentState.activeActionSymbol,
                    sourceAppName: sourceAppName.isEmpty ? "Clipboard" : sourceAppName,
                    originalText: input,
                    refinedText: result.text,
                    engineLabel: result.engineLabel,
                    elapsedMs: result.elapsedMs
                ))
            } catch {
                guard !Task.isCancelled else { return }
                currentState.isRunning = false
                currentState.statusText = ""
                currentState.errorText = error.localizedDescription
            }
        }
    }

    private func runTurbo(input: String, template: RefineTemplate) {
        let targetPID = state.captured.sourceAppPID
        let targetName = state.captured.sourceAppName
        let shouldPaste = template.defaultDelivery == .replaceOrCopy && state.captured.canPasteBack
        let engineOverride = state.engineOverride
        let currentStore = store

        dismiss()
        ToastHUD.shared.show(
            title: L("Refinando · \(template.name)…"),
            subtitle: L("Modo Turbo em andamento"),
            symbolName: template.symbolName,
            accent: MiniBoxTheme.Focus.ring
        )

        runTask = Task { @MainActor in
            do {
                let result = try await RefineEngine.run(
                    input: input,
                    template: template,
                    engineOverride: engineOverride
                )
                guard !Task.isCancelled else { return }
                currentStore.recordHistory(RefineHistoryItem(
                    templateName: template.name,
                    templateSymbol: template.symbolName,
                    sourceAppName: targetName.isEmpty ? "Clipboard" : targetName,
                    originalText: input,
                    refinedText: result.text,
                    engineLabel: result.engineLabel,
                    elapsedMs: result.elapsedMs
                ))
                if shouldPaste {
                    let pasted = await MiniBoxTextBridge.pasteIntoPreviousApp(result.text, targetPID: targetPID) {}
                    ToastHUD.shared.show(
                        title: pasted ? L("\(template.name) colado") : L("\(template.name) copiado"),
                        subtitle: pasted ? L("⌘Z desfaz · \(result.engineLabel)") : L("Aperte ⌘V para colar · \(result.engineLabel)"),
                        symbolName: "checkmark.circle.fill",
                        accent: MiniBoxTheme.signalGreen
                    )
                } else {
                    MiniBoxTextBridge.copyToClipboard(result.text)
                    ToastHUD.shared.show(
                        title: L("\(template.name) copiado"),
                        subtitle: L("Aperte ⌘V para colar · \(result.engineLabel)"),
                        symbolName: "doc.on.doc.fill",
                        accent: MiniBoxTheme.signalGreen
                    )
                }
            } catch {
                guard !Task.isCancelled else { return }
                ToastHUD.shared.show(
                    title: L("Não consegui refinar"),
                    subtitle: error.localizedDescription,
                    symbolName: "exclamationmark.triangle.fill",
                    accent: MiniBoxTheme.signalAmber
                )
            }
        }
    }

    // MARK: - Floating Panel Lifecycle

    private func ensurePanel(at pointer: CGPoint) {
        guard panel == nil else { return }
        let screens = NSScreen.screens.map { ($0.frame, $0.visibleFrame) }
        let initialFrame = Self.cursorRelativeFrame(
            size: Self.defaultPanelSize,
            pointer: pointer,
            screens: screens
        )?.frame ?? MiniBoxWindowPlacement.fitOnScreens(
            CGRect(origin: .zero, size: Self.defaultPanelSize),
            minimum: Self.minimumPanelSize,
            margin: Self.screenMargin
        )
        let window = RefineFloatingPanel(contentRect: initialFrame)
        MiniBoxWindowShellHost.prepare(window, followSystemAppearance: true)
        let rootView = RefinePanelView(controller: self, store: store, state: state)
            .miniBoxDisplay()
        let host = NSHostingView(rootView: rootView)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        window.contentView = host
        MiniBoxWindowDragInstaller.install(on: window, policy: MiniBoxWindowDragPolicy(onEnd: { [weak self] _ in self?.isPlaced = true }))
        self.panel = window
    }

    /// The person moved it. From then on it only changes its size, and stays where it is.
    private var isPlaced = false

    private func positionPanel(at pointer: CGPoint) {
        guard let panel else { return }
        let screens = NSScreen.screens.map { ($0.frame, $0.visibleFrame) }
        var size = panel.frame.size.width >= Self.minimumPanelSize.width ? panel.frame.size : Self.defaultPanelSize
        if state.stage == .result, let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) {
            let form: VetoSheetForm = state.writing || state.showsDeep ? .meia : .pequena
            size = form.size(on: screen.visibleFrame.size, text: MiniBoxDisplayScale.shared.metrics.text)
        }
        if isPlaced {
            let old = panel.frame
            let frame = CGRect(x: old.minX, y: old.maxY - size.height, width: size.width, height: size.height)
            panel.setFrame(VetoPlace.reachable(frame, on: screens.map(\.1)), display: true)
            return
        }
        if let target = Self.cursorRelativeFrame(size: size, pointer: pointer, screens: screens) {
            panel.setFrame(target.frame, display: true)
            return
        }
        let fallbackScreen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let fallback = CGRect(
            x: (pointer.x - size.width / 2).rounded(),
            y: (pointer.y + Self.cursorTopOffset - size.height).rounded(),
            width: size.width,
            height: size.height
        )
        panel.setFrame(
            MiniBoxWindowPlacement.clamp(fallback, into: fallbackScreen, minimum: Self.minimumPanelSize, margin: Self.screenMargin),
            display: true
        )
    }

    private func installMonitors() {
        removeMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            return self.handleKeyDown(event) ? nil : event
        }
    }

    private func removeMonitors() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

        if state.delivery != nil {
            if flags == .command, event.charactersIgnoringModifiers == "z" { undoDelivery(); return true }
            if flags.isEmpty, [36, 53, 76].contains(event.keyCode) { dismiss(); return true }
            return false
        }

        if state.stage == .result, state.writing || state.showsDeep {
            if event.keyCode == UInt16(kVK_Escape) {
                if state.writePage == .base { dismiss() } else { state.writePage = .base }
                return true
            }
            if flags == .command, event.charactersIgnoringModifiers == "c",
               !(panel?.firstResponder is NSTextView), !state.shownOutput.isEmpty {
                copyAndClose()
                return true
            }
            return false
        }

        // Esc closes panel (or exits sub-view back to picker first)
        if event.keyCode == UInt16(kVK_Escape) {
            switch state.stage {
            case .pick:
                dismiss()
            case .result where state.deep?.status == .working:
                // It goes on, and a notice says when it ends.
                dismiss()
            case .result:
                if state.isRunning {
                    runTask?.cancel()
                    state.isRunning = false
                }
                state.stage = .pick
            case .history, .editor:
                state.stage = .pick
            }
            return true
        }

        // ⌘D toggles voice dictation in Step 1
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "d", state.stage == .pick {
            state.toggleDictation()
            return true
        }

        // Result stage shortcuts: Return delivers primary, ⌘C copies when not typing in adjustment field
        if state.stage == .result, !state.shownOutput.isEmpty, state.showsDeep || !state.isRunning {
            let isTypingAdjustment = (panel?.firstResponder is NSTextView) && !state.adjustmentText.isEmpty
            if !isTypingAdjustment, flags.isEmpty, event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter) {
                deliverPrimary()
                return true
            }
            if !isTypingAdjustment, flags == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
                copyAndClose()
                return true
            }
        }

        // Pick stage: 1–6 triggers fixed slot, Shift+1–6 triggers Turbo, when search query is empty & not editing input
        if state.stage == .pick, !state.isEditingInput, state.query.isEmpty {
            let digitMap: [UInt16: Int] = [
                UInt16(kVK_ANSI_1): 1,
                UInt16(kVK_ANSI_2): 2,
                UInt16(kVK_ANSI_3): 3,
                UInt16(kVK_ANSI_4): 4,
                UInt16(kVK_ANSI_5): 5,
                UInt16(kVK_ANSI_6): 6,
            ]
            if event.keyCode == UInt16(kVK_ANSI_0), flags.isEmpty {
                openDeep()
                return true
            }
            if let slot = digitMap[event.keyCode], let template = store.template(forSlot: slot) {
                if flags.isEmpty {
                    triggerTemplate(template, turbo: false)
                    return true
                }
                if flags == .shift {
                    triggerTemplate(template, turbo: true)
                    return true
                }
            }
        }

        return false
    }
}

/// Borderless translucent floating panel for Veto Refinar.
@MainActor
private final class RefineFloatingPanel: NSPanel {
    init(contentRect: CGRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        MiniBoxWindowPlacement.constrain(frameRect, in: self) { super.constrainFrameRect(frameRect, to: screen) }
    }
}
