import AppKit
import MiniBoxCore
import MiniBoxPresentation
import SwiftUI
import UniformTypeIdentifiers

/// One conversation and the list beside it, in the Veto window.
/// The tools live inside the composer's bottom bar as quiet ghost icons.
struct ChatView: View {
    enum Panel: String, Identifiable {
        case shortcuts, instructions, memory, context, folder
        var id: String { rawValue }
    }

    @Environment(\.miniboxScale) var metrics
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    /// True inside the main window's glass shell: the composer becomes one translucent glass capsule.
    @Environment(\.miniboxIsGlassShell) var isGlassShell
    let chat: ChatCoordinator
    @Bindable var window: ChatWindowState

    var calm = false
    var vetoSettings: (() -> Void)? = nil

    @AppStorage(PrismReadingMode.defaultsKey) var readingModeRaw: String = PrismReadingMode.relief.rawValue
    @State var isDropTargeted = false
    @FocusState var isSearchFocused: Bool
    @FocusState var isCommandFocused: Bool
    @State var panel: Panel?
    @State var slashIndex = 0
    @State var slashDismissed = false
    @State var hoveredTurnID: UUID?
    @State var visualLensHistories: [UUID: VisualSceneReframeHistory] = [:]
    @State var voiceController = MiniBoxVoiceDictationController()
    @State var voiceBaseCommandText: String = ""
    @State private var width: CGFloat = 900
    /// True while the picture of the conversation is open large on the stage.
    /// False until the first layout, so a window never opens in the middle of an animation.
    @State private var isSettled = false
    let splash = MiniBoxSplashTierState.shared

    var readingMode: PrismReadingMode { PrismReadingMode(rawValue: readingModeRaw) ?? .relief }
    var session: PrismCardSession { window.session }
    var sessionStore: PrismSessionStore { PrismSessionStore.shared }
    var isAssistant: Bool { session.contextReference?.kind == .assistant }
    var isEmptyQuickChat: Bool { session.turns.isEmpty && !session.hasSource }
    /// One reading column at every width: a question and its answer stack, never side by side.
    var readingWidth: CGFloat { calm ? 700 * metrics.text : ChatStyle.Thread.readingWidth(text: metrics.text) }
    /// The page under the conversation, the source card and the composer share this width, so their edges line up.
    var pageWidth: CGFloat { readingWidth + 2 * metrics.space(ChatStyle.Thread.pageInset) }

    var listWidth: CGFloat { (150 + 96 * metrics.text).rounded() }
    private var needsArtifactSpace: Bool { session.studioID != nil }
    private var fitsList: Bool { width - listWidth >= (needsArtifactSpace ? 760 : 300 + 120 * metrics.text) }
    /// The Estúdio takes the whole page, so the list steps aside while it is open.
    var showsInlineList: Bool { !calm && window.showsList && fitsList && !isStudioFullBleed }

