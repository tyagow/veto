import SwiftUI
import MiniBoxCore
import MiniBoxPresentation

struct VetoAskSheet: View {
    let owner: ChatView
    var focus: FocusState<Bool>.Binding
    @Bindable var window: ChatWindowState
    @State var proof: MiniBoxKnowledgeItem?
    @State private var loading: URL?
    @State private var sourceProblem = false
    @State private var assistant: VetoAssistant?
    @State private var usingAssistant = false
    @State private var expanded = Set<UUID>()
    @State private var pieces = Pieces()
    @State private var follower = VetoFollower()
    /// The height of the conversation on screen.
    @State private var room: CGFloat = 0
    var motion = VetoMotion() // private here would hide the init from the other files in Swift 6.3
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme

    private var session: PrismCardSession { window.session }
    private var answer: VetoAskAnswer? { session.turns.last.map(VetoAskAnswer.init) }
    private var onSource: Bool { proof != nil || loading != nil || sourceProblem }
    private var conversations: Bool { window.isDrawerOpen }

    static func history(_ session: PrismCardSession) -> String {
        session.isEphemeral ? L("Não fica no histórico") : L("Neste Mac")
    }

    private func close() {
        if conversations { window.isDrawerOpen = false }
        else if onSource { proof = nil; loading = nil; sourceProblem = false }
        else if usingAssistant { usingAssistant = false }
        else { window.host?.performClose(nil) }
    }

    private var header: VetoContextHeader {
        let subject = session.contextReference?.title ?? (session.hasSource ? session.ingested.sourceAppName : L("Tudo o que está neste Mac"))
        let topic = (L("Sobre"), subject)
        return VetoContextHeader(L("Perguntar"), context: [topic, (L("Histórico"), Self.history(session))],
                                 back: conversations || onSource || usingAssistant, close: close)
    }

    private var footer: VetoFooter {
        if session.isRunning { return VetoFooter(VetoAction(L("Parar"), perform: session.cancel), menu: menu) }
        guard let turn = answer?.turn else {
            return VetoFooter(VetoAction(L("Perguntar"), perform: owner.submitCommand), menu: menu)
        }
        if turn.error != nil {
            return VetoFooter(VetoAction(L("Tentar de novo")) { session.retryTurn(turn) }, menu: menu)
        }
        return VetoFooter(VetoAction(L("Copiar a resposta")) { MiniBoxTextBridge.copyToClipboard(turn.markdown) },
                          secondary: [VetoAction(L("Virar texto")) {
            _ = MiniBoxHandoff.shared.refineText(turn.markdown, sourcePID: nil, canPasteBack: false)
        }], menu: menu)
    }

    private var menu: AnyView { AnyView(VetoAskPlaces(owner: owner, window: window)) }

    private func consultations(_ turn: PrismConversationTurn) -> some View {
        let warnings = turn.assistantReadings.compactMap { entry in entry.warning.map { entry.name + " " + $0 } }
        return DisclosureGroup {
            ForEach(turn.assistantReadings, id: \.name) { entry in
                DisclosureGroup {
                    ForEach(entry.items) { item in
                        Button {
                            window.isDrawerOpen = false
                            proof = item
                        } label: {
                            let label = Text(verbatim: item.title + " · " + AssistantSources.when(item.date))
                            VetoText(label, role: .body, id: item.id).frame(minHeight: 44)
                        }.buttonStyle(.plain)
                    }
                } label: {
                    VetoText("\(entry.name) · \(entry.summary)",
                             role: .secondary, id: "read.\(turn.id).\(entry.name)")
                }.disabled(entry.items.isEmpty)
            }
        } label: {
            VetoText(warnings.isEmpty ? L("Ver consultas") : warnings.joined(separator: " · "),
                     role: .support, id: "reads.\(turn.id)")
        }
    }

    @ViewBuilder private func question(_ turn: PrismConversationTurn) -> some View {
        let text = VetoAskAnswer(turn: turn).question
        let slack = MiniBoxSlackThreadDisplay.splitTurnDisplay(text)
        if !slack.threads.isEmpty {
            owner.slackCard(slack.threads, turn: turn).environment(\.colorScheme, .dark)
        }
        let asked = slack.threads.isEmpty ? text : slack.userQuestion ?? ""
        if !asked.isEmpty {
            VetoText(asked, role: .body, id: "question.\(turn.id)").textSelection(.enabled)
                .foregroundStyle(VetoTrace.palette(scheme).quiet.color)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { VetoTrace.palette(scheme).focus.color.frame(width: 3) }
        }
    }

    /// The pieces of the last text that was on screen. A frame without a new word costs nothing.
    @MainActor private final class Pieces {
        var text: String?
        var parts: [VetoAskPart] = []
        func read(_ text: String) -> [VetoAskPart] {
            if text != self.text {
                self.text = text
                parts = VetoAskPart.parts(PrismRichMarkdownParser.parse(text, isRunning: true))
            }
            return parts
        }
    }

