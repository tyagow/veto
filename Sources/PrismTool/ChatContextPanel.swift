import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

// MARK: - Long contexts, condensed on this Mac

/// A meeting of an hour has about 60,000 characters. The local model reads 48,000 at most (`MiniBoxContextBudget`), and
/// the question, the instructions and the earlier answers need room too. A longer text is condensed first: each piece
/// becomes short notes that keep their [mm:ss] times (map), and the notes are joined or condensed again (reduce).
/// Every call goes to the private route only, with no cloud fallback.
enum ChatContextCondenser {
    /// The most text one question sends: the rest of the 48,000 is for the question, the instructions and earlier turns.
    nonisolated static let limit = 36_000
    /// One piece for the map step: small enough for a local model to answer in about a minute.
    nonisolated static let pieceLimit = 18_000
    /// Map, then at most two more rounds of reduce. After that the notes are cut in the middle, and the panel says so.
    nonisolated static let maxRounds = 3

    nonisolated static func needsCondensing(_ body: String) -> Bool { body.count > limit }

    /// The first line of condensed notes names the text they came from, so a changed meeting is condensed again.
    nonisolated static func header(for body: String) -> String {
        "[Notas condensadas neste Mac · \(body.count) caracteres · \(fingerprint(body))]"
    }

    nonisolated static func isCondensed(_ text: String, of body: String) -> Bool {
        text.hasPrefix(header(for: body))
    }

