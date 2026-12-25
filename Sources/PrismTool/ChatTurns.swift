import AppKit
import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

private typealias Calm = MiniBoxTheme.Calm

struct PrismThinkingDrawer: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let turn: PrismConversationTurn
    var calm = false
    @State private var expanded = false
    private var active: Bool { turn.isRunning && turn.thinkingDurationMs == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            Button { expanded.toggle() } label: {
                HStack(spacing: metrics.space(8)) {
                    if active {
                        TimelineView(.periodic(from: .now, by: 0.1)) { time in
                            Circle().fill(calm ? Calm.accentInk.color : prismAccent).frame(width: 7, height: 7)
                                .opacity(reduceMotion ? 1 : 0.7 + 0.3 * sin(time.date.timeIntervalSinceReferenceDate * 5))
                            Text(L("Pensando… (\(seconds(PrismHarnessRunner.elapsedMs(since: turn.thinkingStarted ?? .now))))"))
                        }
                    } else {
                        Image(systemName: "sparkles")
                        Text(L("Raciocínio · \(seconds(turn.thinkingDurationMs ?? 0)) · \(grouped: turn.thinkingText.split(whereSeparator: \.isWhitespace).count) palavras"))
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").imageScale(.small)
                }
                .font(calm ? metrics.font(Calm.caption) : metrics.font(.caption).weight(.medium)).monospacedDigit()
                .foregroundStyle(calm ? Calm.tertiary.color : MiniBoxTheme.Obsidian.muted)
                .padding(.horizontal, metrics.space(12)).padding(.vertical, metrics.space(4))
                .frame(minHeight: metrics.controlHeight(24))
                .background { if !calm { Capsule().fill(ChatStyle.hover).overlay(Capsule().strokeBorder(MiniBoxTheme.GlassShell.hairline)) } }
                .contentShape(calm ? AnyShape(Rectangle()) : AnyShape(Capsule()))
            }.buttonStyle(.plain)
            if expanded {
                ScrollView {
                    Text(verbatim: turn.thinkingText)
                        .font(calm ? metrics.font(Calm.body) : metrics.font(.callout))
                        .foregroundStyle(calm ? Calm.secondary.color : Color.secondary)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
                .frame(maxHeight: metrics.space(160))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, metrics.space(12)).overlay(alignment: .leading) {
                    if calm { Calm.hairline.color.frame(width: 2) }
                    else { Capsule().fill(prismAccent.opacity(0.5)).frame(width: 2) }
                }
            }
        }
        .onChange(of: active) { if !active { expanded = false } }
    }

    private func seconds(_ ms: Int) -> String {
        String(format: "%.1fs", Double(ms) / 1000).replacingOccurrences(of: ".", with: ",")
    }
}

/// A second question about the last answer.
struct PrismFollowUp: Identifiable {
    let title: String
    let tier: PrismTier
    let prompt: String
    var web = false
    var id: String { title }

    static let essentials = L("Só decisões, fatos e riscos")
    static let all = [
        PrismFollowUp(title: L("Conferir na web"), tier: .quickSummary,
                      prompt: "Verifique e atualize os pontos principais da conversa acima com fontes atuais da web. Destaque o que mudou e cite os links.", web: true),
        PrismFollowUp(title: L("Resumir em 3 pontos"), tier: .quickSummary,
                      prompt: "Reduza a resposta acima a no máximo 3 pontos práticos, sem enrolação, no mesmo idioma."),
        PrismFollowUp(title: essentials, tier: .quickSummary, prompt: """
            Strip all LLM fluff, filler, hedging, and preamble. Distill the core signal in the SAME language as the input and return ONLY a single fenced ```json block with this exact schema:
            ```json
            {
              "tldr": "One razor-sharp sentence (max 22 words)",
              "decisions": ["Concrete decision that actually requires the user's call"],
              "facts": ["Hard fact, number, date, or concrete change — zero filler"],
              "risks": ["Hidden risk, caveat, edge case, or blind spot buried in the content"]
            }
            ```
            Keep each array to 2–5 crisp, high-signal strings. Use an empty array [] only if genuinely nothing applies.
            """),
        PrismFollowUp(title: L("Lista de tarefas"), tier: .quickSummary,
                      prompt: "Extraia as tarefas concretas, os responsáveis (se houver) e as perguntas em aberto como uma lista de verificação curta."),
        PrismFollowUp(title: L("Comparar em uma tabela"), tier: .quickSummary,
                      prompt: "Compare as opções acima em uma tabela Markdown com critérios claros. Termine com a melhor escolha em uma frase."),
        PrismFollowUp(title: L("Aprofundar"), tier: .agentAction,
                      prompt: "Aprofunde a conversa acima: custos escondidos, casos extremos, números concretos e a recomendação prática mais clara."),
        PrismFollowUp(title: L("Traduzir PT ↔ EN"), tier: .quickSummary,
                      prompt: "Traduza a resposta acima: de português para inglês natural, ou de inglês para português do Brasil natural.")
    ]
}

extension ChatView {
    private var slackImageStudio: ((ChatAttachedImage) -> Void)? {
        guard chat.hasImageStudio else { return nil }
        return { openSlackImageInStudio($0) }
    }

    // MARK: - Original text