    func sourceButton(@ViewBuilder _ label: () -> some View) -> some View {
        Button {
            // The original opens and closes with a short settle, never a jump of the conversation under it.
            withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) { session.showSourcePreview.toggle() }
        } label: {
            HStack(spacing: metrics.space(5)) {
                label().lineLimit(1)
                Image(systemName: session.showSourcePreview ? "chevron.up" : "chevron.down").imageScale(.small)
            }.foregroundStyle(MiniBoxTheme.Obsidian.ink).contentShape(Rectangle())
        }.buttonStyle(.plain).help(L("Ver o original: ") + sourceLabel)
    }

    // MARK: - Composer Action Groups

    var composerActionGroups: [[ChatActionItem]] {
        let suggested = session.chatMode == .fast ? PrismChatMode.suggestion(for: session.commandText) : nil
        // A private context (a meeting) never searches the web, so its chat does not offer the Web mode.
        let modes = PrismChatMode.available(privateContext: session.isPrivateContext).map { mode in
            ChatActionItem(
                id: "mode." + mode.rawValue,
                symbol: mode.symbolName,
                title: mode.title,
                hint: mode.shortcutHint,
                color: mode.color,
                isOn: session.chatMode == mode,
                isExclusive: true,
                isSuggested: suggested == mode,
                calmWhenOn: mode == .fast
            ) {
                if mode != .visual || !drawNow() { switchChatMode(mode) }
            }
        }
        if isAssistant {
            // It reads the app by itself, so it needs no folder, file or instructions: only what it keeps about the person.
            let count = AssistantMemory.shared.facts.count
            return [modes, [
                ChatActionItem(id: "memory", symbol: "person.text.rectangle", title: L("O que sei sobre você"), hint: count == 0 ? "" : "\(count)",
                               color: PrismChatMode.deep.color, isOn: count > 0) { panel = .memory }
            ]]
        }
        let folder = session.workspaceDisplayName
        let canEdit = session.isFullPowerWorkspaceActive
        let instructions = session.systemContext?.shortLabel.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let notes = session.memory.isEmpty ? "" : "\(session.memory.noteCount)"
        let knowledge = [
            ChatActionItem(
                id: "folder",
                symbol: folder == nil ? "folder" : "folder.fill",
                title: folder ?? L("Pasta"),
                hint: folder == nil ? "⌘O" : canEdit ? L("pode editar") : L("só leitura"),
                color: canEdit ? MiniBoxTheme.signalAmber : PrismChatMode.web.color,
                isOn: folder != nil
            ) { panel = .folder },
            ChatActionItem(
                id: "skills",
                symbol: "square.stack.3d.up",
                title: L("Skills e contexto"),
                hint: "@",
                color: PrismChatMode.visual.color,
                isOn: !MiniBoxContextVault.shared.injection.entries.isEmpty
            ) { panel = .context },
            ChatActionItem(
                id: "memory",
                symbol: "bookmark",
                title: L("Memória"),
                hint: notes,
                color: PrismChatMode.deep.color,
                isOn: !session.memory.isEmpty
            ) { panel = .memory },
            ChatActionItem(
                id: "instructions",
                symbol: "text.badge.star",
                title: instructions.isEmpty ? L("Instruções") : instructions,
                color: PrismChatMode.fast.color,
                isOn: session.systemContext != nil
            ) { panel = .instructions }
        ]
        var sources = [
            ChatActionItem(id: "attach-image", symbol: "photo.badge.plus", title: L("Anexar imagem…"), action: attachImageFromPanel),
            ChatActionItem(id: "paste-image", symbol: "photo.on.rectangle.angled", title: L("Colar imagem"), action: pasteImageFromClipboard),
            ChatActionItem(id: "clipboard", symbol: "doc.on.clipboard", title: L("Usar o texto copiado"), action: useClipboard),
            ChatActionItem(id: "file", symbol: "paperclip", title: L("Abrir arquivo"), action: openDocumentFromCard),
            ChatActionItem(id: "shortcuts", symbol: "keyboard", title: L("Atalhos e tamanho do texto")) { panel = .shortcuts }
        ]
        // A conversation with a picture opens it in the Image Studio.
        if chat.hasImageStudio, session.ingested.hasImage || !session.attachedImages.isEmpty || session.imageStudio != nil {
            sources.insert(.init(id: "image-studio", symbol: "wand.and.stars", title: L("Abrir no Estúdio de Imagem"),
                                 color: prismAccent, isOn: session.isImageStudioVisible) {
                if session.isImageStudioVisible { session.closeImageStudio() } else { session.openImageStudioFromSource() }
            }, at: 0)
        }
        // Capturing from inside Chat routes the captured region straight back into Chat with an automatic summary.
        if MiniBoxHandoff.shared.canCaptureScreen, !session.isEphemeral {
            sources.append(.init(id: "capture", symbol: "camera.viewfinder", title: L("Capturar a tela")) {
                MiniBoxHandoff.shared.requestScreenCaptureToChat()
            })
        }
        // Memory is kept on disk, so an anonymous conversation has none.
        return [modes, session.isEphemeral ? knowledge.filter { $0.id != "memory" } : knowledge, sources]
    }

    @ViewBuilder func panelContent(_ panel: Panel) -> some View {
        switch panel {
        case .shortcuts: PrismShortcutsHelperPopover(window: window)
        case .memory where isAssistant: AssistantMemoryPanel(memory: .shared)
        case .memory: PrismItemMemoryPopover(session: session)
        case .context: MiniBoxContextPanel(inPopover: true)
        case .instructions:
            PrismSystemContextPopover(
                activeContext: session.systemContext,
                recentContexts: sessionStore.recentSystemContexts,
                onSelect: { context in
                    session.applySystemContext(context)
                    self.panel = nil
                },
                onRemoveRecent: { sessionStore.removeRecentSystemContext(id: $0) },
                onOpenFilePicker: {
                    let target = session
                    self.panel = nil
                    presentSystemFilePicker(for: target)
                }
            )
        case .folder:
            PrismWorkspacePopover(session: session) { self.panel = nil }
        }
    }

    func useClipboard() {
        guard let clip = SelectedTextIngestor.captureClipboardText() else {
            ToastHUD.shared.show(title: L("Nada copiado"), subtitle: L("Copie um texto, link do YouTube ou link do Slack antes"),
                                 symbolName: "doc.on.clipboard", accent: MiniBoxTheme.signalAmber)
            return
        }
        if PrismYouTubeTranscriptFetcher.extractVideoID(from: clip.text) != nil
            || !MiniBoxSlackLink.extractAll(from: clip.text).links.isEmpty {
            loadDroppedTextOrYouTube(clip.text)
        } else {
            load(clip, into: session)
        }
    }

    /// New content opens its own conversation. An anonymous one keeps it inside, so nothing is saved.
    func open(_ ingested: IngestedText, from origin: PrismCardSession) {
        if origin.isEphemeral { load(ingested, into: origin) } else { chat.show(chat.conversation(about: ingested), in: window) }
    }

    func load(_ ingested: IngestedText, into target: PrismCardSession) {
        target.updateIngestedSource(ingested)
        target.showSourcePreview = true
        scheduleCommandFocus()
    }

    // MARK: - Layout

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                content
                    .disabled(window.showModelSwitcherPopover)
                    .allowsHitTesting(!window.showModelSwitcherPopover)
                    .accessibilityHidden(window.showModelSwitcherPopover)
                if window.showModelSwitcherPopover { modelSwitcher(in: proxy.size) }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            isSettled = true
        }
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: window.showModelSwitcherPopover)
        .environment(\.prismAsk) { question in askChat(question) }
        .background { keys }
        .background { ChatKeyMonitor(onWindow: { window.host = $0 }, onKey: handleKey) }
        .onChange(of: session.turns.count) { _, _ in
            let validIDs = Set(session.turns.map(\.id))
            visualLensHistories = visualLensHistories.filter { validIDs.contains($0.key) }
        }
        .preferredColorScheme(vetoSettings == nil ? .dark : nil)
    }

    private func modelSwitcher(in size: CGSize) -> some View {
        ZStack {
            // A click outside closes the switcher. Nothing dims: the conversation stays readable.
            Color.clear.contentShape(Rectangle()).onTapGesture { window.showModelSwitcherPopover = false }
                .accessibilityHidden(true).ignoresSafeArea()
            PrismModelCommandOverlay(window: window)
                .frame(width: max(0, min(metrics.space(540), size.width - 32)), height: max(0, min(metrics.space(560), size.height - 40)))
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
        }
    }

    /// Buttons that exist only for their keyboard shortcut.
    private var keys: some View {
        ZStack {
            Group {
                Button("") { window.showModelSwitcherPopover.toggle() }.keyboardShortcut("m", modifiers: .command)
                Button("", action: newChat).keyboardShortcut("n", modifiers: .command)
                Button("", action: openAnonymous).keyboardShortcut("n", modifiers: [.command, .shift])
                Button("", action: openSearch).keyboardShortcut("f", modifiers: .command)
                if !calm { Button("", action: toggleList).keyboardShortcut("s", modifiers: [.command, .control]) }
                Button("") { panel = panel == .folder ? nil : .folder }.keyboardShortcut("o", modifiers: .command)
            }
            Group {
                Button("") { switchChatMode(.fast) }.keyboardShortcut("1", modifiers: .command)
                if !calm || !session.isPrivateContext { Button("") { switchChatMode(.web) }.keyboardShortcut("2", modifiers: .command) }
                Button("") { if !drawNow() { switchChatMode(.visual) } }.keyboardShortcut("3", modifiers: .command)
                Button("") { switchChatMode(.deep) }.keyboardShortcut("4", modifiers: .command)
                Button("") { step(-1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
                Button("") { step(1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
                if chat.removed != nil, !session.hasDraft {
                    Button("", action: chat.undoDelete).keyboardShortcut("z", modifiers: .command)
                }
            }
        }
        .frame(width: 0, height: 0).opacity(0.001).accessibilityHidden(true)
        .disabled(window.showModelSwitcherPopover)
    }

    // Small parts, because Swift 6.1 (the release compiler) gives up on one long expression.
    private var content: some View {
        contentWithEvents
            .overlay {
                if isDropTargeted && calm {
                    Label(L("Solte o arquivo, texto, link do YouTube ou do Slack"), systemImage: "arrow.down.doc")
                        .font(metrics.font(MiniBoxTheme.Calm.body)).foregroundStyle(MiniBoxTheme.Calm.primary.color)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(MiniBoxTheme.Calm.surface.color)
                        .allowsHitTesting(false)
                } else if isDropTargeted {
                    let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous)
                    VStack(spacing: metrics.space(8)) {
                        Image(systemName: "arrow.down.doc").font(metrics.iconFont(26)).foregroundStyle(prismAccent)
                        Text(L("Solte o arquivo, texto, link do YouTube ou do Slack")).font(metrics.font(.headline)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { MiniBoxGlassBackdrop(.popover, blurs: false).clipShape(shape) }
                    .overlay(shape.strokeBorder(prismAccent.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                    .padding(metrics.space(MiniBoxTheme.Space.s3))
                    .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $isDropTargeted) { providers in
                !window.showModelSwitcherPopover && handleDroppedProviders(providers)
            }
    }

    private var layout: some View {
        VStack(spacing: 0) {
            splashBanner
            HStack(spacing: 0) {
                if showsInlineList {
                    if isGlassShell {
                        VStack(spacing: metrics.space(ChatStyle.Sidebar.margin)) {
                            list
                            conversationTools
                        }
                        .padding(.leading, metrics.space(ChatStyle.Sidebar.margin)).padding(.vertical, metrics.space(ChatStyle.Sidebar.margin))
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    } else {
                        list.transition(.move(edge: .leading).combined(with: .opacity))
                    }
                } else if !calm, !isStudioFullBleed {
                    ChatRail(chat: chat, window: window, onToggleList: toggleList, onNew: newChat, onAnonymous: openAnonymous,
                             onSearch: openSearch)
                        .transition(.opacity)
                }
                if !calm && !isGlassShell && (showsInlineList || !isStudioFullBleed) { Rectangle().fill(ChatStyle.columnLine).frame(width: 1) }
                workspace
            }
            .overlay(alignment: .leading) { drawer }
            .overlayPreferenceValue(ChatSearchAnchorKey.self) { anchor in searchLayer(anchor) }
            .animation(spring, value: showsInlineList)
            .animation(spring, value: window.isDrawerOpen)
            .animation(spring, value: session.isImageStudioVisible)
        }
        .background { background.ignoresSafeArea() }
    }

    /// The Image Studio takes the whole page: no chat rail beside the darkroom.
    var isStudioFullBleed: Bool { session.imageStudio != nil && session.isImageStudioVisible }

    private var spring: Animation? { reduceMotion || !isSettled ? nil : MiniBoxTheme.Motion.settle }

    private var background: some View {
        ZStack {
            // Inside the main window's glass shell the page paints nothing.
            Rectangle().fill(MiniBoxGlassAwareFill(page: calm ? MiniBoxTheme.Calm.canvas.color : ChatStyle.canvas))
            if !calm, session.isEphemeral { PrismChatMode.web.color.opacity(0.035) }
        }
    }

    private func sidebar(floats: Bool = false) -> some View {
        ChatList(chat: chat, window: window, onSearch: openSearch, showsTools: true,
                 onToggleList: toggleList, onNew: newChat, onAnonymous: openAnonymous, floats: floats)
            .frame(width: listWidth)
    }

    private var list: some View { sidebar() }

    /// The list over the conversation in a window too narrow for both: a floating rounded panel, inset from the
    /// edges like the inline column. Nothing dims; a click outside closes it.
    @ViewBuilder private var drawer: some View {
        // The Estúdio fills the page: the list never floats over its picture.
        if !calm, window.isDrawerOpen, !showsInlineList, !isStudioFullBleed {
            let margin = metrics.space(ChatStyle.Sidebar.margin)
            ZStack(alignment: .leading) {
                Color.clear.contentShape(Rectangle()).onTapGesture { window.isDrawerOpen = false }
                    .accessibilityElement().accessibilityLabel(L("Fechar a lista")).accessibilityAddTraits(.isButton)
                    .accessibilityAction { window.isDrawerOpen = false }
                sidebar(floats: true)
                    .shadow(color: .black.opacity(0.45), radius: 22, y: 10)
                    .padding(.leading, margin).padding(.vertical, margin)
            }
            .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
        }
    }

    @ViewBuilder private var workspace: some View {
        if let studio = session.imageStudio, session.isImageStudioVisible {
            imageStudioWorkspace(studio)
        } else {
            chatWorkspace
        }
    }

    /// The Image Studio fills the window; the same conversation slides in as a glass drawer when asked or when HTML comes.
    private func imageStudioWorkspace(_ studio: ChatImageStudioState) -> some View {
        ChatImageStudioView(
            state: studio,
            session: session,
            drawer: AnyView(conversation.background(ChatStyle.canvas.opacity(0.6))),
            onClose: { session.closeImageStudio(); scheduleCommandFocus() },
            onAskChat: { instruction, title in
                studio.revealChat()
                session.askChatAboutStudioImage(instruction: instruction, displayPrompt: title)
            }
        )
        .transition(.opacity)
    }

    /// The conversation, always one column. A diagram, a chart, a page, code or a long answer opens large on a stage
    /// over the Chat; the conversation never splits to make room for it. Esc closes the stage.
    private var chatWorkspace: some View {
        // Visuals open in the viewer (ChatVisualViewer); the stage keeps code, tables and long answers.
        let items = session.studioID == nil ? [] : PrismChatArtifact.extract(session.turns).filter { !$0.isVisual }
        let index = items.firstIndex { $0.id == session.studioID }
        return conversation
            .overlay {
                if let index {
                    ChatStage {
                        ChatArtifactPane(session: session, artifacts: items, index: index, isWide: nil) { id in
                            session.studioID = id
                            if id == nil { scheduleCommandFocus() }
                        }
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985)))
                }
            }
            .animation(spring, value: session.studioID)
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            if !calm, let reference = session.contextReference { ChatContextLine(session: session, reference: reference) }
            else if !calm, session.hasSource { mainSourceLine }
            if session.showSourcePreview, session.hasSource { sourceDrawer }
            contentArea
                // In a conversation about a meeting, "[12:34]" opens the meeting at that moment.
                .environment(\.prismCiteAction, session.contextReference.map { reference in
                    PrismCiteAction { MiniBoxChatSurface.shared.openSource(reference, at: $0) }
                })
                .miniBoxPinch()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) { if !slashMatches.isEmpty { slashMenu.transition(.opacity) } }
                .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: slashMatches.isEmpty)
            if let voice = session.summaryVoice, voice.showsStrip {
                ExplainVoicePanel(voice: voice)
                    .frame(maxWidth: readingWidth)
                    .padding(.horizontal, metrics.space(12))
                    .padding(.vertical, metrics.space(6))
            } else if let url = session.audioFileURL {
                Color.clear.frame(height: 0).task(id: url) {
                    let voice = ExplainCardVoiceController()
                    voice.restore(url, session: session)
                    if voice.showsStrip { session.summaryVoice = voice }
                }
            }
            VStack(spacing: 0) {
                if calm {
                    calmCommandBar(listening: voiceController.state.isListening)
                } else {
                    if session.isEphemeral { ephemeralNote }
                    commandBar
                }
            }
            // The composer's own margins sit outside the page width, so the capsule lines up with the page.
            .frame(maxWidth: pageWidth + 2 * metrics.space(ChatStyle.Thread.pageMargin))
            // An empty conversation is only the field, in the middle of the window.
            if !calm, isEmptyQuickChat { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }

    private var mainSourceLine: some View {
        sourceButton {
            Label(sourceLabel, systemImage: sourceSymbol).font(metrics.font(.callout))
        }
        .padding(.horizontal, metrics.space(12)).frame(height: metrics.controlHeight(30))
        .background(isGlassShell ? MiniBoxTheme.GlassShell.card : MiniBoxTheme.Obsidian.pressed, in: Capsule())
        .overlay(Capsule().strokeBorder(MiniBoxTheme.GlassShell.hairline))
        .padding(.vertical, metrics.space(8))
    }

    private var ephemeralNote: some View {
        let profile = session.resolvedExecutionProfile(for: session.chatMode.routingTier)
        return HStack(spacing: metrics.space(8)) {
            Image(systemName: "theatermasks.fill").foregroundStyle(PrismChatMode.web.color)
            Text(MiniBoxPrivateEndpoint.isPrivate(profile)
                 ? L("Some ao fechar a janela. Nada sai da sua rede.")
                 : L("Some ao fechar a janela. O texto vai para \(profile.badgeLabel)."))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted).lineLimit(2)
            Spacer(minLength: metrics.space(4))
            if !session.turns.isEmpty {
                Button(action: chat.endAnonymous) { Label(L("Encerrar e apagar"), systemImage: "trash") }
                    .buttonStyle(ChatActionButton(role: .destructive))
            }
        }
        .font(metrics.font(.callout)).miniBoxGlassLabel().padding(.horizontal, metrics.space(16)).padding(.bottom, metrics.space(8))
    }

    @ViewBuilder private var activeLayout: some View {
        if vetoSettings != nil && session.studioID == nil && !isStudioFullBleed {
            VetoAskSheet(owner: self, focus: $isCommandFocused, window: window)
                .overlayPreferenceValue(ChatSearchAnchorKey.self) { searchLayer($0) }
        } else { layout }
    }

    private var contentWithEvents: some View {
        activeLayout
            .task(id: session.workspacePath) {
                let projects = PrismWorkspaceStore.shared.savedProjects.map(\.path)
                MiniBoxContextVault.shared.refresh(workspaces: projects + [session.workspacePath].compactMap { $0 })
            }
            .onAppear {
                window.sendDictation = {
                    guard voiceController.state.isListening else { return false }
                    submitCommand()
                    return true
                }
                bindVoiceTranscriptHandler()
                // The request came before this view was on screen (the Chat page was closed).
                if window.pendingVoiceStart {
                    window.pendingVoiceStart = false
                    startVoiceDictation()
                }
                if isEmptyQuickChat { scheduleCommandFocus() }
            }
            .onDisappear {
                window.sendDictation = nil
                if voiceController.state.isListening || voiceController.state == .requestingPermission {
                    voiceController.stopListening(commitFinal: false)
                }
            }
            .onChange(of: session.commandText) { slashIndex = 0; slashDismissed = false }
            .onChange(of: window.commandFocusTrigger) { scheduleCommandFocus() }
            .onChange(of: window.voiceStartTrigger) {
                window.pendingVoiceStart = false
                startVoiceDictation()
            }
            .onChange(of: session.sessionID) {
                window.showModelSwitcherPopover = false
                slashDismissed = false
                slashIndex = 0
                if isEmptyQuickChat { scheduleCommandFocus() }
            }
            .onChange(of: window.query) { window.highlighted = nil }
            .onChange(of: window.showModelSwitcherPopover) { _, open in if !open { scheduleCommandFocus() } }
    }

    // MARK: - Actions

    func newChat() { chat.newChat(in: window) }
    func openAnonymous() { chat.openAnonymous(in: window) }

    private func toggleList() {
        if fitsList { window.showsList.toggle() } else { window.isDrawerOpen.toggle() }
    }

    // MARK: - Search in every conversation

    /// The panel's preferred width. It is capped by `MiniBoxFloatingPanelLayout` to a share of the window.
    var searchWidth: CGFloat { (460 + 120 * metrics.text).rounded() }

    /// Opens the search where it was asked: over the list's field, beside the rail's magnifier, or at the top-left.
    func openSearch() {
        if window.isSearchOpen { window.search.focusTrigger += 1; return }
        window.search.reset()
        withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) { window.isSearchOpen = true }
    }

    /// Closes the search. Unless a result was opened, the writing field gets the keyboard back.
    func closeSearch(restoresFocus: Bool = true) {
        withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.fade) { window.isSearchOpen = false }
        if restoresFocus { scheduleCommandFocus() }
    }

    /// Opens the conversation of a result at the matching turn.
    func openSearchResult(_ target: ChatSearchModel.Target) {
        closeSearch(restoresFocus: false)
        _ = chat.open(target.conversation, in: window)
        window.focusTurn = target.turn.map { ChatTurnFocus(turn: $0) }
        scheduleCommandFocus()
    }

    @ViewBuilder private func searchLayer(_ anchor: ChatSearchAnchor?) -> some View {
        if window.isSearchOpen {
            GeometryReader { proxy in
                let attachment = anchor?.attachment ?? .over
                let inset = metrics.space(ChatSearchPanel.inset)
                let start = anchor.map { attachment == .over ? proxy[$0.bounds].insetBy(dx: -inset, dy: -inset) : proxy[$0.bounds] }
                let frame = MiniBoxFloatingPanelLayout.frame(anchor: start, in: proxy.size, preferredWidth: searchWidth, attachment: attachment)
                ZStack(alignment: .topLeading) {
                    // A click outside closes the panel. Nothing dims: the conversation stays readable.
                    Color.clear.contentShape(Rectangle()).onTapGesture { closeSearch() }
                        .accessibilityHidden(true)
                    ChatSearchPanel(model: window.search, maxHeight: frame.height, onOpen: openSearchResult, onClose: { closeSearch() })
                        .frame(width: frame.width)
                        .fixedSize(horizontal: false, vertical: true)
                        .offset(x: frame.minX, y: frame.minY)
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .topLeading)))
        }
    }

    /// The next or the previous conversation of the list.
    private func step(_ offset: Int) {
        let ids = ChatGroup.make(from: chat, window: window, calm: calm).flatMap(\.rows).map(\.id)
        guard !ids.isEmpty else { return }
        let index = ids.firstIndex(of: session.sessionID).map { $0 + offset } ?? 0
        chat.open(ids[min(max(index, 0), ids.count - 1)], in: window)
    }

    /// Sends a question to the open conversation (a diagram's "Explicar este ponto", the viewer's "Perguntar sobre isto").
    func askChat(_ question: String) {
        session.run(tier: .quickSummary, instruction: question, includeVault: true,
                    executionProfile: session.resolvedExecutionProfile(for: session.chatMode.routingTier))
    }

    func scheduleCommandFocus() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(35))
            guard !window.showModelSwitcherPopover else { return }
            isCommandFocused = true
        }
    }

    /// Draws what is already here: the text in the field, the last answer, or the attached text.
    /// Returns false when there is nothing yet, and then the mode waits for a question.
    func drawNow() -> Bool {
        let draft = session.commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = session.turns.last { !$0.isRunning && $0.error == nil && !$0.markdown.isEmpty }
        guard !session.isRunning, !draft.isEmpty || answer != nil || session.hasSource else { return false }
        session.commandText = ""
        if draft.isEmpty {
            let text = answer.map { $0.deSlopReport?.formattedMarkdown ?? $0.markdown }
            transform(.diagrama, text: text ?? "Use o texto fornecido.")
        } else {
            transform(.diagrama, text: draft, prompt: L("Diagrama: ") + draft)
        }
        return true
    }

    func switchChatMode(_ mode: PrismChatMode) {
        session.setChatMode(mode)
        scheduleCommandFocus()
    }
}