    /// FNV-1a, 64 bits: stable across launches, unlike `hashValue`.
    nonisolated static func fingerprint(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    nonisolated static let mapInstructions = """
    Você resume um trecho da transcrição de uma reunião em notas curtas e fiéis, em português.
    Cada nota começa com o tempo em que aquilo foi dito, no formato [mm:ss] ou [h:mm:ss], copiado do trecho.
    Guarde quem falou, decisões, pedidos, números, datas, dúvidas e próximos passos. Não invente nada.
    Responda só com as notas, uma por linha, começando com "- ".
    """

    /// Condenses `body` with `complete(system, user)`; `progress(done, total)` reports each piece.
    nonisolated static func condense(
        _ body: String,
        title: String,
        complete: @Sendable (String, String) async throws -> String,
        progress: @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async throws -> String {
        var text = body
        var round = 0
        while text.count > limit, round < maxRounds {
            round += 1
            let pieces = MiniBoxChatPrivacy.chunks(text, limit: pieceLimit)
            var notes: [String] = []
            for (index, piece) in pieces.enumerated() {
                try Task.checkCancellation()
                await progress(index, pieces.count)
                let user = "Reunião: \(title)\nTrecho \(index + 1) de \(pieces.count):\n\n\(piece)"
                let answer = try await complete(mapInstructions + InterfaceLanguage.current.answerRule, user)
                notes.append(answer.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            await progress(pieces.count, pieces.count)
            text = notes.joined(separator: "\n")
        }
        if text.count > limit {
            text = MiniBoxContextBudget.windowedText(text, maxCharacters: limit).text
        }
        return header(for: body) + "\n" + text
    }
}

// MARK: - A conversation bound to a context

@MainActor
enum ChatContextBridge {
    /// What the model is told about every context. The app's own instructions come first.
    nonisolated static let citeRule = """
    Responda em português, curto e direto, só com o que está no texto acima. Quando citar algo, ponha o tempo em que foi \
    dito entre colchetes, como [12:34], para que a pessoa possa ir até aquele momento. Se o texto não disser, diga que \
    não foi dito.
    """

    /// Binds the conversation to the context: its reference, its instructions, its title and its text.
    static func attach(_ context: MiniBoxChatContext, to session: PrismCardSession) {
        session.contextReference = context.reference
        // The assistant reads the app again at each question, so it has no text of its own and no times to cite.
        guard context.kind != .assistant else {
            if session.turns.isEmpty { session.setExplicitTitle(context.title) }
            return
        }
        session.originalContext = context.body
        let instructions = [context.instructions, citeRule + InterfaceLanguage.current.answerRule].compactMap { $0 }.joined(separator: "\n\n")
        session.systemContext = PrismSystemContext(id: "context:" + context.id, name: context.reference.chipTitle, instructions: instructions)
        if session.turns.isEmpty { session.setExplicitTitle(context.title) }
        let current = session.ingested.text
        if !ChatContextCondenser.needsCondensing(context.body) {
            if current != context.body { session.ingested = ingested(context.body, context) }
        } else if let notes = context.preparedNotes {
            if current != notes { session.ingested = ingested(notes, context) }
        } else if current != context.body && !ChatContextCondenser.isCondensed(current, of: context.body) {
            session.ingested = ingested(context.body, context)
        }
    }

    static func ingested(_ text: String, _ context: MiniBoxChatContext) -> IngestedText {
        IngestedText(text: text, sourceAppName: context.kind.noun, method: context.kind.noun)
    }
}

/// Both panel styles submit through the same turn as the full Chat, including its timeout and retry.
@MainActor @Observable
final class ChatContextConversation {
    private(set) var context: MiniBoxChatContext
    let session: PrismCardSession
    var draft = ""

    init(context: MiniBoxChatContext, session: PrismCardSession) {
        self.context = context
        self.session = session
    }

    func update(_ next: MiniBoxChatContext) {
        guard next.id == context.id, next != context else { return }
        context = next
        ChatContextBridge.attach(next, to: session)
    }

    var route: MiniBoxChatPrivacy.Route { session.privacyRoute(for: session.chatMode.routingTier) }
    var privacyLabel: String { MiniBoxChatPrivacy.label(route.profile) }
    var isBusy: Bool { session.isRunning }

    func ask(_ question: String) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isBusy else { return }
        draft = ""
        session.run(instruction: question)
    }

    func stop() { session.cancel() }
}

// MARK: - The panel

/// "Perguntar sobre a reunião": the Chat itself, bound to one meeting, at the side of the meeting.
struct ChatContextPanel: View {
    @AppStorage(MiniBoxCalmLook.key) private var calm = false
    @Environment(\.miniboxScale) private var metrics
    let chat: ChatCoordinator
    let options: MiniBoxChatSurface.PanelOptions
    let onOpenInChat: () -> Void
    let context: MiniBoxChatContext
    @State private var model: ChatContextConversation?
    @FocusState private var isFieldFocused: Bool

    init(chat: ChatCoordinator, context: MiniBoxChatContext, options: MiniBoxChatSurface.PanelOptions, onOpenInChat: @escaping () -> Void) {
        self.chat = chat
        self.options = options
        self.onOpenInChat = onOpenInChat
        self.context = context
    }

    var body: some View {
        ZStack {
            if let model {
                if calm {
                    CalmMeetingChat(model: model, live: options.isLive, onOpenInChat: onOpenInChat)
                } else {
                    originalPanel(model)
                }
            }
        }
        .environment(\.prismCiteAction, PrismCiteAction { [options, context] seconds in
            // A previous answer can cite a line that has since left the live window.
            let anchor = seconds < (context.anchors.first?.seconds ?? 0) ? nil : context.anchor(at: seconds)
            options.onCite(seconds, anchor)
        })
        .onChange(of: context, initial: true) { _, next in
            if let model {
                model.update(next)
            } else {
                let session = chat.conversation(for: next)
                model = ChatContextConversation(context: next, session: session)
                chat.panelOpened(session)
            }
        }
        .onDisappear {
            if let model { chat.panelClosed(model.session) }
            model = nil
        }
        .task(id: model == nil) {
            // Meetings prefer the other private Mac when it answers: check it once the conversation exists.
            guard let model, model.session.isPrivateContext, model.session.profileOverride == nil else { return }
            await model.session.checkPrivateProfile(model.route.profile)
        }
    }

    private func originalPanel(_ model: ChatContextConversation) -> some View {
        VStack(spacing: 0) {
            ChatContextPanelHeader(model: model, onOpenInChat: onOpenInChat)
            Rectangle().fill(MiniBoxTheme.GlassShell.hairline).frame(height: 1)
            ChatContextThread(live: options.isLive, model: model)
            ChatContextComposer(model: model, isFieldFocused: $isFieldFocused)
        }
        .chatSidebarSurface()
    }
}

struct CalmMeetingChat: View {
    private typealias Calm = MiniBoxTheme.Calm
    @Environment(\.miniboxScale) private var metrics
    @Bindable var model: ChatContextConversation
    let live: Bool
    let onOpenInChat: () -> Void

    var body: some View {
        let privacy = ChatView.calmPrivacy(route: model.route, mode: model.session.chatMode)
        VStack(alignment: .leading, spacing: metrics.space(16)) {
            VStack(alignment: .leading, spacing: metrics.space(8)) {
                HStack(alignment: .top) {
                    Text(live ? L("Chat ao vivo") : L("Perguntar sobre a reunião"))
                        .font(metrics.font(Calm.title, weight: Calm.emphasis))
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button(action: onOpenInChat) { Image(systemName: "arrow.up.forward.app").frame(width: 30) }
                        .miniBoxIconLabel(name: L("Abrir no Chat"), side: .bottom).foregroundStyle(Calm.tertiary.color)
                }
                Label(privacy.text, systemImage: privacy.symbol).help(privacy.detail)
                    .foregroundStyle(Calm.tertiary.color)
                if live {
                    Label(L("Últimos 5 min · até ") + (model.context.anchors.last?.label ?? L("agora")), systemImage: "waveform")
                        .foregroundStyle(Calm.accentInk.color).monospacedDigit()
                }
            }
            .padding(.trailing, metrics.space(32))
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: metrics.space(22)) {
                        if live {
                            VStack(alignment: .leading, spacing: metrics.space(6)) {
                                ForEach(model.context.suggestions, id: \.self) { suggestion in
                                    Button { model.ask(suggestion) } label: {
                                        Text(suggestion).multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(6))
                                    }
                                    .background(Calm.raised.color, in: RoundedRectangle(cornerRadius: Calm.rowRadius))
                                    .miniBoxTooltip(L("Perguntar agora · ") + suggestion)
                                    .disabled(model.isBusy)
                                }
                            }
                        } else if model.session.turns.isEmpty {
                            ForEach(model.context.suggestions, id: \.self) { suggestion in
                                Button(suggestion) { model.ask(suggestion) }
                                    .multilineTextAlignment(.leading).disabled(model.isBusy)
                            }
                        }
                        ForEach(model.session.turns) { turn in
                            exchange(turn).id(turn.id)
                        }
                    }
                }
                .onChange(of: model.session.turns.last?.id) { _, id in
                    if let id { reader.scrollTo(id, anchor: .top) }
                }
            }
            composer
        }
        .font(metrics.font(Calm.caption)).foregroundStyle(Calm.primary.color)
        .buttonStyle(CalmChatButton())
        .padding(metrics.space(24))
    }

    private func exchange(_ turn: PrismConversationTurn) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(14)) {
            if let question = turn.displayPrompt ?? turn.prompt {
                ChatBubbleRow(indent: metrics.space(30)) {
                    Text(question).font(metrics.font(Calm.body)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(metrics.space(14))
                        .background(Calm.raised.color, in: RoundedRectangle(cornerRadius: Calm.panelRadius))
                }
                .padding(.bottom, metrics.space(12))
            }
            CalmChatByline(turn: turn)
            if let error = turn.error {
                problem(error)
                Button(L("Tentar de novo")) { model.session.retryTurn(turn) }.buttonStyle(CalmChatButton()).disabled(model.isBusy)
            } else if turn.markdown.isEmpty {
                progress(turn.status.isEmpty ? L("Pensando…") : turn.status)
            } else {
                PrismRichMarkdownView(segments: turn.segments, isRunning: turn.isRunning, calm: true)
                HStack(spacing: metrics.space(16)) {
                    Button(L("Copiar"), systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(turn.markdown, forType: .string)
                        ToastHUD.shared.show(title: L("Resposta copiada"), symbolName: "doc.on.doc", accent: Calm.accentInk.color)
                    }.buttonStyle(CalmChatButton())
                    Menu {
                        Button(L("Abrir no Chat"), action: onOpenInChat).buttonStyle(.plain)
                        if let question = turn.displayPrompt ?? turn.prompt {
                            Button(L("Perguntar de novo")) { model.ask(question) }.disabled(model.isBusy).buttonStyle(.plain)
                        }
                    } label: { Image(systemName: "ellipsis").frame(width: 30) }
                    .menuStyle(.button).menuIndicator(.hidden).miniBoxIconLabel(name: L("Mais opções da resposta"))
                }
                .foregroundStyle(Calm.tertiary.color)
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom) {
            TextField(L("Pergunte sobre o que foi dito…"), text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain).font(metrics.font(Calm.body)).lineLimit(1...4)
                .onSubmit { model.ask(model.draft) }
                .padding(.vertical, metrics.space(7))
            Button {
                if model.isBusy { model.stop() } else { model.ask(model.draft) }
            } label: {
                Image(systemName: model.isBusy ? "stop.fill" : "arrow.up")
                    .foregroundStyle(Calm.onAccent.color)
                    .frame(width: metrics.controlHeight(34), height: metrics.controlHeight(34))
            }
            .buttonStyle(MiniBoxCalmButton(primary: true))
            .disabled(!model.isBusy && model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .miniBoxIconLabel(name: model.isBusy ? L("Parar") : L("Perguntar"), shortcut: model.isBusy ? "" : "↩")
        }
        .padding(metrics.space(10))
        .overlay(RoundedRectangle(cornerRadius: Calm.panelRadius).strokeBorder(Calm.hairline.color))
    }

    private func progress(_ text: String) -> some View {
        HStack { ProgressView().controlSize(.small); Text(text) }.foregroundStyle(Calm.tertiary.color)
    }

    private func problem(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(Calm.warning.color)
    }
}

private struct ChatContextPanelHeader: View {
    @Environment(\.miniboxScale) private var metrics
    let model: ChatContextConversation
    let onOpenInChat: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            HStack(spacing: metrics.space(6)) {
                Image(systemName: "bubble.left.and.text.bubble.right").foregroundStyle(prismAccent)
                Text(L("Perguntar sobre a reunião")).font(metrics.font(.callout).weight(.semibold)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .lineLimit(1)
                Spacer(minLength: metrics.space(4))
                ChatIconButton("arrow.up.forward.app", L("Abrir no Chat"), action: onOpenInChat)
            }
            privacy
        }
        .padding(.horizontal, metrics.space(ChatStyle.Sidebar.textInset))
        .padding(.top, metrics.space(ChatStyle.Sidebar.margin))
        .padding(.bottom, metrics.space(8))
    }

    private var privacy: some View {
        let isPrivate = MiniBoxChatPrivacy.isPrivate(model.route.profile)
        return VStack(alignment: .leading, spacing: metrics.space(2)) {
            Label(model.privacyLabel, systemImage: isPrivate ? "lock.fill" : "cloud")
                .foregroundStyle(isPrivate ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
        }
        .font(metrics.font(.caption)).imageScale(.small).lineLimit(2)
        .accessibilityElement(children: .combine)
    }
}

private struct ChatContextThread: View {
    let live: Bool
    @Environment(\.miniboxScale) private var metrics
    let model: ChatContextConversation

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: metrics.space(ChatStyle.Thread.answerGap)) {
                    if live || model.session.turns.isEmpty { suggestions }
                    ForEach(model.session.turns) { turn in
                        ChatContextTurnView(turn: turn, session: model.session).id(turn.id)
                    }
                }
                .padding(.horizontal, metrics.space(ChatStyle.Sidebar.textInset))
                .padding(.vertical, metrics.space(12))
            }
            .mask { ChatScrollEdgeMask(height: metrics.space(ChatStyle.Sidebar.margin)) }
            .onChange(of: model.session.turns.last?.id) { _, id in if let id { reader.scrollTo(id, anchor: .top) } }
        }
        .frame(maxHeight: .infinity)
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            Text(L("Comece por aqui")).font(metrics.font(.caption).weight(.semibold)).foregroundStyle(ChatStyle.Sidebar.header)
            ForEach(model.context.suggestions, id: \.self) { suggestion in
                Button { model.ask(suggestion) } label: {
                    Label(suggestion, systemImage: "sparkle").frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(ChatActionButton())
                .disabled(model.isBusy)
            }
        }
    }
}