    var sourceDrawer: some View {
        let slackThreads = session.ingested.hasImage ? [] : MiniBoxSlackThreadDisplay.parse(from: session.ingested.text)
        let extraHeight: CGFloat = slackThreads.isEmpty ? 60 : 120
        return ScrollView {
            VStack(alignment: .leading, spacing: metrics.space(10)) {
                if !slackThreads.isEmpty {
                    ChatSlackThreadCard(
                        threads: slackThreads,
                        onCollapse: { withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) { session.showSourcePreview = false } },
                        framed: false,
                        calm: calm,
                        insight: session.slackInsights[session.sessionID],
                        isAnalyzingInsight: session.slackInsightsLoading.contains(session.sessionID),
                        isRefreshing: session.slackRefreshingTurnIDs.contains(session.sessionID),
                        isImageAttached: { session.isImageAttached(id: $0) },
                        onToggleImage: { session.toggleAttachedImage($0) },
                        onExpandImage: expandSlackImage,
                        onOpenImageStudio: slackImageStudio,
                        onRefresh: slackRefreshClosure(for: session.sessionID, threads: slackThreads)
                    )
                } else {
                    Text(sourceLabel).font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                    if let data = session.ingested.imagePNGData, let image = NSImage(data: data) {
                        // The picture at the column's full width, up to a reading height, never a thumbnail. The one
                        // "Expandir" at its corner, or a double click, opens it in the viewer at the whole screen.
                        let pixels = MiniBoxViewerItem.pixelSize(of: image)
                        let width = Self.inlinePictureWidth(pixels: pixels, column: readingWidth, maxHeight: metrics.space(ChatStyle.Thread.pictureHeight))
                        Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                            .frame(maxWidth: width)
                            .clipShape(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous))
                            .overlay(alignment: .topTrailing) {
                                MiniBoxExpandButton { openVisual(ChatVisualViewer.sourceImageID) }
                                    .padding(metrics.space(MiniBoxTheme.Space.s2))
                            }
                            .onTapGesture(count: 2) { openVisual(ChatVisualViewer.sourceImageID) }
                            .miniBoxIconLabel(name: sourceLabel, shortcut: L("clique duas vezes para ver em tela cheia"))
                    }
                    if session.hasOriginalSourceText {
                        Text(verbatim: session.ingested.text).font(metrics.font(.callout)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: readingWidth, alignment: .leading)
            .padding(.horizontal, metrics.space(16)).padding(.vertical, metrics.space(12))
            .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: metrics.space(ChatStyle.Thread.pictureHeight + extraHeight))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: pageWidth)
        // A rounded card like every other surface on the glass, never a full-width band.
        .background(MiniBoxGlassAwareFill(solid: ChatStyle.control, glass: MiniBoxTheme.GlassShell.card),
                    in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
            .strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75))
        // No gap of its own below: the page's top gap (pageGap) is the one space between the card and the page.
        .padding(.horizontal, metrics.space(ChatStyle.Thread.pageMargin))
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
    }

    // MARK: - Conversation

    @ViewBuilder
    var contentArea: some View {
        if session.turns.isEmpty {
            if calm {
                calmWelcome
            } else if !session.hasSource {
                welcome
            } else {
                if session.imageStudio != nil {
                    // The Estúdio's chat talks about the picture; it never triages it like a Radar card.
                    VStack(spacing: metrics.space(12)) {
                        Text(L("Pergunte sobre a imagem ou peça uma ideia de edição.")).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                            .multilineTextAlignment(.center)
                        Button(L("Descrever a imagem")) {
                            session.run(tier: .quickSummary, instruction: "Descreva esta imagem em poucas frases e diga o que daria para melhorar nela.",
                                        displayPrompt: L("Descrever a imagem"))
                        }.buttonStyle(ChatPrimaryButton())
                    }.font(metrics.font(.body)).miniBoxGlassTile(accent: prismAccent)
                } else if session.ingested.method == "Slack Thread" {
                    VStack(spacing: metrics.space(12)) {
                        Text(L("Thread do Slack pronto para conversar")).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                        slackDynamicActionsRow(
                            for: session.sessionID,
                            threads: MiniBoxSlackThreadDisplay.parse(from: session.ingested.text),
                            primaryFirst: true
                        )
                    }.font(metrics.font(.body)).miniBoxGlassTile(accent: prismAccent)
                } else {
                    VStack(spacing: metrics.space(12)) {
                        Text(L("Pronto para ler: ") + sourceLabel).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                        Button(L("Resumir")) { session.run(tier: .quickSummary, includeVault: true, queueIfBusy: true) }.buttonStyle(ChatPrimaryButton())
                    }.font(metrics.font(.body)).miniBoxGlassTile(accent: prismAccent)
                }
            }
        } else {
            let thread = PrismStickyScroll(anchor: "prism-thread-bottom", turn: session.turns.last, count: session.turns.count, focus: window.focusTurn,
                              pageWidth: pageWidth, calm: calm) {
                VStack(alignment: .leading, spacing: metrics.space(ChatStyle.Thread.turnGap)) {
                    ForEach(session.turns) { turn in
                        turnCard(turn, isLatest: turn.id == session.turns.last?.id)
                            .overlay { ChatTurnFocusRing(focus: window.focusTurn, turn: turn.id) }
                            .id(turn.id)
                    }
                }
                .frame(maxWidth: readingWidth, alignment: .leading)
                .padding(.horizontal, metrics.space(ChatStyle.Thread.pageInset))
                .padding(.top, calm ? 22 : metrics.space(ChatStyle.Thread.pageInset))
                .padding(.bottom, metrics.space(ChatStyle.Thread.pageInset))
                // The page keeps its margin from the list and the window edge in a narrow window, like the composer.
                .padding(.horizontal, metrics.space(ChatStyle.Thread.pageMargin))
                .frame(maxWidth: .infinity)
            }
            if calm {
                thread.id(session.sessionID).calmAnimation(MiniBoxTheme.Motion.fade, value: session.turns.count)
            } else {
                // Keep the glass page and its outer gap together so text never scrolls above it.
                thread.background { threadPage }
                    .padding(.top, metrics.space(ChatStyle.Thread.pageGap))
            }
        }
    }

    /// One page under the whole conversation on the glass, so every answer reads on the same surface. A standalone
    /// window paints nothing here: its solid canvas is already the page.
    private var threadPage: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
        return shape.fill(MiniBoxGlassAwareFill(solid: .clear, glass: MiniBoxTheme.GlassShell.card))
            .overlay { if isGlassShell { shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75) } }
            .frame(maxWidth: pageWidth)
            .padding(.horizontal, metrics.space(ChatStyle.Thread.pageMargin))
            .frame(maxWidth: .infinity)
    }

    /// The greeting above the field.
    private var welcome: some View {
        VStack(spacing: metrics.space(10)) {
            // The greeting's glyph heads its words and grows with them, once: metrics.font already carries the text
            // scale (it was font(icon(26)), text × density, 51 pt at 1.44× XL over a 32 pt title).
            Image(systemName: session.isEphemeral ? "theatermasks.fill" : "bubble.left.fill")
                .font(metrics.font(26)).foregroundStyle(session.isEphemeral ? PrismChatMode.web.color : prismAccent)
            Text(session.isEphemeral ? L("Conversa anônima") : L("O que você quer saber?"))
                .font(metrics.font(22, weight: .semibold)).foregroundStyle(MiniBoxTheme.Obsidian.ink).multilineTextAlignment(.center)
            if let folder = session.workspaceDisplayName {
                // The folder this chat reads, in words, with what the AI may do there.
                Label(L("Na pasta \(folder) · \(session.isFullPowerWorkspaceActive ? L("pode editar") : L("só leitura"))"), systemImage: "folder.fill")
                    .font(metrics.font(.callout)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
            }
        }
        // One quiet card for the whole greeting, only on glass where the desktop shows through. Before, each line had
        // its own plate and read as highlighted text.
        .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s5)).padding(.vertical, metrics.space(MiniBoxTheme.Space.s4))
        .background {
            RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
                .fill(MiniBoxGlassAwareFill(solid: .clear, glass: MiniBoxTheme.GlassShell.card))
        }
        .padding(metrics.space(16))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    /// One turn, in reading order: the question as a bubble on the right, then the answer as plain text under it.
    func turnCard(_ turn: PrismConversationTurn, isLatest: Bool) -> some View {
        let segments = turn.segments
        let plain = segments.allSatisfy { if case .prose = $0 { true } else { false } }
        let shape = RoundedRectangle(cornerRadius: calm ? Calm.panelRadius : metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)

        return VStack(alignment: .leading, spacing: metrics.space(calm ? 24 : ChatStyle.Thread.answerGap)) {
            let slackSplit = (turn.displayPrompt ?? turn.prompt).map { MiniBoxSlackThreadDisplay.splitTurnDisplay($0) }
                ?? (threads: [], userQuestion: nil)

            if let visiblePrompt = turn.displayPrompt ?? turn.prompt {
                if !slackSplit.threads.isEmpty {
                    slackCard(slackSplit.threads, turn: turn)
                    if let userQuestion = slackSplit.userQuestion, !userQuestion.isEmpty {
                        promptBubble(
                            text: userQuestion,
                            segments: PrismRichMarkdownParser.parse(userQuestion, isRunning: false),
                            turn: turn,
                            shape: shape
                        )
                    }
                } else {
                    if calm, turn.id == session.turns.first?.id, let reference = session.contextReference {
                        calmContext(reference).padding(.bottom, -metrics.space(16))
                    }
                    promptBubble(
                        text: visiblePrompt,
                        segments: turn.promptSegments,
                        turn: turn,
                        shape: shape
                    )
                }
            }

            if turn.isSlackContextCardOnly {
                if isLatest {
                    slackDynamicActionsRow(for: turn.id, threads: slackSplit.threads, primaryFirst: false)
                }
            } else {
                response(turn, isLatest: isLatest, plain: plain)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering { hoveredTurnID = turn.id } else if hoveredTurnID == turn.id { hoveredTurnID = nil }
        }
    }

    func slackCard(_ threads: [MiniBoxSlackThreadDisplay], turn: PrismConversationTurn) -> some View {
        ChatSlackThreadCard(
            threads: threads,
            framed: true,
            calm: calm,
            insight: session.slackInsights[turn.id],
            isAnalyzingInsight: session.slackInsightsLoading.contains(turn.id),
            isRefreshing: session.slackRefreshingTurnIDs.contains(turn.id),
            isImageAttached: { session.isImageAttached(id: $0) },
            onToggleImage: { session.toggleAttachedImage($0) },
            onExpandImage: expandSlackImage,
            onOpenImageStudio: slackImageStudio,
            onRefresh: slackRefreshClosure(for: turn.id, threads: threads)
        )
    }

    private func promptBubble(
        text: String,
        segments: [PrismMarkdownSegment],
        turn: PrismConversationTurn,
        shape: RoundedRectangle
    ) -> some View {
        let rich = segments.contains(where: { if case .prose = $0 { false } else { true } })
            || ChatInputNormalizer.hasMarkdownFormatting(text)
        return ChatBubbleRow(indent: metrics.space(ChatStyle.Thread.bubbleIndent)) {
            Group {
                if rich {
                    PrismRichMarkdownView(
                        segments: segments,
                        isRunning: false,
                        calm: calm,
                        onStudio: { openSegment(turn, index: $0, inPrompt: true) }
                    )
                } else {
                    Text(verbatim: text)
                        .font(calm ? metrics.font(Calm.body) : metrics.font(.body))
                        .foregroundStyle(calm ? Calm.primary.color : MiniBoxTheme.Obsidian.ink)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, metrics.space(calm ? 17 : MiniBoxTheme.Space.s4))
            .padding(.vertical, metrics.space(calm ? 13 : MiniBoxTheme.Space.s2))
            .background(
                calm ? Calm.raised.color : isGlassShell ? MiniBoxTheme.GlassShell.selected : (session.isEphemeral ? PrismChatMode.web.color : prismAccent).opacity(0.15),
                in: shape
            )
            .overlay(shape.strokeBorder(calm ? .clear : MiniBoxTheme.GlassShell.hairline))
            .contextMenu { if calm { editQuestion(turn) } }
        }
    }

    @ViewBuilder
    func slackDynamicActionsRow(
        for keyID: UUID,
        threads: [MiniBoxSlackThreadDisplay],
        primaryFirst: Bool
    ) -> some View {
        let hasImages = threads.flatMap(\.messages).flatMap(\.files).contains { $0.isImage && $0.downloadURL != nil }
        let channelName = threads.first?.channelName ?? "#slack"
        let actions = session.slackInsights[keyID]?.actions
            ?? MiniBoxSlackIntelligenceEngine.fallbackInsight(hasImages: hasImages, channelName: channelName).actions

        FlowWrapRow(spacing: metrics.space(8), alignment: primaryFirst ? .center : .leading) {
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                if calm {
                    Button {
                        performSlackDynamicAction(action, threads: threads)
                    } label: {
                        Label(action.title, systemImage: action.symbolName)
                            .lineLimit(1)
                    }
                    .buttonStyle(CalmChatButton())
                    .padding(.horizontal, metrics.space(4))
                } else if index == 0 {
                    Button {
                        performSlackDynamicAction(action, threads: threads)
                    } label: {
                        Label(action.title, systemImage: action.symbolName)
                            .lineLimit(1)
                    }
                    .buttonStyle(ChatPrimaryButton())
                } else {
                    Button {
                        performSlackDynamicAction(action, threads: threads)
                    } label: {
                        Label(action.title, systemImage: action.symbolName)
                            .lineLimit(1)
                    }
                    .buttonStyle(ChatActionButton())
                }
            }
        }
        .font(calm ? metrics.font(Calm.caption) : metrics.font(.callout))
        .foregroundStyle(calm ? Calm.accentInk.color : MiniBoxTheme.Obsidian.ink)
    }

    @ViewBuilder
    var attachedImagesStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: metrics.space(8)) {
                ForEach(session.attachedImages) { attached in
                    HStack(spacing: metrics.space(6)) {
                        Button {
                            expandSlackImage(attached)
                        } label: {
                            HStack(spacing: metrics.space(6)) {
                                if let nsImage = NSImage(data: attached.pngData) {
                                    Image(nsImage: nsImage)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: metrics.controlHeight(26), height: metrics.controlHeight(26))
                                        .clipShape(RoundedRectangle(cornerRadius: Calm.smallRadius, style: .continuous))
                                } else {
                                    Image(systemName: "photo")
                                        .font(metrics.iconFont(12, weight: .medium))
                                        .foregroundStyle(Calm.accentInk.color)
                                        .frame(width: metrics.controlHeight(26), height: metrics.controlHeight(26))
                                }
                                Text(attached.label)
                                    .font(metrics.font(12, weight: .medium))
                                    .foregroundStyle(calm ? Calm.primary.color : MiniBoxTheme.Obsidian.ink)
                                    .lineLimit(1)
                                    .frame(maxWidth: metrics.space(140), alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)

                        Button {
                            session.removeAttachedImage(id: attached.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(metrics.iconFont(12, weight: .medium))
                                .foregroundStyle(calm ? Calm.tertiary.color : MiniBoxTheme.Obsidian.muted)
                        }
                        .buttonStyle(.plain)
                        .miniBoxIconLabel(name: L("Remover \(attached.label)"))
                    }
                    .padding(.leading, metrics.space(5))
                    .padding(.trailing, metrics.space(8))
                    .padding(.vertical, metrics.space(4))
                    .background(
                        MiniBoxGlassAwareFill(solid: ChatStyle.control, glass: MiniBoxTheme.GlassShell.card),
                        in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
                            .strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75)
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func slackRefreshClosure(for keyID: UUID, threads: [MiniBoxSlackThreadDisplay]) -> (() -> Void)? {
        let links = threads.compactMap(\.linkURL).compactMap { MiniBoxSlackLink.parse($0.absoluteString) }
        guard !links.isEmpty else { return nil }
        return {
            session.refreshSlackTurn(turnID: keyID, links: links)
        }
    }

    func expandSlackImage(_ image: ChatAttachedImage) {
        ChatVisualViewer.presentImage(
            pngData: image.pngData,
            id: image.id,
            title: image.label,
            scale: metrics,
            from: window.host
        ) { followUp in
            session.attachImage(image)
            session.run(
                tier: session.chatMode.routingTier,
                instruction: followUp,
                displayPrompt: followUp,
                includeVault: true,
                queueIfBusy: true
            )
        }
    }

    private func openSlackImageInStudio(_ image: ChatAttachedImage) {
        _ = session.openImageStudio(with: MiniBoxImageStudioHandoff(imagePNGData: image.pngData, sourceLabel: image.label))
    }

    private func performSlackDynamicAction(_ action: MiniBoxSlackDynamicAction, threads: [MiniBoxSlackThreadDisplay]) {
        let imageFiles = threads.flatMap(\.messages).flatMap(\.files).filter { $0.isImage && $0.downloadURL != nil }
        let primaryChannel = threads.first?.channelName ?? "Slack"

        Task { @MainActor in
            if action.needsImages && !imageFiles.isEmpty {
                var loadedAny = false
                for file in imageFiles {
                    if session.isImageAttached(id: file.id) {
                        loadedAny = true
                        continue
                    }
                    guard session.attachedImages.count < 4, let url = file.downloadURL else { continue }
                    if let cached = await MiniBoxSlackImageCache.shared.image(for: url.absoluteString) {
                        session.attachImage(ChatAttachedImage(
                            id: file.id,
                            label: file.name,
                            pngData: cached.pngData,
                            pixelSize: CGSize(width: cached.pixelWidth, height: cached.pixelHeight),
                            sourceChannel: primaryChannel
                        ))
                        loadedAny = true
                    } else if let token = MiniBoxSlackTokenStore.shared.currentToken(),
                              let downloaded = try? await MiniBoxSlackClient.downloadImage(from: url, token: token) {
                        session.attachImage(ChatAttachedImage(
                            id: file.id,
                            label: file.name,
                            pngData: downloaded.pngData,
                            pixelSize: CGSize(width: downloaded.pixelWidth, height: downloaded.pixelHeight),
                            sourceChannel: primaryChannel
                        ))
                        loadedAny = true
                    }
                }
                if !loadedAny && !session.ingested.hasImage {
                    ToastHUD.shared.show(
                        title: L("Foto do Slack indisponível"),
                        subtitle: L("Confira a permissão files:read do token; analisando o texto"),
                        symbolName: "photo",
                        accent: MiniBoxTheme.signalAmber
                    )
                }
            }

            switch action.kind {
            case .createTask:
                let cleanSource = MiniBoxSlackClient.stripPrivateFileURLs(from: session.ingested.text)
                let taskRawText = cleanSource.isEmpty
                    ? "Slack \(primaryChannel): \(action.prompt)"
                    : "Origem: Slack \(primaryChannel)\nFoco sugerido: \(action.prompt)\n\n\(cleanSource)"
                let targetImageData = action.needsImages
                    ? (imageFiles.compactMap { file in session.attachedImages.first(where: { $0.id == file.id })?.pngData }.first
                        ?? session.attachedImages.first?.pngData
                        ?? session.ingested.imagePNGData)
                    : nil
                if let targetImageData,
                   let nsImage = NSImage(data: targetImageData),
                   let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    MiniBoxTaskCaptureService.shared.captureFromImage(
                        cgImage,
                        source: .clipboard,
                        sourceAppName: primaryChannel,
                        hintText: taskRawText
                    )
                } else {
                    MiniBoxTaskCaptureService.shared.captureFromText(
                        taskRawText,
                        source: .clipboard,
                        sourceAppName: primaryChannel
                    )
                }
            case .replyDraft:
                let instruction = """
                \(action.prompt)

                Regra obrigatória: mantenha o mesmo idioma e tom da conversa original no Slack, seja natural e direto (zero clichês de IA) e entregue somente o rascunho pronto para copiar e colar.
                """
                session.run(
                    tier: .quickSummary,
                    instruction: instruction,
                    displayPrompt: action.title,
                    includeVault: true,
                    queueIfBusy: true
                )
            case .ask:
                session.run(
                    tier: .quickSummary,
                    instruction: action.prompt,
                    displayPrompt: action.title,
                    includeVault: true,
                    queueIfBusy: true
                )
            }
        }
    }

    private func response(_ turn: PrismConversationTurn, isLatest: Bool, plain: Bool) -> some View {
        let segments = turn.segments
        let showByline = calm && turn.pendingSlackLinks.isEmpty && !turn.slackNeedsSettingsAction && turn.status != L("Na fila…")
        return VStack(alignment: .leading, spacing: metrics.space(ChatStyle.Thread.answerGap)) {
            if showByline { CalmChatByline(turn: turn) }
            if let error = turn.error, !turn.isInterrupted {
                if calm { calmFailure(error, turn) } else { failure(error, turn) }
            } else {
                if !turn.webSources.isEmpty { sources(turn.webSources) }
                if turn.isRunning, !turn.steps.isEmpty { steps(turn) }
                // A finished summary stands alone. The reasoning is there to follow along, or in the full text.
                if !turn.thinkingText.isEmpty, turn.isRunning || readingMode == .classic || turn.calmBrief == nil {
                    PrismThinkingDrawer(turn: turn, calm: calm)
                }
                if turn.isRunning && ((turn.markdown.isEmpty && turn.thinkingText.isEmpty) || isStreamingJSON(turn)) {
                    // The live step already says what happens, so the status shows only when it adds something.
                    if isStreamingJSON(turn) || turn.steps.last.map({ $0 + "…" }) != turn.status {
                        HStack(spacing: metrics.space(9)) {
                            ProgressView().controlSize(.small)
                            Text(isStreamingJSON(turn) ? L("Separando o que importa…")
                                 : turn.status == L("Na fila…") ? L("Na fila — responde assim que a anterior terminar")
                                 : turn.status.isEmpty ? L("Pensando…") : turn.status)
                                .font(calm ? metrics.font(Calm.caption) : metrics.font(.callout)).foregroundStyle(calm ? Calm.tertiary.color : MiniBoxTheme.Obsidian.muted)
                        }
                    }
                } else if !turn.isRunning, plain, let report = turn.deSlopReport {
                    PrismDeSlopView(report: report)
                } else if !turn.isRunning, readingMode != .classic, plain, session.imageStudio == nil, let brief = turn.calmBrief {
                    PrismCalmBriefView(brief: brief, mode: readingMode, accent: calm ? Calm.accentInk.color : prismAccent)
                } else {
                    PrismRichMarkdownView(segments: segments, isRunning: turn.isRunning,
                                          isHealing: session.healingTurnIDs.contains(turn.id), calm: calm,
                                          onStudio: { openSegment(turn, index: $0) }) { source, message in
                        session.healMermaidIfNeeded(turnID: turn.id, brokenSource: source, errorMessage: message)
                    }
                }
                if let notice = turn.fallbackNotice {
                    Text(notice).font(calm ? metrics.font(Calm.caption) : metrics.font(.caption)).foregroundStyle(calm ? Calm.warning.color : MiniBoxTheme.signalAmber)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if turn.isInterrupted { retryButton(L("Interrompido. Tentar de novo"), turn) }
                if let history = visualLensHistories[turn.id], !turn.isRunning {
                    MiniBoxVisualCanvasView(
                        spec: history.current.spec,
                        document: history.current.document,
                        activeLens: history.current.activeLens,
                        canUndoReframe: history.canUndo,
                        isTheaterMode: false,
                        accent: prismAccent,
                        onSelectLens: { lens in
                            var updated = history
                            updated.selectLens(lens)
                            visualLensHistories[turn.id] = updated
                        },
                        onUndoReframe: {
                            var updated = history
                            _ = updated.undo()
                            visualLensHistories[turn.id] = updated
                        },
                        onToggleTheater: {
                            let title = (turn.displayPrompt ?? turn.prompt ?? L("Síntese visual"))
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            MiniBoxVisualTheaterWindowController.shared.open(
                                sessionKey: turn.id,
                                title: title.isEmpty ? L("Síntese visual") : title,
                                initialHistory: history,
                                accent: prismAccent,
                                scale: metrics,
                                onUpdateHistory: { updated in
                                    visualLensHistories[turn.id] = updated
                                },
                                onAskFollowUp: { excerpt in
                                    let quote = L("Sobre este trecho: \"\(excerpt)\" — ")
                                    session.commandText = session.commandText.isEmpty ? quote : (session.commandText + "\n" + quote)
                                    isCommandFocused = true
                                }
                            )
                        },
                        onAskFollowUp: { excerpt in
                            let quote = L("Sobre este trecho: \"\(excerpt)\" — ")
                            session.commandText = session.commandText.isEmpty ? quote : (session.commandText + "\n" + quote)
                            isCommandFocused = true
                        }
                    )
                }
                if !turn.isRunning && !turn.markdown.isEmpty {
                    answerActions(turn, isLatest: isLatest, isHovered: hoveredTurnID == turn.id)
                }
            }
        }
    }

    private func failure(_ message: String, _ turn: PrismConversationTurn) -> some View {
        let token = MiniBoxTheme.actionToken(for: .destructive)
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            Label(L("Não consegui responder"), systemImage: "exclamationmark.triangle.fill")
                .font(metrics.font(.headline)).foregroundStyle(token.foregroundColor)
            Text(message).font(metrics.font(.body)).foregroundStyle(MiniBoxTheme.Obsidian.ink).lineSpacing(3)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: metrics.space(8)) {
                Button { session.retryTurn(turn) } label: { Label(L("Tentar de novo"), systemImage: "arrow.clockwise") }
                    .buttonStyle(ChatPrimaryButton()).disabled(session.isRunning && turn.pendingSlackLinks.isEmpty)
                if turn.slackNeedsSettingsAction {
                    Button(L("Configurar Slack")) { MiniBoxSlackTokenStore.requestOpenSettings() }.buttonStyle(ChatActionButton())
                } else {
                    Button(L("Trocar modelo")) { window.showModelSwitcherPopover = true }.buttonStyle(ChatActionButton()).help("⌘M")
                }
            }
        }
        .padding(metrics.space(16)).frame(maxWidth: .infinity, alignment: .leading)
        .background(token.backgroundColor, in: shape).overlay(shape.strokeBorder(token.borderColor))
    }

    func retryButton(_ title: String, _ turn: PrismConversationTurn) -> some View {
        Button { session.retryTurn(turn) } label: { Label(title, systemImage: "arrow.clockwise") }
            .buttonStyle(ChatPressStyle()).font(metrics.font(.callout).weight(.semibold)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
            .disabled(session.isRunning)
    }

    /// The user sees each search and each page while it happens.
    func steps(_ turn: PrismConversationTurn) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            ForEach(Array(turn.steps.enumerated()), id: \.offset) { index, step in
                let isLive = index == turn.steps.count - 1 && turn.markdown.isEmpty && turn.thinkingText.isEmpty
                Label(step, systemImage: step.hasPrefix(L("Lendo")) ? "doc.text.magnifyingglass" : "globe.americas.fill")
                    .symbolEffect(.pulse, isActive: isLive && !reduceMotion)
                    .foregroundStyle(calm ? (isLive ? Calm.accentInk.color : Calm.tertiary.color) : (isLive ? PrismChatMode.web.color : MiniBoxTheme.Obsidian.muted))
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .font(metrics.font(.callout)).lineLimit(1)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: turn.steps.count)
    }

    func sources(_ sources: [PrismWebSource]) -> some View {
        var seen = Set<String>()
        let sites = sources.filter { seen.insert($0.domain).inserted }
        return FlowWrapRow(spacing: metrics.space(8), alignment: .leading) {
            Text(L("Fontes")).foregroundStyle(calm ? Calm.tertiary.color : MiniBoxTheme.Obsidian.muted)
            ForEach(sites) { source in
                Button(source.domain) { if let url = URL(string: source.url) { NSWorkspace.shared.open(url) } }
                    .buttonStyle(ChatPressStyle()).underline().foregroundStyle(calm ? Calm.accentInk.color : MiniBoxTheme.Obsidian.ink).help(source.title + "\n" + source.url)
            }
        }.font(calm ? metrics.font(Calm.caption) : metrics.font(.caption))
    }

    /// What can be done with one answer. The MiniBox and the Veto chats draw the same list.
    func answerItems(_ turn: PrismConversationTurn) -> [ChatActionItem] {
        let text = turn.deSlopReport?.formattedMarkdown ?? turn.markdown
        let id = turn.id.uuidString
        var actions = [
            ChatActionItem(id: id + ".copy", symbol: "doc.on.doc", title: L("Copiar")) { copyText(text, title: L("Resposta copiada")) }
        ]
        if isGlassShell || calm {
            actions.append(ChatActionItem(id: id + ".detach", symbol: "rectangle.portrait.and.arrow.right",
                                          title: L("Destacar resposta na mesa")) {
                MiniBoxDesktopCard.show(id: turn.id, key: session.isEphemeral ? nil : "minibox.prism.answerFrame",
                                        title: session.isEphemeral ? L("Conversa anônima") : turn.displayPrompt ?? turn.prompt ?? "Chat",
                                        scale: metrics) {
                    if let report = turn.deSlopReport {
                        PrismDeSlopView(report: report)
                    } else {
                        PrismRichMarkdownView(segments: turn.segments, isRunning: false)
                    }
                }
            })
        }
        // A voice that cannot speak is hidden, never drawn as a dimmed speaker.
        if canListen {
            actions.append(ChatActionItem(id: id + ".listen", symbol: "speaker.wave.2", title: L("Ouvir"), color: PrismChatMode.web.color) { listen(text) })
        }
        actions.append(ChatActionItem(id: id + ".diagram", symbol: "wand.and.stars", title: L("Ver em diagrama"), color: PrismChatMode.visual.color,
                                      isDisabled: session.isRunning) { transform(.diagrama, text: text) })
        if text.count >= 140 {
            let isVisualOn = visualLensHistories[turn.id] != nil
            actions.append(.init(
                id: id + ".lenses",
                symbol: "square.grid.2x2",
                title: isVisualOn ? L("Ocultar lentes") : L("Lentes"),
                color: MiniBoxTheme.signalGreen,
                isOn: isVisualOn
            ) {
                if isVisualOn {
                    visualLensHistories.removeValue(forKey: turn.id)
                } else {
                    let title = (turn.displayPrompt ?? turn.prompt ?? L("Síntese visual")).trimmingCharacters(in: .whitespacesAndNewlines)
                    let compiled = VisualSceneCompiler.compileTier0(title: title, body: text)
                    visualLensHistories[turn.id] = VisualSceneReframeHistory(current: compiled)
                }
            })
        }
        if PrismChatArtifact.isLong(turn) {
            // The whole answer as text on the stage. "Expandir" names only a visual's viewer.
            actions.append(.init(id: id + ".aside", symbol: "doc.plaintext", title: L("Ler em página grande"), color: prismAccent,
                                 isOn: session.studioID == .document(turn.id)) { session.studioID = .document(turn.id) })
        }
        actions += [
            ChatActionItem(id: id + ".retry", symbol: "arrow.clockwise", title: L("Refazer"), isDisabled: session.isRunning) { session.retryTurn(turn) }
        ]
        // The Radar belongs to MiniBox. Without it here, a button that does nothing is worse than no button.
        if MiniBoxHandoff.shared.canBroadcastToTicker {
            actions.append(.init(id: id + ".radar", symbol: "dot.radiowaves.left.and.right", title: L("Mandar ao Radar"),
                                 color: MiniBoxTheme.PlaceAccent.radar.color) { sendTakeaway(turn) })
        }
        if !session.isEphemeral {
            actions.append(.init(id: id + ".memory", symbol: "bookmark", title: L("Salvar na memória"), color: PrismChatMode.deep.color) {
                guard let snippet = turn.extractMemorySnippet() else { return }
                session.addMemoryNote(snippet)
                ToastHUD.shared.show(title: L("Salvo na memória"), symbolName: "bookmark.fill", accent: prismAccent)
            })
        }
        return actions
    }

    func answerActions(_ turn: PrismConversationTurn, isLatest: Bool, isHovered: Bool) -> some View {
        let id = turn.id.uuidString
        let actions = answerItems(turn)
        // The Estúdio's chat shows every answer as plain chat text, so it has no reading modes.
        let reading = turn.calmBrief == nil || session.imageStudio != nil ? [] : PrismReadingMode.allCases.map { mode in
            ChatActionItem(id: id + mode.rawValue, symbol: mode.symbolName, title: mode.label, hint: mode.description,
                           color: PrismChatMode.deep.color, isOn: readingMode == mode, isExclusive: true, calmWhenOn: true) { readingModeRaw = mode.rawValue }
        }
        // Resting icons use the secondary text ink (muted), so every action passes 4.5:1 without hover.
        let restingColor = isHovered ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.muted
        return Group {
            if calm {
                calmActions(turn, items: actions, reading: reading, isLatest: isLatest)
            } else {
                legacyActions(turn, actions: actions, reading: reading, isLatest: isLatest, isHovered: isHovered, restingColor: restingColor)
            }
        }
    }

    private func legacyActions(_ turn: PrismConversationTurn, actions: [ChatActionItem], reading: [ChatActionItem],
                               isLatest: Bool, isHovered: Bool, restingColor: Color) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            // Wraps in a narrow column (the Estúdio's drawer) instead of pushing past its edge.
            FlowWrapRow(spacing: metrics.space(6), alignment: .leading) {
                // One icon per piece, so even the icons wrap at 1.44× in a 360 pt window. The reading modes stay
                // one bar: their selection glides between them.
                FlowWrapRow(spacing: metrics.space(2), alignment: .leading) {
                    ForEach(actions) { item in
                        ChatGhostActionBar(groups: [[item]], hovered: $window.hoveredTool, iconSize: 28, restingForeground: restingColor)
                    }
                }
                if !reading.isEmpty {
                    ChatGhostActionBar(groups: [reading], hovered: $window.hoveredTool, iconSize: 28, restingForeground: restingColor)
                        .padding(.leading, metrics.space(4))
                }
                if isLatest {
                    // A clean gap, not a rule, separates "Continuar" from the icon row.
                    followUps(restingColor: restingColor).padding(.leading, metrics.space(6))
                }
            }
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: isHovered)
            if isLatest, turn.fallbackNotice == nil, let timing = turn.metrics ?? turn.speedLabel {
                Text(timing).font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.faint).lineLimit(1)
            }
            if session.loadedFromCache, isLatest {
                Button { chat.show(chat.conversation(about: session.ingested, refresh: true), in: window) } label: {
                    Label(L("Resposta guardada. Refazer do zero"), systemImage: "bolt.fill")
                }.buttonStyle(ChatActionButton())
            }
        }
    }

    private func followUps(restingColor: Color) -> some View {
        ChatFollowUpMenuButton(
            items: PrismFollowUp.all,
            isDisabled: session.isRunning,
            restingColor: restingColor,
            onSelect: run
        )
    }

    func run(_ item: PrismFollowUp) {
        session.commandText = ""
        session.run(tier: item.tier, instruction: item.prompt, displayPrompt: item.title, useWebSearch: item.web, includeVault: true)
    }

    /// The raw JSON of a structured answer never shows on screen.
    func isStreamingJSON(_ turn: PrismConversationTurn) -> Bool {
        guard turn.displayPrompt == PrismFollowUp.essentials || (turn.prompt == nil && turn.tier == .quickSummary) else { return false }
        let text = turn.markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("{") || text.hasPrefix("```")
    }

}

