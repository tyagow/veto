import AppKit
import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

/// Opens a conversation in the Chat of the Veto window. Every shortcut and every other surface comes through here, so a
/// conversation has one place and never opens in a window that is hidden behind another one.
@MainActor
final class ChatRouter {
    let chat: ChatCoordinator
    /// Brings the main window to the Chat page.
    var onOpenMainWindow: (() -> Void)?

    init(chat: ChatCoordinator) {
        self.chat = chat
        chat.onAnswerOutOfSight = { [weak self] in self?.announce($0) }
    }

    /// Shows the Chat page and puts the cursor in the field.
    func openChat(near pointer: CGPoint? = nil) {
        reveal(near: pointer)
        chat.main.commandFocusTrigger += 1
    }

    private func reveal(near pointer: CGPoint?) {
        if let pointer { MiniBoxWindowPolicy.shared.recordInvocationPointer(pointer) }
        PrismWorkspaceStore.shared.reload()
        AssistantMemory.shared.reload()
        onOpenMainWindow?()
    }

    private func announce(_ session: PrismCardSession) {
        let open: @MainActor @Sendable () -> Void = { [weak self, weak session] in
            guard let self, let session else { return }
            present(session, near: NSEvent.mouseLocation)
        }
        if MiniBoxPresentationModeStore.shared.isFluid,
           let lastTurn = session.turns.last,
           !lastTurn.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            PrismFluidAnswerPresenter.shared.present(title: session.title, answerText: lastTurn.markdown,
                                                     modelLabel: lastTurn.speedLabel, onOpenConversation: open)
            return
        }
        ToastHUD.shared.show(title: L("Resposta pronta"), subtitle: String(session.title.prefix(56)), symbolName: "bubble.left.fill",
                             accent: prismAccent, actionTitle: L("Abrir"), onAction: open)
    }

    // MARK: - What opens here

    func present(_ session: PrismCardSession, near pointer: CGPoint? = nil) {
        chat.show(session, in: chat.main)
        reveal(near: pointer)
    }

    func present(ingested: IngestedText, instruction: String? = nil, near pointer: CGPoint? = nil) {
        present(chat.conversation(about: ingested, instruction: instruction), near: pointer)
        chat.main.commandFocusTrigger += 1
    }

    /// Opens the text and draws it, or makes a table of it, without one more click.
    func present(ingested: IngestedText, command: PrismSlashCommand, near pointer: CGPoint? = nil) {
        let session = PrismCardSession(ingested: ingested)
        if command == .diagrama { session.setChatMode(.visual) }
        present(session, near: pointer)
        chat.main.commandFocusTrigger += 1
        session.transform(command, text: "Use o texto fornecido.")
    }

    /// Opens the Chat (an untouched waiting conversation is used again) and loads Slack permalinks directly into the turn list.
    func presentSlackLinks(_ links: [MiniBoxSlackLink], promptAfterLoad: String? = nil, near pointer: CGPoint? = nil) {
        let session: PrismCardSession
        if chat.main.session.isUntouched {
            session = chat.main.session
        } else {
            session = ChatCoordinator.blank()
        }
        present(session, near: pointer)
        _ = session.enqueueSlackLinks(links, promptAfterLoad: promptAfterLoad)
        chat.main.commandFocusTrigger += 1
    }

    func present(ingested: IngestedText, request: String, draws: Bool, profile: PrismProfile, near pointer: CGPoint? = nil) {
        let session = PrismCardSession(ingested: ingested)
        session.setProfileOverride(profile)
        if draws { session.setChatMode(.visual) }
        present(session, near: pointer)
        let sourceHint = ingested.hasImage
            ? "Use a imagem da tela e o texto lido dela."
            : "Use o texto fornecido, que veio da minha tela."
        if draws {
            session.transform(.diagrama, text: "\(request). \(sourceHint)")
        } else {
            session.run(tier: .quickSummary, instruction: "\(request). \(sourceHint)")
        }
    }

    /// Opens the text or screen context as the subject and starts to listen.
    func presentVoice(about ingested: IngestedText, initialPrompt: String? = nil, near pointer: CGPoint? = nil) {
        let session = PrismCardSession(ingested: ingested)
        session.showSourcePreview = true
        if let prompt = initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
            session.commandText = prompt
        }
        present(session, near: pointer)
        chat.main.pendingVoiceStart = true
        chat.main.voiceStartTrigger += 1
    }

    /// Opens an image capture directly in Chat, automatically summarizing it or listening for a voice instruction.
    func presentImage(_ ingested: IngestedText, instruction: String? = nil, startVoice: Bool = false, near pointer: CGPoint? = nil) {
        if startVoice {
            presentVoice(about: ingested, initialPrompt: instruction, near: pointer)
        } else {
            present(ingested: ingested, instruction: instruction, near: pointer)
        }
    }

    func sendDictation() -> Bool {
        chat.main.isVisible && chat.main.sendDictation?() == true
    }

    func presentSaved(_ id: UUID, near pointer: CGPoint? = nil) -> Bool {
        guard let session = chat.session(id: id) else { return false }
        present(session, near: pointer)
        return true
    }

    func reopenLast(near pointer: CGPoint? = nil) -> Bool {
        PrismSessionStore.shared.index.max { $0.updatedAt < $1.updatedAt }.map { presentSaved($0.id, near: pointer) } ?? false
    }

    func newChat(near pointer: CGPoint? = nil) {
        chat.newChat(in: chat.main)
        openChat(near: pointer)
    }

    func openAnonymous(near pointer: CGPoint? = nil) {
        chat.openAnonymous(in: chat.main)
        reveal(near: pointer)
    }

    /// `MiniBox` surfaces open the chat here with a question, a folder or a mode.
    func presentQuickChat(
        prompt: String? = nil,
        mode: PrismChatMode = .fast,
        displayPrompt: String? = nil,
        workspacePath: String? = nil,
        title: String? = nil,
        preferPiFullPower: Bool = false,
        autoRun: Bool = true,
        startVoiceListening: Bool = false,
        near pointer: CGPoint? = nil
    ) {
        let prompt = prompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // An unsent draft keeps its folder and its model. Nothing replaces it without a question.
        let current = prompt.isEmpty ? chat.main.session : nil
        let isWaiting = current.map { $0.turns.isEmpty && !$0.isEphemeral && !$0.hasSource } ?? false
        let session = isWaiting ? current ?? ChatCoordinator.blank() : ChatCoordinator.blank()
        if !session.hasDraft {
            configure(session, mode: mode, title: title, folder: workspacePath, usesPi: preferPiFullPower, keepsFolder: isWaiting)
        }
        present(session, near: pointer)
        chat.main.commandFocusTrigger += 1
        if startVoiceListening {
            chat.main.pendingVoiceStart = true
            chat.main.voiceStartTrigger += 1
        }
        guard !prompt.isEmpty else { return }
        guard autoRun else {
            // The text came from another surface. The user reads it and presses Return before any tool runs.
            session.isTickerDraft = true
            session.commandText = prompt
            return
        }
        let parsed = PrismParsedCommand.parse(prompt)
        let mode = parsed.overrideChatMode ?? mode
        session.setChatMode(mode)
        session.run(tier: mode.routingTier, instruction: parsed.prompt.isEmpty ? prompt : parsed.prompt,
                    displayPrompt: displayPrompt ?? parsed.displayPrompt, useWebSearch: mode.usesLiveWebSearch)
    }

    /// `keepsFolder` is true for the user's own waiting chat: the folder (and its Pi agent) attached there stays unless
    /// this entry brings its own folder. The voice shortcut and "Chat vazio" took it away before.
    private func configure(_ session: PrismCardSession, mode: PrismChatMode, title: String?, folder: String?, usesPi: Bool,
                           keepsFolder: Bool) {
        session.setChatMode(mode)
        if let title = title?.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            session.setExplicitTitle(title.count > 76 ? title.prefix(74).trimmingCharacters(in: .whitespaces) + "…" : title)
        }
        // Another program without a folder must not inherit the folder or the Pi agent of the last one.
        if folder != nil || (!keepsFolder && session.workspacePath != nil) { session.setWorkspacePath(folder, autoEnableFullPower: false) }
        if folder == nil, !usesPi, !keepsFolder, session.profileOverride?.backend == .piCLI { session.setProfileOverride(nil) }
        guard usesPi else { return }
        if PrismWorkspaceStore.isPiCLIInstalled() { session.activatePiFullPower(releasesFolder: false) } else {
            // Without Pi the evidence stays on this Mac. Return never sends it to a cloud.
            let summary = PrismConfigStore.shared.routing.summary
            let isLocal = summary.backend == .splashLocal && !summary.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            session.setProfileOverride(PrismProfile(backend: .splashLocal,
                                                    model: isLocal ? summary.model : MiniBoxAIBackend.splashLocal.defaultModel, effort: .off))
        }
    }
}