/// A question as a bubble on the right, its answer as plain text under it: the Chat's own pattern, at panel width.
private struct ChatContextTurnView: View {
    @Environment(\.miniboxScale) private var metrics
    let turn: PrismConversationTurn
    let session: PrismCardSession

    var body: some View {
        VStack(alignment: .trailing, spacing: metrics.space(ChatStyle.Thread.answerGap)) {
            if let question = turn.displayPrompt ?? turn.prompt {
                Text(question).font(metrics.font(.callout)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(6))
                    .background(prismAccent.opacity(ChatStyle.Sidebar.selectedOpacity),
                                in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous))
                    .padding(.leading, metrics.space(32))
            }
            answer.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var answer: some View {
        if let error = turn.error {
            VStack(alignment: .leading) {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.signalAmber)
                Button(L("Tentar de novo")) { session.retryTurn(turn) }.buttonStyle(ChatActionButton()).disabled(session.isRunning)
            }
        } else if turn.markdown.isEmpty {
            HStack(spacing: metrics.space(6)) {
                ProgressView().controlSize(.small)
                Text(turn.status ?? L("Pensando…")).font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
            }
        } else {
            PrismRichMarkdownView(segments: turn.segments, isRunning: turn.isRunning)
        }
    }
}

private struct ChatContextComposer: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var model: ChatContextConversation
    var isFieldFocused: FocusState<Bool>.Binding

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
        HStack(alignment: .bottom, spacing: metrics.space(6)) {
            TextField(L("Pergunte sobre o que foi dito"), text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain).font(metrics.font(.callout)).lineLimit(1...4)
                .focused(isFieldFocused)
                .onSubmit { model.ask(model.draft) }
                .padding(.vertical, metrics.space(6))
            if model.isBusy {
                ChatIconButton("stop.fill", L("Parar"), color: MiniBoxTheme.signalAmber, tooltipSide: .top, action: model.stop)
            } else {
                let empty = model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ChatIconButton("arrow.up", L("Perguntar"), shortcut: "↩", tooltipSide: .top,
                               disabledReason: empty ? L("escreva uma pergunta") : nil) { model.ask(model.draft) }
            }
        }
        .padding(.leading, metrics.space(12)).padding(.trailing, metrics.space(4)).padding(.vertical, metrics.space(4))
        .background(ChatStyle.elevated, in: shape)
        .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.hairline))
        .padding(metrics.space(ChatStyle.Sidebar.inset))
    }
}