private struct ChatFollowUpMenuButton: View {
    @Environment(\.miniboxScale) private var metrics
    let items: [PrismFollowUp]
    let isDisabled: Bool
    let restingColor: Color
    let onSelect: (PrismFollowUp) -> Void
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        Menu {
            ForEach(items) { item in Button(item.title) { onSelect(item) } }
        } label: {
            Label(L("Continuar"), systemImage: "arrow.turn.down.right")
                .font(metrics.font(.callout).weight(.medium))
                .foregroundStyle(isHovering ? MiniBoxTheme.Obsidian.ink : restingColor)
                .padding(.horizontal, metrics.space(8))
                .frame(minHeight: metrics.controlHeight(28))
                .background(isHovering ? ChatStyle.hover : .clear, in: shape)
                .contentShape(shape)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.38 : 1)
        .help(L("Uma segunda pergunta sobre esta resposta"))
        .accessibilityLabel(L("Continuar"))
        .accessibilityHint(L("Uma segunda pergunta sobre esta resposta"))
        .onHover { isHovering = $0 }
    }
}

/// The question bubble on the right of the column. It keeps up to `indent` free on its left, but never more than a
/// quarter of the column, so a narrow window at 1.44× text still gives the words most of the line.
struct ChatBubbleRow: Layout {
    var indent: CGFloat