    private func written(_ turn: PrismConversationTurn) -> some View {
        // Data that is still arriving is not an answer yet.
        let organizing = owner.isStreamingJSON(turn)
        return VetoWriting(organizing ? "" : turn.markdown, isWriting: turn.isRunning) { text, isFresh in
            let all = organizing ? [] : isFresh && text != turn.markdown && turn.deSlopReport == nil ? pieces.read(text) : VetoAskAnswer(turn: turn).parts
            let preview = owner.isAssistant ? VetoAskAnswer.preview(all) : (parts: all, more: false)
            let folded = preview.more && !expanded.contains(turn.id)
            let shown = folded ? preview.parts : all
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(shown.enumerated()), id: \.offset) { i, part in
                    VetoAskBlockView(part: part, id: "turn.\(turn.id).\(i)", lead: i == 0, proof: proof?.id,
                                     isRunning: turn.isRunning, isHealing: session.healingTurnIDs.contains(turn.id),
                                     isFresh: isFresh && i == shown.count - 1,
                                     open: { owner.openSegment(turn, index: part.segment) }) { source, message in
                        session.healMermaidIfNeeded(turnID: turn.id, brokenSource: source, errorMessage: message)
                    }
                    .equatable()
                }
                .environment(\.openURL, OpenURLAction { url in
                    guard let id = MiniBoxKnowledgeLink.id(from: url) else { return .systemAction }
                    window.isDrawerOpen = false
                    sourceProblem = false
                    proof = turn.assistantReadings.lazy.flatMap(\.items).first { $0.id == id }
                    loading = proof == nil ? url : nil
                    return .handled
                })
                if preview.more {
                    Button {
                        if folded { expanded.insert(turn.id) } else { expanded.remove(turn.id) }
                    } label: {
                        let label = Text(verbatim: folded ? L("Ver resposta completa") : L("Mostrar menos"))
                        VetoText(label, role: .secondary, id: "expand.\(turn.id)").frame(minHeight: 44)
                    }.buttonStyle(VetoPress()).foregroundStyle(VetoTrace.palette(scheme).focus.color)
                }
            }
        }
    }

    private func content(_ turn: PrismConversationTurn) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            question(turn)
            if !turn.webSources.isEmpty { VetoAskSources(sources: turn.webSources, id: "\(turn.id)") }
            if !turn.thinkingText.isEmpty { VetoAskThinking(turn: turn) }
            if !turn.markdown.isEmpty { written(turn) }
            if !turn.assistantReadings.isEmpty && !turn.isRunning { consultations(turn) }
            if turn.isRunning {
                let status = owner.isAssistant && !turn.steps.isEmpty
                    ? (turn.markdown.isEmpty ? (turn.steps.last ?? L("Lendo")) + "…" : L("Escrevendo…"))
                    : owner.isStreamingJSON(turn) ? L("Separando o que importa…")
                    : (turn.status.isEmpty ? (turn.steps.last ?? L("Lendo")) + "…" : turn.status)
                if !owner.isAssistant {
                    ForEach(Array(turn.steps.dropLast().enumerated()), id: \.offset) { i, step in
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark").foregroundStyle(VetoTrace.palette(scheme).focus.color)
                            VetoText(step, role: .secondary, id: "step.\(turn.id).\(i)")
                        }.foregroundStyle(VetoTrace.palette(scheme).quiet.color)
                    }
                }
                VetoBusy(status, id: "busy.\(turn.id)", speed: VetoSpeedLabel(turn.speed))
                // The answer takes the place of these lines.
                if turn.markdown.isEmpty { VetoGhostLines(3).padding(.top, 6) }
            }
            if let error = turn.error {
                VetoText(L("A resposta parou no meio"), role: .title, id: "error.\(turn.id)")
                VetoText(error, role: .body, id: "reason.\(turn.id)")
                if turn.slackNeedsSettingsAction {
                    VetoToolButton(symbol: "gearshape", name: L("Configurar o Slack"), label: L("Configurar o Slack")) { MiniBoxSlackTokenStore.requestOpenSettings() }
                } else {
                    VetoToolButton(symbol: "cpu", name: L("Trocar o modelo"), shortcut: "⌘M", label: L("Trocar o modelo")) { window.showModelSwitcherPopover = true }
                }
            }
            if let notice = turn.fallbackNotice {
                VetoText(notice, role: .secondary, id: "fallback.\(turn.id)")
                    .foregroundStyle(VetoTrace.palette(scheme).quiet.color).textSelection(.enabled)
            }
            if !turn.isRunning, !turn.markdown.isEmpty {
                VetoAskTurnTools(owner: owner, turn: turn, isLatest: turn.id == session.turns.last?.id)
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error = owner.voiceController.state.errorMessage { VetoText(error, role: .caption, id: "voice") }
            ScrollViewReader { reader in
                VetoScroll("answer") {
                    VStack(alignment: .leading, spacing: 14) {
                        if session.turns.isEmpty {
                            VetoText(L("O que você quer saber?"), role: .phrase, id: "empty")
                            // A conversation about a source starts from its text, and an anonymous one shows nothing of the past.
                            if !session.hasSource, !owner.isAssistant { VetoAskStart(owner: owner, window: window, showsRecent: !session.isEphemeral) }
                        }
                        ForEach(session.turns) { turn in
                            content(turn)
                                .background { if turn.id == session.turns.last?.id { VetoFollowTail(follower) } }
                                // A new question goes to the top, and its answer fills the space below without moving anything.
                                .frame(maxWidth: .infinity, minHeight: session.turns.count > 1 && turn.id == session.turns.last?.id ? room : nil, alignment: .topLeading)
                                .id(turn.id)
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
                .overlay(alignment: .bottomTrailing) { VetoFollowPill(follower, isWriting: session.isRunning) }
                .overlay(alignment: .bottom) { VetoAskCommands(owner: owner) }
                .onChange(of: window.focusTurn) {
                    if let focus = window.focusTurn {
                        reader.scrollTo(focus.turn, anchor: .top)
                        window.focusTurn = nil
                    }
                }
                .onChange(of: session.turns.last?.id) {
                    guard let last = session.turns.last, window.focusTurn == nil else { return }
                    if last.isRunning { follower.goToEnd() } else { reader.scrollTo(last.id, anchor: .top) }
                }
                .onChange(of: session.turns.last?.isRunning == true, initial: true) { _, isWriting in
                    follower.isStill = motion.animation == nil
                    follower.write(isWriting)
                }
                .onDisappear { follower.detach() }
            }
            VetoAskComposer(owner: owner, focus: focus, window: window)
        }
        .frame(maxWidth: 1024 * min(1.25, metrics.text))
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var place: some View {
        if conversations {
            VetoText(L("Conversas"), role: .title, id: "list")
            ForEach(ChatGroup.make(from: owner.chat, window: window, calm: true)) { group in
                VetoText(group.title, role: .caption, id: "day." + group.title)
                ForEach(group.rows) { row in
                    Button { _ = owner.chat.open(row.id, in: window); window.isDrawerOpen = false } label: {
                        let label = Text(verbatim: row.title)
                        VetoText(label, role: .item, id: row.id.uuidString).frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
            }
        } else if let proof {
            VetoText(proof.title, role: .title, id: proof.id)
            if let origin = MiniBoxKnowledge.shared.sources.first(where: { $0.id == proof.source }) {
                VetoQuote(proof.text, origin: origin.name)
                Button { MiniBoxKnowledge.shared.open(proof.id) } label: {
                    let label = Text(L("Abrir a origem"))
                    VetoText(label, role: .secondary, id: "open").frame(minHeight: 44)
                }.buttonStyle(.plain)
            } else {
                VetoQuote(proof.text, origin: proof.source + " · " + AssistantSources.when(proof.date))
            }
        } else if loading != nil || sourceProblem {
            if sourceProblem {
                VetoText(L("Não achei a origem."), role: .title, id: "source")
            } else {
                VetoBusy(L("Lendo a origem…"), role: .title, id: "source")
                VetoGhostLines(4)
            }
        } else if session.hasSource {
            VetoText(session.contextReference?.title ?? session.ingested.sourceAppName, role: .title, id: "context")
            VetoQuote(session.ingested.text, origin: session.ingested.sourceAppName)
        } else {
            VetoText(session.isEphemeral ? L("Não fica no histórico") : L("De onde veio"), role: .title, id: "help.title")
            VetoText(session.isEphemeral ? L("Esta conversa some ao fechar.") : L("Selecione uma origem sublinhada na resposta para ler o trecho aqui."), role: .body, id: "help")
        }
    }

    var body: some View {
        Group {
            if owner.isAssistant && !usingAssistant {
                VetoAssistantSheet(assistant: assistant, close: close) { request in
                    if let request {
                        owner.chat.openInMain(MiniBoxChatContext(id: "veto:radar:" + request.id, sourceAppID: "radar",
                                                                 sourceItemID: request.id, kind: .other, title: request.title, body: request.body))
                    } else { usingAssistant = true }
                }
            } else {
                VetoSheet(.cheia, header: header, footer: footer, singleColumn: !conversations && !onSource && !session.hasSource) { _ in composer } place: { _ in
                    VetoProofPlace(count: 0, selected: nil) { _ in place }
                }
            }
        }
        .task(id: owner.isAssistant ? window.commandFocusTrigger : nil) {
            usingAssistant = false
            assistant = nil
            if owner.isAssistant {
                let reading = await VetoAssistant.read()
                guard !Task.isCancelled else { return }
                assistant = reading
                if reading == nil { usingAssistant = true }
            }
        }
        .onChange(of: session.sessionID) {
            expanded.removeAll()
            proof = nil
            loading = nil
            sourceProblem = false
        }
        .task(id: loading) {
            guard let url = loading else { return }
            let result = await VetoAskAnswer.source(url)
            guard !Task.isCancelled else { return }
            proof = result
            sourceProblem = result == nil
            loading = nil
        }
        .onExitCommand(perform: close)
    }
}