// MARK: - The Chat's side of the contract

/// The questions about a meeting, beside the meeting. The conversation is in the same history as the others, so the Chat
/// goes on with it.
@MainActor
public final class MeetingChat {
    let chat = ChatCoordinator()

    public init(surface: MiniBoxChatSurface = .shared, openInChat: @escaping ChatDoor.Open) {
        let open: @MainActor (MiniBoxChatContext) -> Void = { context in openInChat(MiniBoxAppMessage(.context).with { $0.context = context }) }
        surface.registerChat(panel: { [chat] context, options in
            AnyView(ChatContextPanel(chat: chat, context: context, options: options) { open(context) })
        }, openInChat: { open($0); return true })
    }

    /// A suggestion based on a call belongs to its private conversation, never to a general screen chat.
    public func ask(_ question: String, in live: MiniBoxCenterActivity.LiveChat) {
        let session = chat.conversation(for: live.context)
        live.open()
        guard !session.isRunning else { return }
        session.run(tier: .quickSummary, instruction: question)
    }

    /// Three questions for the meeting that is going on, for the dot. Nil when there is none.
    public func ideas() -> AsyncStream<MiniBoxCenterAction>? {
        guard let live = MiniBoxCenterActivity.shared.liveChat() else { return nil }
        let id = live.context.id
        return CenterGlance.actions(live: live) { [weak self] idea, _, _ in
            guard let now = MiniBoxCenterActivity.shared.liveChat(), now.context.id == id else { return }
            self?.ask(idea.title, in: now)
        }
    }
}

