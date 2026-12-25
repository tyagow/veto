import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

private typealias Calm = MiniBoxTheme.Calm

struct CalmChatByline: View {
    let turn: PrismConversationTurn
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        HStack(spacing: metrics.space(8)) {
            Image(systemName: "waveform").foregroundStyle(Calm.accentInk.color).accessibilityHidden(true)
            Text("Veto").font(metrics.font(Calm.body, weight: Calm.emphasis)).foregroundStyle(Calm.primary.color)
            if let date = turn.startedAt {
                Text(date, format: .dateTime.hour().minute().locale(Locale(identifier: "pt_BR")))
                    .font(metrics.font(Calm.caption)).monospacedDigit().foregroundStyle(Calm.tertiary.color)
            }
        }
        .font(metrics.font(Calm.body))
    }
}

extension ChatView {
    var calmWelcome: some View {
        VStack(spacing: metrics.space(12)) {
            if isAssistant {
                AssistantWelcome(memory: .shared, ask: { session.run(tier: .quickSummary, instruction: $0, includeVault: true, queueIfBusy: true) }) { panel = .memory }
            } else if session.contextReference != nil {
                Text("O que você quer saber?").font(metrics.font(Calm.title, weight: Calm.emphasis))
            } else if session.imageStudio != nil {
                Text("Pergunte sobre a imagem ou peça uma ideia de edição.")
                Button("Descrever a imagem") {
                    session.run(tier: .quickSummary, instruction: "Descreva esta imagem em poucas frases e diga o que daria para melhorar nela.",
                                displayPrompt: "Descrever a imagem")
                }.buttonStyle(CalmChatButton())
            } else if session.ingested.method == "Slack Thread" {
                Text("Thread do Slack pronto para conversar")
                slackDynamicActionsRow(
                for: session.sessionID,
                threads: MiniBoxSlackThreadDisplay.parse(from: session.ingested.text),
                primaryFirst: true
            )
            } else if session.hasSource {
                Text("Pronto para ler: " + sourceLabel)
                Button("Resumir") { session.run(tier: .quickSummary, includeVault: true, queueIfBusy: true) }.buttonStyle(CalmChatButton())
            } else {
                Text(session.isEphemeral ? "Conversa anônima" : "O que você quer saber?")
                    .font(metrics.font(Calm.heading, weight: Calm.emphasis))
            }
            if !isAssistant, let folder = session.workspaceDisplayName {
                Button { panel = .folder } label: {
                    HStack(spacing: metrics.space(6)) {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(session.isFullPowerWorkspaceActive ? Calm.warning.color : Calm.accentInk.color)
                        Text("Na pasta \(folder) · \(session.isFullPowerWorkspaceActive ? "pode editar" : "só leitura")")
                        Image(systemName: "chevron.down").imageScale(.small)
                    }
                    .padding(.horizontal, metrics.space(8))
                    .font(metrics.font(Calm.caption)).foregroundStyle(Calm.secondary.color)
                }
                .buttonStyle(CalmChatButton())
                .help("Trocar pasta da conversa (⌘O)")
            }
        }
        .font(metrics.font(Calm.body)).foregroundStyle(Calm.primary.color)
        .multilineTextAlignment(.center).padding(metrics.space(16))
        .buttonStyle(CalmChatButton()).tint(Calm.accentInk.color)
    }

    @ViewBuilder func editQuestion(_ turn: PrismConversationTurn) -> some View {
        if let prompt = turn.displayPrompt ?? turn.prompt {
            Button("Editar pergunta", systemImage: "pencil") {
                session.commandText = prompt
                scheduleCommandFocus()
            }.disabled(session.isRunning || session.hasDraft).buttonStyle(CalmChatButton())
        }
    }