    /// The room left of the bubble in a column `width` wide.
    static func indent(_ indent: CGFloat, column width: CGFloat) -> CGFloat { min(indent, (width * 0.25).rounded()) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let bubble = subviews.first else { return .zero }
        guard let width = proposal.width, width.isFinite else {
            let size = bubble.sizeThatFits(.unspecified)
            return CGSize(width: size.width + indent, height: size.height)
        }
        let size = bubble.sizeThatFits(.init(width: max(0, width - Self.indent(indent, column: width)), height: nil))
        return CGSize(width: width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let bubble = subviews.first else { return }
        let room = max(0, bounds.width - Self.indent(indent, column: bounds.width))
        let size = bubble.sizeThatFits(.init(width: room, height: nil))
        let width = min(size.width, room)
        bubble.place(at: CGPoint(x: bounds.maxX - width, y: bounds.minY), proposal: .init(width: width, height: size.height))
    }
}

/// The turn a search opened glows for a moment, so the eye finds the words.
struct ChatTurnFocusRing: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let focus: ChatTurnFocus?
    let turn: UUID
    @State private var isLit = false

    var body: some View {
        RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
            .strokeBorder(prismAccent.opacity(isLit ? 0.7 : 0), lineWidth: 1.5)
            .padding(-metrics.space(8))
            .allowsHitTesting(false)
            .task(id: focus?.token) {
                guard focus?.turn == turn else { isLit = false; return }
                isLit = true
                try? await Task.sleep(for: .milliseconds(1600))
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6)) { isLit = false }
            }
    }
}
