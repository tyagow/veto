import AppKit
import Carbon.HIToolbox
import MiniBoxCore
import MiniBoxPresentation
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public final class PrismMiniApp: MiniApp {
    public static let clipboardActionID = "prism.clipboard"
    public static let sendToTickerActionID = "prism.send-to-ticker"
    public static let audioBriefActionID = "prism.audiobrief"
    public static let audioToggleActionID = "prism.audiobrief.toggle"
    public static let reopenHistoryActionID = "prism.history"
    public static let toggleVisibilityActionID = "prism.toggle-visibility"
    public static let anonymousActionID = "prism.anonymous"
    public static let diagramActionID = "prism.diagram"
    public static let voiceChatActionID = "prism.voice-chat"
    public static let selectionActionID = "prism.selection"
    public static let presentationActionID = "prism.presentation"
    public static let presentationClipboardActionID = "prism.presentation.clipboard"
    public static let assistantActionID = "prism.assistant"
    public static let slackClipboardActionID = "prism.slack-link"

    /// One family for the direct actions: ⌥⇧ and the first letter, all under the left hand.
    private static func direct(_ key: Int) -> HotkeyDescriptor {
        HotkeyDescriptor(keyCode: UInt32(key), carbonModifiers: UInt32(optionKey | shiftKey))
    }
    /// ⌥⇧S — Open copied Slack link directly inside Veto Chat.
    public static let slackClipboardDefaultHotkey = direct(kVK_ANSI_S)
    /// ⌥⌘E — The Chat of the Veto window, with the conversation that was open there.
    public static let toggleVisibilityHotkey = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_E),
        carbonModifiers: UInt32(optionKey | cmdKey)
    )
    public static let tickerTTLDefaultsKey = "minibox.prism.tickerStreamTTLMinutes"
    public static let defaultTickerTTLMinutes = 45

    public let id = "prism"
    public let name = "Chat"
    public let tagline = "Interactive AI studio: instant summary card, Vision, De-Slop, 30s neural Audio Briefs & per-item memory."
    public let symbolName = "diamond.fill"
    /// Prism's own signature accent (Electric Indigo) — expresses its own identity while converging on MiniBoxContainer.
    public let accentColor = PrismMiniApp.indigoSRGB.color
    /// Electric Indigo (#5C70F5), the Chat module's own accent: the mini-app tile, its search results and the De-Slop
    /// facts card. One value for the four places that wrote it.
    public static let indigoSRGB = MiniBoxTheme.SRGB(r: 0.36, g: 0.44, b: 0.96)
    public let category: MiniAppCategory = .text
    public let defaultHotkey: HotkeyDescriptor? = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_E),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )
    /// ⌘⇧E opens an empty chat. It reads nothing: not the selection, not the clipboard.
    public let supportsStandaloneWindow = false

    public let audioConfig: AudioBriefConfigStore
    public let speechEngine: SpeechEngine

    let chat = ChatCoordinator()
    private let router: ChatRouter
    let explainCard: ExplainSelectionCardController
    let presentation: PresentationLauncher
    /// The host sets this to open its main window on the Chat page.
    public var onOpenMainWindow: (() -> Void)? {
        get { router.onOpenMainWindow }
        set { router.onOpenMainWindow = newValue }
    }
    private var launchToken: UInt64 = 0 { didSet { presentation.stopReading() } }
    private var selectionCapture: Task<Void, Never>?

    public private(set) var lastHandledImage: IngestedText?
    public private(set) var lastHandledImageInstruction: String?

    public convenience init(audioConfig: AudioBriefConfigStore = .shared) {
        self.init(audioConfig: audioConfig, presentation: PresentationLauncher())
    }

    /// An app that has its own stage gives it here: two stages would cover each other.
    package init(audioConfig: AudioBriefConfigStore = .shared, presentation: PresentationLauncher, hasImageStudio: Bool = true) {
        self.audioConfig = audioConfig
        self.presentation = presentation
        chat.hasImageStudio = hasImageStudio
        router = ChatRouter(chat: chat)
        let engine = SpeechEngine.shared
        explainCard = ExplainSelectionCardController(chat: chat, engine: engine, config: audioConfig)
        self.speechEngine = engine
        // Every place that speaks (Radar included) reads with this engine and the voice of Ajustes › Voz.
        MiniBoxVoice.shared.register(PrismSharedVoice(engine: engine, config: audioConfig))

        _ = PrismConfigStore.shared
        _ = PrismSessionStore.shared
        _ = PrismWorkspaceStore.shared

        chat.speak = { [weak self] text, source, sessionID in
            self?.briefText(text, source: source, sessionID: sessionID)
        }
        explainCard.onRead = { [weak self] in self?.presentOnFullScreen(.screen) }
        explainCard.onOpenMainWindow = { [weak self] pointer in
            MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
            self?.onOpenMainWindow?()
        }

        ChatDoor.register { [weak self] in self?.receive($0) }
        presentation.registerSearch()
    }

    public var additionalShortcuts: [MiniAppShortcutAction] {
        [
            MiniAppShortcutAction(id: Self.assistantActionID, title: L("Falar com o assistente"), symbolName: "brain.head.profile",
                                  defaultHotkey: nil) { [weak self] in
                self?.openAssistant()
            },
            MiniAppShortcutAction(
                id: Self.anonymousActionID,
                title: L("Chat anônimo"),
                symbolName: "theatermasks.fill",
                defaultHotkey: Self.direct(kVK_ANSI_A)
            ) { [weak self] in
                self?.openAnonymousChat()
            },
            MiniAppShortcutAction(
                id: Self.diagramActionID,
                title: L("Diagrama da seleção ou clipboard"),
                symbolName: "point.3.connected.trianglepath.dotted",
                defaultHotkey: Self.direct(kVK_ANSI_D)
            ) { [weak self] in
                self?.drawClipboard()
            },
            MiniAppShortcutAction(
                id: Self.voiceChatActionID,
                title: L("Falar sobre seleção ou tela"),
                symbolName: "mic.fill",
                defaultHotkey: Self.direct(kVK_ANSI_V)
            ) { [weak self] in
                self?.talkAboutClipboard()
            },
            MiniAppShortcutAction(
                id: Self.selectionActionID,
                title: L("Explicar o texto selecionado"),
                symbolName: "text.viewfinder",
                defaultHotkey: Self.direct(kVK_ANSI_E)
            ) { [weak self] in
                self?.analyzeSelectedText()
            },
            MiniAppShortcutAction(
                id: Self.presentationActionID,
                title: L("Apresentar a minha tela (foto)"),
                symbolName: "rectangle.3.group",
                defaultHotkey: Self.direct(kVK_ANSI_P)
            ) { [weak self] in
                self?.presentOnFullScreen(.screen)
            },
            MiniAppShortcutAction(
                id: Self.presentationClipboardActionID,
                title: L("Apresentar o que copiei"),
                symbolName: "rectangle.on.rectangle",
                defaultHotkey: Self.direct(kVK_ANSI_C)
            ) { [weak self] in
                self?.presentOnFullScreen(.clipboard)
            },
            MiniAppShortcutAction(
                id: Self.slackClipboardActionID,
                title: L("Ler link do Slack no Chat"),
                symbolName: "bubble.left.and.bubble.right",
                defaultHotkey: Self.slackClipboardDefaultHotkey
            ) { [weak self] in
                self?.openSlackLinkFromClipboard()
            },
            MiniAppShortcutAction(
                id: Self.clipboardActionID,
                title: L("Explicar o texto copiado"),
                symbolName: "doc.on.clipboard",
                defaultHotkey: HotkeyDescriptor(
                    keyCode: UInt32(kVK_ANSI_E),
                    carbonModifiers: UInt32(controlKey | shiftKey)
                )
            ) { [weak self] in
                self?.analyzeClipboard()
            },
            MiniAppShortcutAction(
                id: Self.sendToTickerActionID,
                title: L("Mandar a seleção para o Radar"),
                symbolName: "dot.radiowaves.left.and.right",
                defaultHotkey: HotkeyDescriptor(
                    keyCode: UInt32(kVK_ANSI_T),
                    carbonModifiers: UInt32(controlKey | shiftKey)
                )
            ) { [weak self] in
                self?.distillSelectionToTickerStream()
            },
            MiniAppShortcutAction(
                id: Self.audioBriefActionID,
                title: L("Ouvir o texto selecionado"),
                symbolName: "waveform",
                defaultHotkey: HotkeyDescriptor(
                    keyCode: UInt32(kVK_ANSI_L),
                    carbonModifiers: UInt32(optionKey | shiftKey)
                )
            ) { [weak self] in
                self?.briefSelectedText()
            },
            MiniAppShortcutAction(
                id: Self.audioToggleActionID,
                title: L("Pausar ou continuar o áudio"),
                symbolName: "playpause.fill",
                defaultHotkey: nil
            ) { [weak self] in
                self?.toggleAudioPlayback()
            },
            MiniAppShortcutAction(
                id: Self.toggleVisibilityActionID,
                title: L("Abrir o Chat do Veto"),
                symbolName: "bubble.left.and.bubble.right",
                defaultHotkey: Self.toggleVisibilityHotkey
            ) { [weak self] in
                self?.toggleWindowVisibility()
            },
            MiniAppShortcutAction(
                id: Self.reopenHistoryActionID,
                title: L("Reabrir a última conversa"),
                symbolName: "clock.arrow.circlepath",
                defaultHotkey: nil
            ) { [weak self] in
                _ = self?.reopenLastSession()
            }
        ]
    }

    public var menuActions: [MiniAppMenuAction] {
        [
            MiniAppMenuAction(id: id, title: L("Chat vazio"), symbolName: "bubble.left.fill", shortcutHint: "⌘⇧E") { [weak self] in
                self?.openQuickChat()
            },
            MiniAppMenuAction(id: Self.assistantActionID, title: L("Falar com o assistente"), symbolName: "brain.head.profile") { [weak self] in
                self?.openAssistant()
            },
            MiniAppMenuAction(id: Self.anonymousActionID, title: L("Chat anônimo"), symbolName: "theatermasks.fill",
                              shortcutHint: "⌥⇧A") { [weak self] in
                self?.openAnonymousChat()
            },
            MiniAppMenuAction(id: Self.diagramActionID, title: L("Diagrama da seleção ou clipboard"),
                              symbolName: "point.3.connected.trianglepath.dotted", shortcutHint: "⌥⇧D") { [weak self] in
                self?.drawClipboard()
            },
            MiniAppMenuAction(id: Self.voiceChatActionID, title: L("Falar sobre seleção ou tela"), symbolName: "mic.fill",
                              shortcutHint: "⌥⇧V") { [weak self] in
                self?.talkAboutClipboard()
            },
            MiniAppMenuAction(id: Self.selectionActionID, title: L("Explicar o texto selecionado"), symbolName: "text.viewfinder",
                              shortcutHint: "⌥⇧E") { [weak self] in
                self?.analyzeSelectedText()
            },
            MiniAppMenuAction(id: Self.presentationActionID, title: L("Apresentar a minha tela (foto)"), symbolName: "rectangle.3.group",
                              shortcutHint: "⌥⇧P") { [weak self] in
                self?.presentOnFullScreen(.screen)
            },
            MiniAppMenuAction(id: Self.presentationClipboardActionID, title: L("Apresentar o que copiei"), symbolName: "rectangle.on.rectangle",
                              shortcutHint: "⌥⇧C") { [weak self] in
                self?.presentOnFullScreen(.clipboard)
            },
            MiniAppMenuAction(id: Self.slackClipboardActionID, title: L("Ler link do Slack no Chat"), symbolName: "bubble.left.and.bubble.right",
                              shortcutHint: "⌥⇧S") { [weak self] in
                self?.openSlackLinkFromClipboard()
            },
            MiniAppMenuAction(
                id: Self.sendToTickerActionID,
                title: L("Mandar a seleção para o Radar"),
                symbolName: "dot.radiowaves.left.and.right",
                shortcutHint: "⌃⇧T"
            ) { [weak self] in
                self?.distillSelectionToTickerStream()
            },
            MiniAppMenuAction(
                id: Self.audioBriefActionID,
                title: L("Ouvir o texto selecionado"),
                symbolName: "waveform",
                shortcutHint: "⌥⇧L"
            ) { [weak self] in
                self?.briefSelectedText()
            },
            MiniAppMenuAction(
                id: Self.clipboardActionID,
                title: L("Explicar o texto copiado"),
                symbolName: "doc.on.clipboard",
                shortcutHint: "⌃⇧E"
            ) { [weak self] in
                self?.analyzeClipboard()
            },
            MiniAppMenuAction(
                id: Self.toggleVisibilityActionID,
                title: L("Abrir o Chat do Veto"),
                symbolName: "bubble.left.and.bubble.right",
                shortcutHint: "⌥⌘E"
            ) { [weak self] in
                self?.toggleWindowVisibility()
            },
            MiniAppMenuAction(
                id: Self.reopenHistoryActionID,
                title: L("Reabrir a última conversa"),
                symbolName: "clock.arrow.circlepath"
            ) { [weak self] in
                _ = self?.reopenLastSession()
            },
            MiniAppMenuAction(
                id: "prism.open-file",
                title: L("Abrir arquivo ou transcrição…"),
                symbolName: "doc.text.magnifyingglass"
            ) { [weak self] in
                self?.openTranscriptOrFile()
            },
            MiniAppMenuAction(
                id: Self.audioToggleActionID,
                title: L("Pausar ou continuar o áudio"),
                symbolName: "playpause.fill"
            ) { [weak self] in
                self?.toggleAudioPlayback()
            }
        ]
    }

    public func triggerPrimaryAction() {
        let pointer = NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        launchToken &+= 1
        router.newChat(near: pointer)
    }

    // MARK: - Prism Card Actions

    /// Opens the conversation that is never saved. It reads nothing.
    public func openAnonymousChat() {
        let pointer = NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        launchToken &+= 1
        router.openAnonymous(near: pointer)
    }

    public static var hasCopiedText: Bool { SelectedTextIngestor.clipboardHasText }

    /// Draws the selected or copied text at once. With nothing selected/copied, opens Chat in diagram mode.
    public func drawClipboard() {
        let pointer = NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        resolveCapturedContext(prefer: [.selection, .clipboard]) { [weak self] ingested, _ in
            guard let self else { return }
            if let ingested {
                self.withTranscript(ingested) { [weak self] resolved in
                    self?.router.present(ingested: resolved, command: .diagrama, near: pointer)
                }
            } else {
                self.openQuickChat(mode: .visual, near: pointer)
            }
        }
    }

    /// Does one thing with a text the center read from the screen. It stays on the model that read it, never another one.
    public func act(
        on text: String,
        from app: String,
        request: String,
        draws: Bool,
        with profile: PrismProfile,
        imagePNGData: Data? = nil,
        imagePixelSize: CGSize? = nil
    ) {
        let pointer = NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        launchToken &+= 1
        let source = IngestedText(
            text: text,
            sourceAppName: app,
            method: "Tela",
            imagePNGData: imagePNGData,
            imagePixelSize: imagePixelSize
        )
        router.present(ingested: source, request: request, draws: draws, profile: profile, near: pointer)
    }

    /// Opens the chat already listening, with the selected text, visible screen, or clipboard as context.
    /// A second press sends what was dictated right away.
    public func talkAboutClipboard() {
        if router.sendDictation() { return }
        let pointer = NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        resolveCapturedContext(prefer: [.selection, .screen, .clipboard]) { [weak self] ingested, _ in
            guard let self else { return }
            if let ingested {
                if ingested.hasImage && ingested.method == "Tela" {
                    self.router.presentVoice(about: ingested, near: pointer)
                } else {
                    self.withTranscript(ingested) { [weak self] resolved in
                        self?.router.presentVoice(about: resolved, near: pointer)
                    }
                }
            } else {
                self.openQuickChat(startVoiceListening: true, near: pointer)
            }
        }
    }

    /// Opens an empty, auto-focused Prism Quick Chat card (optionally running an initial prompt immediately
    /// and/or attaching a workspace folder with Pi Full Power).
    public func openQuickChat(
        initialPrompt: String? = nil,
        mode: PrismChatMode = .fast,
        displayPrompt: String? = nil,
        workspacePath: String? = nil,
        sessionTitle: String? = nil,
        preferPiFullPower: Bool = false,
        autoRun: Bool = true,
        startVoiceListening: Bool = false,
        near pointer: CGPoint? = nil
    ) {
        let summonPointer = pointer ?? NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(summonPointer)
        let isAutoRunningPrompt = autoRun
            && !(initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let resolvedWorkspace = workspacePath.flatMap { PrismWorkspaceStore.validateDirectory($0) == nil ? nil : $0 }
        // Security (P1): never switch an auto-running prompt to Pi Full Power with shell and file tools.
        let shouldPreferPi = preferPiFullPower
            || (!isAutoRunningPrompt && resolvedWorkspace != nil && PrismWorkspaceStore.shared.autoActivatePiOnFolderAttach)
        router.presentQuickChat(
            prompt: initialPrompt,
            mode: mode,
            displayPrompt: displayPrompt,
            workspacePath: resolvedWorkspace,
            title: sessionTitle,
            preferPiFullPower: shouldPreferPi,
            autoRun: autoRun,
            startVoiceListening: startVoiceListening,
            near: summonPointer
        )
    }

    /// Captures selected text (`⌥⇧E`, falling back to clipboard if nothing is selected or Accessibility is restricted)
    /// and presents the floating Layer 1 Explain card over the active Space without switching desktops.
    public func analyzeSelectedText() {
        let pointer = NSEvent.mouseLocation
        let selectionRect = MiniBoxTextBridge.captureSelectionScreenRect()
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        var capture: MiniBoxCapturedSelection?
        resolveCapturedContext(prefer: [.selection, .clipboard], onCapture: { capture = $0 }) { [weak self] ingested, sourceKind in
            guard let self else { return }
            if let ingested {
                if sourceKind == .clipboard {
                    if !SelectedTextIngestor.isAccessibilityTrusted {
                        ToastHUD.shared.show(
                            title: L("Resumindo do clipboard"),
                            subtitle: L("Ative Acessibilidade para capturar seleções sem copiar"),
                            symbolName: "doc.on.clipboard.fill",
                            accent: MiniBoxTheme.signalAmber,
                            actionTitle: L("Abrir Acessibilidade"),
                            onAction: { Permissions.openAccessibilitySettings() }
                        )
                    } else {
                        ToastHUD.shared.show(
                            title: L("Sem texto selecionado · usando clipboard"),
                            symbolName: "doc.on.clipboard",
                            accent: self.accentColor,
                            duration: 2.0
                        )
                    }
                }
                self.withTranscript(ingested) { [weak self] resolved in
                    guard let self else { return }
                    let session = self.chat.conversation(about: resolved)
                    let badge = Self.explainSourceBadge(for: resolved, sourceKind: sourceKind)
                    self.explainCard.present(
                        session: session,
                        sourceBadge: badge,
                        near: pointer,
                        selectionRect: selectionRect,
                        context: sourceKind == .clipboard ? .clipboard : .selection,
                        capture: capture
                    )
                }
                return
            }

            self.launchToken &+= 1
            self.explainCard.present(
                session: ChatCoordinator.blank(),
                sourceBadge: L("Pergunta rápida"),
                near: pointer,
                selectionRect: nil,
                context: .quick,
                capture: capture
            )
            if !SelectedTextIngestor.isAccessibilityTrusted {
                ToastHUD.shared.show(
                    title: L("Sem acesso ao texto selecionado"),
                    subtitle: L("Ative \(PresentationHost.name) em Ajustes › Privacidade › Acessibilidade"),
                    symbolName: "hand.raised",
                    accent: MiniBoxTheme.signalAmber,
                    actionTitle: L("Abrir Acessibilidade"),
                    onAction: { Permissions.openAccessibilitySettings() }
                )
            } else {
                ToastHUD.shared.show(
                    title: L("Nada selecionado ou copiado"),
                    subtitle: L("Marque ou copie um texto antes de apertar ⌥⇧E"),
                    symbolName: "text.viewfinder",
                    accent: MiniBoxTheme.signalAmber,
                    duration: 2.4
                )
            }
        }
    }

    private static func explainSourceBadge(for ingested: IngestedText, sourceKind: ContextSourceKind?) -> String {
        let app = ingested.sourceAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        if sourceKind == .clipboard, !app.lowercased().contains("clipboard") {
            return app.isEmpty ? "Clipboard" : "\(app) · Clipboard"
        }
        return app.isEmpty ? L("Seleção") : app
    }

    private enum ContextSourceKind {
        case selection
        case screen
        case clipboard
    }

    /// Central unified context resolver shared across `⌥⇧E` (summary), `⌥⇧D` (diagram), `⌥⇧V` (voice), and `⌥⇧L` (Audio Brief).
    /// Cancels any stale capture in progress and ensures `selectionCapture` always clears cleanly.
    private func resolveCapturedContext(
        prefer order: [ContextSourceKind],
        onCapture: (@MainActor (MiniBoxCapturedSelection) -> Void)? = nil,
        then completion: @escaping @MainActor (IngestedText?, ContextSourceKind?) -> Void
    ) {
        selectionCapture?.cancel()
        launchToken &+= 1
        let requestToken = launchToken
        selectionCapture = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.launchToken == requestToken {
                    self.selectionCapture = nil
                }
            }
            for kind in order {
                guard self.launchToken == requestToken, !Task.isCancelled else { return }
                switch kind {
                case .selection:
                    if let onCapture, SelectedTextIngestor.testCaptureSelectedText == nil {
                        // Keep the original PID and editability from the same AX probe, before the panel gets key.
                        let capture = await MiniBoxTextBridge.captureFrontmostSelectionOrClipboard()
                        guard self.launchToken == requestToken, !Task.isCancelled else { return }
                        onCapture(capture)
                        if capture.source == .selection, !capture.isEmpty {
                            completion(IngestedText(text: capture.text, sourceAppName: capture.sourceAppName,
                                                    method: "Accessibility"), .selection)
                            return
                        }
                    } else if let selected = await SelectedTextIngestor.captureSelectedText() {
                        guard self.launchToken == requestToken, !Task.isCancelled else { return }
                        completion(selected, .selection)
                        return
                    }
                case .screen:
                    if let screen = await SelectedTextIngestor.captureVisibleScreenContext() {
                        guard self.launchToken == requestToken, !Task.isCancelled else { return }
                        completion(screen, .screen)
                        return
                    }
                case .clipboard:
                    if let clip = SelectedTextIngestor.captureClipboardTextOrFile() {
                        guard self.launchToken == requestToken, !Task.isCancelled else { return }
                        completion(clip, .clipboard)
                        return
                    }
                }
            }
            guard self.launchToken == requestToken, !Task.isCancelled else { return }
            completion(nil, nil)
        }
    }

    public func analyzeClipboard() {
        let pointer = NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        guard let clip = SelectedTextIngestor.captureClipboardTextOrFile() else {
            ToastHUD.shared.show(
                title: L("Nada para ler no que você copiou"),
                subtitle: L("Copie um texto, um link do YouTube ou um arquivo .srt, .vtt ou .txt, e aperte ⌃⇧E"),
                symbolName: "doc.on.clipboard",
                accent: MiniBoxTheme.signalAmber
            )
            return
        }
        presentSmartIngested(clip, near: pointer)
    }

    /// Reads a Slack permalink from clipboard (falling back to current selection) and opens it formatted in Chat.
    public func openSlackLinkFromClipboard() {
        let pointer = NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        launchToken &+= 1
        let requestToken = launchToken
        Task { @MainActor [weak self] in
            guard let self else { return }
            var rawCandidate: String?
            if SelectedTextIngestor.clipboardHasText {
                let board = NSPasteboard.general
                let clipText = board.string(forType: .string) ?? board.string(forType: .URL)
                if let clipText, !MiniBoxSlackLink.extractAll(from: clipText).links.isEmpty {
                    rawCandidate = clipText
                }
            }
            if rawCandidate == nil,
               let selected = await SelectedTextIngestor.captureSelectedText(),
               !MiniBoxSlackLink.extractAll(from: selected.text).links.isEmpty {
                rawCandidate = selected.text
            }
            guard self.launchToken == requestToken else { return }

            guard let rawCandidate else {
                ToastHUD.shared.show(
                    title: L("Nenhum link do Slack copiado"),
                    subtitle: L("No Slack, clique em ⋯ → Copy link e aperte \(Self.slackClipboardDefaultHotkey.displayString)"),
                    symbolName: "bubble.left.and.bubble.right",
                    accent: MiniBoxTheme.signalAmber
                )
                return
            }

            let extracted = MiniBoxSlackLink.extractAll(from: rawCandidate)
            guard !extracted.links.isEmpty else {
                ToastHUD.shared.show(
                    title: L("Nenhum link do Slack copiado"),
                    subtitle: L("No Slack, clique em ⋯ → Copy link e aperte \(Self.slackClipboardDefaultHotkey.displayString)"),
                    symbolName: "bubble.left.and.bubble.right",
                    accent: MiniBoxTheme.signalAmber
                )
                return
            }

            guard MiniBoxSlackTokenStore.shared.currentToken() != nil else {
                let openSettings: @MainActor () -> Void = {
                    MiniBoxSlackTokenStore.requestOpenSettings()
                }
                ToastHUD.shared.show(
                    title: L("Slack não conectado"),
                    subtitle: L("Adicione sua chave em Ajustes → Chat → Slack"),
                    symbolName: "key.fill",
                    accent: MiniBoxTheme.signalAmber,
                    actionTitle: L("Configurar Slack"),
                    onAction: openSettings
                )
                return
            }

            let promptAfter = extracted.remainingText.isEmpty ? nil : extracted.remainingText
            self.router.presentSlackLinks(extracted.links, promptAfterLoad: promptAfter, near: pointer)
        }
    }

    /// Captures selected text (or clipboard / YouTube URL), distills it silently via Prism L1 AI
    /// into a crisp headline + bullet details, and streams it to the live Ticker HUD with a temporary TTL.
    public func distillSelectionToTickerStream() {
        guard MiniBoxHandoff.shared.canBroadcastToTicker else {
            ToastHUD.shared.show(
                title: L("O Radar está desligado"),
                subtitle: L("Ligue nos ajustes do Veto"),
                symbolName: "dot.radiowaves.left.and.right",
                accent: MiniBoxTheme.signalAmber
            )
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let captured: IngestedText?
            if let selected = await SelectedTextIngestor.captureSelectedText() {
                captured = selected
            } else {
                captured = SelectedTextIngestor.captureClipboardTextOrFile()
            }

            guard var ingested = captured, !ingested.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                ToastHUD.shared.show(
                    title: L("Nada para mandar ao Radar"),
                    subtitle: L("Marque um texto ou copie um link, e aperte ⌃⇧T"),
                    symbolName: "text.cursor",
                    accent: MiniBoxTheme.signalAmber
                )
                return
            }

            let ttl = Self.configuredTickerTTLMinutes()
            ToastHUD.shared.show(
                title: L("Resumindo para o Radar…"),
                subtitle: "Will stream for \(Self.formatTTL(ttl)) without opening a window",
                symbolName: "dot.radiowaves.left.and.right",
                accent: self.accentColor,
                duration: 2.2
            )

            // Resolve YouTube or Slack URLs automatically if copied/selected
            var sourceURLString: String?
            if MiniBoxSlackLink.isStandaloneLink(ingested.text),
               let slackLink = MiniBoxSlackLink.parse(ingested.text),
               let slackToken = MiniBoxSlackTokenStore.shared.currentToken() {
                sourceURLString = slackLink.canonicalURLString
                if let thread = try? await MiniBoxSlackClient.fetchThread(for: slackLink, token: slackToken) {
                    ingested = IngestedText(
                        text: thread.formattedForChat,
                        sourceAppName: thread.sourceLabel,
                        method: "Slack Thread"
                    )
                }
            } else if let videoID = PrismYouTubeTranscriptFetcher.extractVideoID(from: ingested.text) {
                sourceURLString = "https://www.youtube.com/watch?v=\(videoID)"
                if let transcript = try? await PrismYouTubeTranscriptFetcher.fetchTranscript(for: videoID) {
                    ingested = IngestedText(
                        text: transcript.formattedForPrism,
                        sourceAppName: transcript.author.map { "YouTube · \($0)" } ?? "YouTube",
                        method: "YouTube Transcript"
                    )
                }
            }

            let profile = PrismConfigStore.shared.routing.summary
            let distilled = await PrismTickerDistiller.distill(
                text: ingested.text,
                sourceAppName: ingested.sourceAppName,
                profile: profile
            )

            let entity = MiniBoxEntity.text(
                distilled.details,
                title: distilled.headline,
                details: distilled.details,
                urlString: sourceURLString,
                sourceAppID: "prism",
                sourceName: "Chat · \(ingested.sourceAppName)",
                channel: distilled.channel,
                priority: distilled.priority,
                ttlMinutes: ttl
            )

            let delivered = MiniBoxHandoff.shared.broadcastToTicker(entity)

            // Always persist the distilled video/transcript/note into Prism history so nothing is lost
            PrismSessionStore.shared.recordTickerStreamSession(
                originalText: ingested.text,
                sourceAppName: ingested.sourceAppName,
                captureMethod: ingested.method,
                headline: distilled.headline,
                details: distilled.details,
                channel: distilled.channel,
                ttlMinutes: ttl
            )

            if delivered {
                ToastHUD.shared.show(
                    title: L("Está no Radar por \(Self.formatTTL(ttl))"),
                    subtitle: L("\(distilled.headline) · guardado no Chat"),
                    symbolName: "dot.radiowaves.left.and.right",
                    accent: MiniBoxTheme.signalGreen,
                    duration: 3.5
                )
            }
        }
    }

    public static func configuredTickerTTLMinutes(defaults: UserDefaults = .standard) -> Int {
        let saved = defaults.integer(forKey: tickerTTLDefaultsKey)
        return saved > 0 ? saved : defaultTickerTTLMinutes
    }

    public static func formatTTL(_ minutes: Int) -> String {
        if minutes >= 60 && minutes % 60 == 0 {
            let h = minutes / 60
            return "\(h)h"
        }
        return "\(minutes)m"
    }

    public func presentCard(for text: String, source: String = "Veto", instruction: String? = nil) {
        let pointer = NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        presentSmartIngested(IngestedText(text: trimmed, sourceAppName: source, method: "Direct"), instruction: instruction, near: pointer)
    }

    public func openTranscriptOrFile() {
        let panel = NSOpenPanel()
        panel.title = L("Abrir documento no Chat")
        panel.prompt = L("Abrir")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = PrismDocumentLoader.allowedContentTypes

        MiniBoxFilePicker.open(panel) { [weak self] urls in
            guard let url = urls.first else { return }
            self?.openDocumentURL(url)
        }
    }

    public func openDocumentURL(_ url: URL) {
        do {
            let ingested = try PrismDocumentLoader.loadIngestedText(from: url)
            guard !ingested.text.isEmpty else {
                ToastHUD.shared.show(
                    title: "Empty File",
                    subtitle: url.lastPathComponent,
                    symbolName: "doc",
                    accent: MiniBoxTheme.signalAmber
                )
                return
            }
            router.present(ingested: ingested)
        } catch {
            ToastHUD.shared.show(
                title: "Could Not Read File",
                subtitle: error.localizedDescription,
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalAmber
            )
        }
    }

    private func presentSmartIngested(_ ingested: IngestedText, instruction: String? = nil, near pointer: CGPoint? = nil) {
        withTranscript(ingested) { [weak self] in self?.router.present(ingested: $0, instruction: instruction, near: pointer) }
    }

    /// A video or Slack link becomes its transcript/thread first. A newer request cancels the older one.
    private func withTranscript(_ ingested: IngestedText, then open: @escaping @MainActor (IngestedText) -> Void) {
        launchToken &+= 1
        let requestToken = launchToken
        guard PresentationLink.isLink(ingested.text) else { return open(ingested) }
        Task { @MainActor [weak self] in
            let resolved = await PresentationLink.read(ingested, accent: prismAccent) { self?.launchToken == requestToken }
            if let resolved { open(resolved) }
        }
    }

    // MARK: - Saved Sessions

    /// Opens the main window on the Chat with "buscar nas conversas" already holding the words.
    public func searchConversations(_ query: String) {
        MiniBoxWindowPolicy.shared.recordInvocationPointer(NSEvent.mouseLocation)
        onOpenMainWindow?()
        let window = chat.main
        window.search.reset()
        window.isSearchOpen = true
        window.search.query = query
    }

    public func openSavedSession(id: UUID) {
        let pointer = NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        launchToken &+= 1
        guard !router.presentSaved(id, near: pointer) else { return }
        ToastHUD.shared.show(title: L("Não achei esta conversa"), subtitle: L("Ela pode ter sido apagada"), symbolName: "bubble.left",
                             accent: MiniBoxTheme.signalAmber)
    }

    /// The one conversation with the assistant, always the same, in the Chat of the Veto window.
    public func openAssistant() {
        let pointer = NSEvent.mouseLocation
        chat.openAssistant(in: chat.main)
        router.openChat(near: pointer)
    }

    /// ⌥⌘E: the Chat of the Veto window, with the conversation that was open there.
    public func toggleWindowVisibility() {
        router.openChat(near: NSEvent.mouseLocation)
    }

    @discardableResult
    public func reopenLastSession() -> Bool {
        let pointer = NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        launchToken &+= 1
        if router.reopenLast(near: pointer) {
            return true
        }
        ToastHUD.shared.show(
            title: L("Nenhuma conversa ainda"),
            subtitle: "Select text and press ⌘⇧E to create your first session",
            symbolName: "clock.arrow.circlepath",
            accent: MiniBoxTheme.signalAmber
        )
        return false
    }

    public static func makeIngestedText(from payload: ImageHandoffPayload) -> IngestedText {
        let pixelSize: CGSize? = (payload.pixelWidth > 0 && payload.pixelHeight > 0)
            ? CGSize(width: payload.pixelWidth, height: payload.pixelHeight)
            : nil
        return IngestedText(
            text: payload.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            sourceAppName: payload.sourceName,
            method: "SnapShot Vision",
            imagePNGData: payload.pngData,
            imagePixelSize: pixelSize
        )
    }

    /// A conversation about the picture, with nothing asked yet.
    func showImage(_ payload: ImageHandoffPayload) {
        launchToken &+= 1
        router.present(PrismCardSession(ingested: Self.makeIngestedText(from: payload)), near: NSEvent.mouseLocation)
    }

    public func analyzeImage(_ payload: ImageHandoffPayload) {
        let pointer = NSEvent.mouseLocation
        MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer)
        let ingested = Self.makeIngestedText(from: payload)
        lastHandledImage = ingested
        lastHandledImageInstruction = payload.initialInstruction
        if NSApp != nil || router.onOpenMainWindow != nil {
            router.presentImage(
                ingested,
                instruction: payload.initialInstruction,
                startVoice: payload.startVoiceListening,
                near: pointer
            )
        }
    }

    /// The Chat session the main window shows now.
    public var mainWindowSession: PrismCardSession { chat.main.session }

    // MARK: - Audio Brief Actions

    /// ⌥⇧P: a photo of the display where the pointer is. ⌥⇧C: what was copied, text or picture. Both as a full-screen
    /// presentation. The same shortcut closes it, and the other one changes what is shown.
    func presentOnFullScreen(_ kind: PresentationSource.Kind) {
        // A newer capture of any mode ends the one before it.
        presentation.onStart = { [weak self] in self?.stopCapture() }
        presentation.present(kind)
    }

    /// What is still being read for the Chat will not open it.
    package func stopCapture() {
        launchToken &+= 1
        selectionCapture?.cancel()
        selectionCapture = nil
    }

    public func briefSelectedText() {
        Self.routeAudioBrief(card: explainCard, isKeyCardActive: explainCard.isKeyCardActive,
                             fallback: briefCapturedContext)
    }

    static func routeAudioBrief(card: ExplainSelectionCardController, isKeyCardActive: Bool, fallback: () -> Void) {
        if isKeyCardActive {
            card.triggerVoiceSummary()
            return
        }
        fallback()
    }

    private func briefCapturedContext() {
        let pointer = NSEvent.mouseLocation
        let selectionRect = MiniBoxTextBridge.captureSelectionScreenRect()
        var capture: MiniBoxCapturedSelection?
        resolveCapturedContext(prefer: [.selection, .clipboard, .screen], onCapture: { capture = $0 }) { [weak self] captured, sourceKind in
            guard let self else { return }
            // The key again with nothing new selected: pause, or go on.
            if self.explainCard.model.isPresented, self.explainCard.model.isPlayer,
               sourceKind != .selection || captured.map({ self.explainCard.isListening(to: $0.text) }) == true {
                return self.explainCard.triggerVoiceSummary()
            }
            guard let captured else {
                ToastHUD.shared.show(
                    title: L("Nada para ouvir agora"),
                    subtitle: L("Marque ou copie um texto antes de apertar ⌥⇧L"),
                    symbolName: "waveform",
                    accent: MiniBoxTheme.signalAmber
                )
                return
            }

            if sourceKind == .screen && captured.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ToastHUD.shared.show(
                    title: L("Sem texto legível na tela"),
                    subtitle: L("Selecione ou copie um trecho para ouvir o resumo"),
                    symbolName: "waveform",
                    accent: MiniBoxTheme.signalAmber
                )
                return
            }

            if sourceKind == .clipboard, !SelectedTextIngestor.isAccessibilityTrusted {
                ToastHUD.shared.show(
                    title: L("Resumindo do clipboard"),
                    subtitle: L("Ative Acessibilidade para ler seleções diretas"),
                    symbolName: "waveform",
                    accent: AudioBriefTheme.accent,
                    actionTitle: L("Abrir Acessibilidade"),
                    onAction: { Permissions.openAccessibilitySettings() }
                )
            } else if sourceKind == .screen {
                ToastHUD.shared.show(
                    title: L("Ouvindo texto visível da tela"),
                    subtitle: captured.sourceAppName,
                    symbolName: "waveform",
                    accent: AudioBriefTheme.accent,
                    duration: 2.0
                )
            }

            self.explainCard.listen(to: PrismCardSession(ingested: captured),
                                    sourceBadge: Self.explainSourceBadge(for: captured, sourceKind: sourceKind),
                                    near: pointer, selectionRect: sourceKind == .selection ? selectionRect : nil, capture: capture)
        }
    }

    public func briefText(
        _ text: String,
        source: String = "Veto",
        directRead: Bool = false,
        sessionID: UUID? = nil
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Words of a conversation play in that conversation.
        if let sessionID, let session = chat.session(id: sessionID) {
            let voice = session.summaryVoice ?? ExplainCardVoiceController(engine: speechEngine, config: audioConfig)
            session.summaryVoice = voice
            let turn = session.turns.last { $0.markdown.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed }
            return voice.generate(text: trimmed, turnID: turn?.id, session: session, direct: directRead, autoplay: true)
        }
        let session = PrismCardSession(ingested: .init(text: trimmed, sourceAppName: source, method: "Ouvir Voz"))
        explainCard.listen(to: session, sourceBadge: source, near: NSEvent.mouseLocation, direct: directRead, besideOrb: true)
    }

    public func toggleAudioPlayback() {
        if explainCard.isVisible, let voice = explainCard.model.voice, voice.asset != nil { return voice.togglePlayback() }
        // The summary of a conversation, or the one of a card that closed and kept its audio.
        if let voice = chat.live.values.compactMap(\.summaryVoice).first(where: \.ownsPlayback) { return voice.togglePlayback() }
        guard speechEngine.state == .idle else { return }
        guard let record = audioConfig.history.first else {
            ToastHUD.shared.show(title: L("Nenhum áudio ativo"), subtitle: L("Selecione um texto e aperte ⌥⇧L para ouvir"),
                                 symbolName: "waveform.circle", accent: AudioBriefTheme.accent)
            return
        }
        let session = PrismCardSession(ingested: .init(text: record.originalText, sourceAppName: record.sourceAppName, method: "Ouvir Voz"))
        session.audioFilePath = record.audioFilePath
        session.audioSummaryScript = record.script
        explainCard.listen(to: session, sourceBadge: record.sourceAppName, near: NSEvent.mouseLocation, besideOrb: true)
    }

    // MARK: - Views

    public func makeSidebarSection(for placeID: String) -> AnyView? {
        MiniBoxCalmLook.isOn && placeID == "chat" ? AnyView(CalmChatSidebar(chat: chat)) : nil
    }

    public func makeHeaderActions(for placeID: String) -> AnyView? {
        MiniBoxCalmLook.isOn && placeID == "chat" ? AnyView(CalmChatHeader(chat: chat)) : nil
    }

    /// The quick answer stays when the person clicks somewhere else.
    package var keepsCardOpen: Bool {
        get { explainCard.model.staysOpen }
        set { explainCard.model.staysOpen = newValue }
    }

    package func vetoChat(settings: @escaping () -> Void) -> AnyView {
        AnyView(ChatHome(chat: chat, vetoSettings: settings).environment(presentation.stage.model.preferences))
    }

    public func makeMainView() -> AnyView? {
        AnyView(ChatHome(chat: chat))
    }
}

extension PrismMiniApp {
    /// Notes that an answer in Radar may quote.
    public static var contextSnippets: [MiniBoxPrismSnippet] {
        PrismSessionStore.shared.sortedIndex.prefix(20).compactMap { session in
            // A note goes out to the agent that asked, so the assistant is never one of them.
            guard !session.preview.isEmpty, session.contextReference?.kind != .assistant else { return nil }
            return .init(id: session.id, title: session.title, preview: session.preview, pinned: session.isPinned)
        }
    }
}