    func calmFailure(_ message: String, _ turn: PrismConversationTurn) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            Label(turn.slackNeedsSettingsAction || !turn.pendingSlackLinks.isEmpty ? "Não consegui ler do Slack" : "Não consegui responder",
                  systemImage: "exclamationmark.triangle").foregroundStyle(Calm.warning.color)
            Text(message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            FlowWrapRow(spacing: metrics.space(16), alignment: .leading) {
                Button("Tentar de novo") { session.retryTurn(turn) }
                    .disabled(session.isRunning && turn.pendingSlackLinks.isEmpty)
                    .buttonStyle(CalmChatButton())
                if turn.slackNeedsSettingsAction {
                    Button("Configurar Slack") { MiniBoxSlackTokenStore.requestOpenSettings() }.buttonStyle(CalmChatButton())
                } else {
                    Button("Trocar modelo") { window.showModelSwitcherPopover = true }.miniBoxIconLabel(name: "Trocar modelo", shortcut: "⌘M").buttonStyle(CalmChatButton())
                }
                editQuestion(turn)
            }
            .font(metrics.font(Calm.caption)).foregroundStyle(Calm.accentInk.color)
        }
        .font(metrics.font(Calm.body)).foregroundStyle(Calm.primary.color)
    }

    func calmActions(_ turn: PrismConversationTurn, items: [ChatActionItem], reading: [ChatActionItem], isLatest: Bool) -> some View {
        let primary = items.filter { $0.id.hasSuffix(".copy") || $0.id.hasSuffix(".listen") }
        return HStack(spacing: metrics.space(16)) {
            ForEach(primary) { item in
                Button(action: item.action) { Label(item.title, systemImage: item.symbol) }
                    .miniBoxIconLabel(name: item.helpText, shortcut: item.hint)
            }
            Menu {
                editQuestion(turn)
                calmMenuItems(items.filter { item in !primary.contains { $0.id == item.id } })
                if !reading.isEmpty { Menu("Leitura") { calmMenuItems(reading) } }
                if isLatest {
                    Menu("Continuar") {
                        ForEach(PrismFollowUp.all.filter { !session.isPrivateContext || !$0.web }) { item in
                            Button(item.title) { run(item) }
                        }
                    }.disabled(session.isRunning)
                    if session.loadedFromCache {
                        Button("Resposta guardada. Refazer do zero") {
                            chat.show(chat.conversation(about: session.ingested, refresh: true), in: window)
                        }.buttonStyle(.plain)
                    }
                    if turn.fallbackNotice == nil, let timing = turn.metrics ?? turn.speedLabel { Text(timing) }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: metrics.controlHeight(28))
            }
            .menuStyle(.button).menuIndicator(.hidden).miniBoxIconLabel(name: "Mais opções da resposta")
        }
        .buttonStyle(CalmChatButton()).font(metrics.font(Calm.caption)).foregroundStyle(Calm.tertiary.color)
    }
}

struct CalmChatTable: View {
    let data: [[String]]
    let source: String
    let expand: (() -> Void)?
    @Environment(\.miniboxScale) private var metrics
    @State private var hovering = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            grid
            ScrollView(.horizontal) { grid }.fixedSize(horizontal: false, vertical: true)
        }
        .textSelection(.enabled)
        .contextMenu { tools }
        .overlay(alignment: .topTrailing) {
            if hovering {
                Menu { tools } label: { Image(systemName: "ellipsis").padding(.horizontal, metrics.space(8)) }
                    .menuStyle(.button).buttonStyle(CalmChatButton()).menuIndicator(.hidden)
                    .foregroundStyle(Calm.primary.color).background(Calm.raised.color, in: RoundedRectangle(cornerRadius: Calm.smallRadius))
                    .miniBoxIconLabel(name: "Opções da tabela")
            }
        }
        .calmAnimation(MiniBoxTheme.Motion.hover, value: hovering)
        .onHover { hovering = $0 }
        .accessibilityActions { tools }
    }

    @ViewBuilder private var tools: some View {
        if let expand { Button("Abrir grande", action: expand).buttonStyle(.plain) }
        Button("Copiar tabela") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(source, forType: .string)
            ToastHUD.shared.show(title: "Copiado", symbolName: "doc.on.doc", accent: Calm.accentInk.color)
        }.buttonStyle(.plain)
    }

    private var grid: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(data.indices, id: \.self) { row in
                GridRow {
                    ForEach(data[row].indices, id: \.self) { column in
                        let value = data[row][column]
                        Text((try? AttributedString(markdown: value,
                            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(value))
                            .fixedSize().padding(.horizontal, metrics.space(12))
                            .frame(maxWidth: .infinity, alignment: column == data[row].count - 1 ? .trailing : .leading)
                    }
                }
                .font(metrics.font(row == 0 ? Calm.caption : Calm.body, weight: row == 0 ? Calm.emphasis : Calm.regular))
                .foregroundStyle(row == 0 ? Calm.tertiary.color : Calm.primary.color)
                .frame(minHeight: metrics.controlHeight(row == 0 ? Calm.rowHeight : 43))
                .background(row == 0 ? Calm.surface.color : .clear)
                .overlay(alignment: .bottom) { Calm.hairline.color.frame(height: 1) }
            }
        }
    }
}