extension PrismMiniApp {
    public func openChat(about context: MiniBoxChatContext) {
        openContextInChat(context)
    }

    /// With the question already on its way. `isQuiet`: the answer waits in the history, with no window.
    public func openChat(about context: MiniBoxChatContext, asking question: String, isQuiet: Bool = false) {
        if !isQuiet { onOpenMainWindow?() }
        let session = chat.openInMain(context)
        if !session.isRunning { session.run(instruction: question) }
    }

    func openContextInChat(_ context: MiniBoxChatContext) {
        onOpenMainWindow?()
        chat.openInMain(context)
    }
}

// MARK: - In the Chat: what the conversation is about

/// "Reunião · Planejamento Q1" over a conversation about a meeting, with where it runs and the way back to the meeting.
struct ChatContextLine: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.miniboxIsGlassShell) private var isGlassShell
    let session: PrismCardSession
    let reference: MiniBoxChatContext.Reference

    var body: some View {
        let route = session.privacyRoute(for: session.chatMode.routingTier)
        let isPrivate = MiniBoxChatPrivacy.isPrivate(route.profile)
        HStack(spacing: metrics.space(8)) {
            Label(reference.chipTitle, systemImage: reference.kind.symbol)
                .foregroundStyle(MiniBoxTheme.Obsidian.ink).lineLimit(1)
            if reference.privacy == .privateOnly {
                Label(MiniBoxChatPrivacy.label(route.profile), systemImage: isPrivate ? "lock.fill" : "cloud")
                    .foregroundStyle(isPrivate ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber).lineLimit(1)
                    .font(metrics.font(.caption))
            }
            if MiniBoxChatSurface.shared.canOpen(reference) {
                ChatIconButton("arrow.uturn.backward", L("Abrir a \(reference.kind.noun.lowercased())")) {
                    MiniBoxChatSurface.shared.openSource(reference)
                }
            }
        }
        .font(metrics.font(.callout))
        .padding(.leading, metrics.space(12)).padding(.trailing, metrics.space(4)).frame(minHeight: metrics.controlHeight(30))
        .background(isGlassShell ? MiniBoxTheme.GlassShell.card : MiniBoxTheme.Obsidian.pressed, in: Capsule())
        .overlay(Capsule().strokeBorder(MiniBoxTheme.GlassShell.hairline))
        .padding(.vertical, metrics.space(8))
        .accessibilityElement(children: .contain)
    }
}
