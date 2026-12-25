import MiniBoxCore
import SwiftUI

private typealias Calm = MiniBoxTheme.Calm

struct CalmChatButton: ButtonStyle {
    var selected = false
    @Environment(\.miniboxScale) private var metrics

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minHeight: metrics.controlHeight(28))
            .calmInteraction(pressed: configuration.isPressed, fill: selected ? Calm.rowSelected.color : .clear)
    }
}

struct CalmChatHeader: View {
    let chat: ChatCoordinator
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        let window = chat.main
        let session = window.session
        let save = session.isSessionPinned ? L("Remover de Salvas") : L("Salvar conversa")
        HStack(spacing: metrics.space(8)) {
            Text(session.displayTitle)
                .font(metrics.font(Calm.title, weight: Calm.emphasis)).foregroundStyle(Calm.primary.color)
                .lineLimit(1).help(session.displayTitle).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !session.isEphemeral {
                Button { chat.togglePin(session.sessionID) } label: {
                    Image(systemName: session.isSessionPinned ? "bookmark.fill" : "bookmark")
                        .frame(width: metrics.controlHeight(Calm.buttonHeight))
                }
                .disabled(session.turns.isEmpty && !session.hasSource && session.memory.isEmpty)
                .miniBoxIconLabel(name: save, side: .bottom)
            }
            Menu {
                Button(L("Nova conversa")) { chat.newChat(in: window) }.buttonStyle(.plain).help(L("Nova conversa (⌘N)"))
                Button(L("Conversa anônima")) { chat.openAnonymous(in: window) }.buttonStyle(.plain).help(L("Conversa anônima (⇧⌘N)"))
                Button(L("Buscar conversas")) { window.search.reset(); window.isSearchOpen = true }.buttonStyle(.plain).help(L("Buscar conversas (⌘F)"))
                if let reference = session.contextReference, MiniBoxChatSurface.shared.canOpen(reference) {
                    Button(L("Abrir a \(reference.kind.noun.lowercased())")) { MiniBoxChatSurface.shared.openSource(reference) }.buttonStyle(.plain)
                }
                if chat.removed != nil { Button(L("Desfazer exclusão"), action: chat.undoDelete).buttonStyle(.plain).help(L("Desfazer exclusão (⌘Z)")) }
                if session.isEphemeral {
                    Button(L("Encerrar e apagar"), role: .destructive, action: chat.endAnonymous).buttonStyle(.plain)
                } else if PrismSessionStore.shared.index.contains(where: { $0.id == session.sessionID }) {
                    Button(L("Apagar conversa"), role: .destructive) { chat.delete(session.sessionID) }.buttonStyle(.plain)
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: metrics.controlHeight(Calm.buttonHeight))
            }
            .menuStyle(.button).menuIndicator(.hidden).miniBoxIconLabel(name: L("Mais opções da conversa"), side: .bottom)
        }
        .font(metrics.font(Calm.body)).foregroundStyle(Calm.tertiary.color)
        .buttonStyle(CalmChatButton())
    }
}

struct CalmChatSidebar: View {
    let chat: ChatCoordinator
    @Environment(\.miniboxScale) private var metrics
    @State private var available: CGFloat?
    @State private var filter: ChatSidebarFilter = .all
    private var window: ChatWindowState { chat.main }

    var body: some View {
        TimelineView(.everyMinute) { tick in history(at: tick.date) }
    }

    private func history(at now: Date) -> some View {
        let groups = ChatGroup.make(from: chat, window: window, calm: true, now: now)
        let allRows = groups.flatMap(\.rows)
        let saved = allRows.filter(\.isPinned)
        let buckets = ChatSidebarFilter.folderBuckets(from: allRows)
        let noFolderCount = allRows.filter { $0.normalizedWorkspacePath == nil }.count
        let visible = ChatSidebarFilter.apply(filter, to: groups)
        let visibleIDs = visible.flatMap(\.rows).map(\.id)
        let showsFolderSubline: Bool = if case .folder = filter { false } else { true }

        return VStack(spacing: 0) {
            HStack {
                Text(L("Conversas")).font(metrics.font(Calm.caption, weight: Calm.emphasis)).foregroundStyle(Calm.tertiary.color).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { filter = .all; chat.newChat(in: window) } label: {
                    Image(systemName: "square.and.pencil").frame(width: metrics.controlHeight(Calm.buttonHeight))
                }.miniBoxIconLabel(name: L("Nova conversa"), shortcut: "⌘N", side: .bottom)
            }
            .padding(.leading, metrics.space(8)).frame(height: metrics.controlHeight(Calm.rowHeight))
            assistantButton
            Button {
                window.search.reset()
                window.isSearchOpen = true
            } label: {
                HStack(spacing: metrics.space(10)) {
                    Image(systemName: "magnifyingglass")
                    Text(L("Buscar conversas"))
                    Spacer(minLength: 0)
                }
                .font(metrics.font(Calm.caption)).foregroundStyle(Calm.secondary.color)
                .padding(.horizontal, metrics.space(11)).frame(minHeight: metrics.controlHeight(Calm.buttonHeight))
                .background(Calm.surface.color, in: RoundedRectangle(cornerRadius: Calm.rowRadius))
                .overlay(RoundedRectangle(cornerRadius: Calm.rowRadius).strokeBorder(Calm.hairline.color))
            }
            .accessibilityLabel(L("Buscar em todas as conversas")).help(L("Buscar em todas as conversas (⌘F)"))
            filterBar(savedCount: saved.count, buckets: buckets, noFolderCount: noFolderCount)
                .padding(.top, metrics.space(6))
                .padding(.bottom, metrics.space(2))
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let anonymous = chat.anonymous, filter == .all {
                            HStack {
                                Button { chat.openAnonymous(in: window) } label: {
                                    Label(anonymous.isRunning ? L("Respondendo…") : L("Anônima"), systemImage: "theatermasks")
                                }.help(L("Só na memória"))
                                Spacer(minLength: 0)
                                Button(action: chat.endAnonymous) { Image(systemName: "trash").frame(width: metrics.controlHeight(28)) }
                                    .miniBoxIconLabel(name: L("Encerrar e apagar"))
                            }.padding(.top, metrics.space(10))
                        }
                        if visible.flatMap(\.rows).isEmpty {
                            Text(emptyMessage(buckets: buckets))
                                .font(metrics.font(Calm.caption)).foregroundStyle(Calm.tertiary.color).padding(metrics.space(12))
                        } else {
                            ForEach(visible) { group in
                                Text(group.title).font(metrics.font(Calm.caption, weight: Calm.emphasis))
                                    .foregroundStyle(Calm.secondary.color).accessibilityAddTraits(.isHeader)
                                    .padding(.leading, metrics.space(10)).padding(.top, metrics.space(14)).padding(.bottom, metrics.space(6))
                                    .calmSidebarVisibility()
                                ForEach(group.rows) { row in
                                    CalmChatRow(chat: chat, row: row, showsFolder: showsFolderSubline) { path in
                                        filter = .folder(path)
                                    }
                                    .id(row.id)
                                    .transition(.opacity)
                                }
                            }
                        }
                    }
                }
                .calmAnimation(MiniBoxTheme.Motion.fade, value: visibleIDs)
                .onChange(of: window.session.sessionID) { _, id in
                    if filter != .all && !visibleIDs.contains(id) { filter = .all }
                    reader.scrollTo(id)
                }
                .onChange(of: filter) { _, _ in
                    if let first = visible.first?.rows.first { reader.scrollTo(first.id, anchor: .top) }
                }
            }
            if let removed = chat.removed {
                Button(L("Desfazer exclusão"), action: chat.undoDelete).help(L("Desfazer exclusão de \(removed.title) (⌘Z)")).buttonStyle(CalmChatButton())
                    .foregroundStyle(Calm.accentInk.color).calmToastTransition()
            }
        }
        .calmAnimation(MiniBoxTheme.Motion.fade, value: chat.removed != nil)
        .font(metrics.font(Calm.body)).foregroundStyle(Calm.primary.color).buttonStyle(CalmChatButton())
        // The shell scrolls all places together. Give only the history the space left above the footer.
        .frame(height: available ?? metrics.space(280))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.bounds(of: .scrollView)?.maxY ?? 0
        } action: { height in
            if height > 0 { available = max(metrics.space(150), height - 8) }
        }
    }

    private var assistantButton: some View {
        let selected = window.session.contextReference?.kind == .assistant
        let running = chat.live.values.contains { $0.contextReference?.kind == .assistant && $0.isRunning }
        return Button { chat.openAssistant(in: window) } label: {
            HStack(spacing: metrics.space(10)) {
                Group {
                    if running { ProgressView().controlSize(.mini) } else { Image(systemName: MiniBoxChatContext.Kind.assistant.symbol) }
                }
                .foregroundStyle(Calm.accentInk.color).frame(width: metrics.space(16))
                Text(L("Assistente")).font(metrics.font(Calm.body, weight: Calm.emphasis))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, metrics.space(10)).frame(minHeight: metrics.controlHeight(Calm.rowHeight))
        }
        .calmSidebarSelection(selected)
        .miniBoxTooltip(L("Fale sobre o seu trabalho e sobre você. Ele lê o que o app sabe."))
        .accessibilityLabel(L("Assistente")).accessibilityAddTraits(selected ? .isSelected : [])
        .padding(.bottom, metrics.space(6))
    }

    private func filterBar(savedCount: Int, buckets: [ChatSidebarFilter.FolderBucket], noFolderCount: Int) -> some View {
        let isFolderFilter: Bool = switch filter {
        case .folder, .noFolder: true
        case .all, .saved: false
        }
        let folderMenuLabel: String = switch filter {
        case .folder(let path):
            buckets.first(where: { $0.path == path })?.name
                ?? URL(fileURLWithPath: path).lastPathComponent
        case .noFolder:
            L("Sem pasta")
        case .all, .saved:
            L("Pasta")
        }
        let activeSessionFolder = window.session.workspacePath.map { PrismWorkspaceStore.normalizedDirectoryPath($0) }

        return HStack(spacing: metrics.space(4)) {
            Button { filter = .all } label: {
                Text(L("Todas"))
                    .padding(.horizontal, metrics.space(7))
                    .foregroundStyle(filter == .all ? Calm.primary.color : Calm.tertiary.color)
            }
            .buttonStyle(CalmChatButton(selected: filter == .all))
            .help(L("Mostrar todas as conversas"))

            Button { filter = filter == .saved ? .all : .saved } label: {
                HStack(spacing: metrics.space(4)) {
                    Image(systemName: filter == .saved ? "bookmark.fill" : "bookmark")
                    if savedCount > 0 {
                        Text(savedCount, format: .number).monospacedDigit()
                    }
                }
                .padding(.horizontal, metrics.space(7))
                .foregroundStyle(filter == .saved ? Calm.primary.color : Calm.tertiary.color)
            }
            .buttonStyle(CalmChatButton(selected: filter == .saved))
            .miniBoxIconLabel(name: savedCount > 0 ? L("Conversas salvas (\(savedCount))") : L("Conversas salvas"), side: .bottom)

            Menu {
                Button { filter = .all } label: {
                    Label(L("Todas as pastas"), systemImage: filter == .all ? "checkmark" : "square.grid.2x2")
                }.buttonStyle(.plain)
                if let activeSessionFolder {
                    let activeName = URL(fileURLWithPath: activeSessionFolder).lastPathComponent
                    Button { filter = .folder(activeSessionFolder) } label: {
                        Label(L("Pasta atual · \(activeName.isEmpty ? "/" : activeName)"),
                              systemImage: filter == .folder(activeSessionFolder) ? "checkmark" : "folder.fill")
                    }.buttonStyle(.plain)
                }
                if !buckets.isEmpty {
                    Divider()
                    ForEach(buckets) { bucket in
                        Button { filter = .folder(bucket.path) } label: {
                            Label("\(bucket.disambiguatedLabel) (\(bucket.count))",
                                  systemImage: filter == .folder(bucket.path) ? "checkmark" : "folder")
                        }.buttonStyle(.plain)
                    }
                }
                if noFolderCount > 0 {
                    Divider()
                    Button { filter = .noFolder } label: {
                        Label(L("Sem pasta (\(grouped: noFolderCount))"),
                              systemImage: filter == .noFolder ? "checkmark" : "bubble.left")
                    }.buttonStyle(.plain)
                }
            } label: {
                HStack(spacing: metrics.space(4)) {
                    Image(systemName: isFolderFilter ? "folder.fill" : "folder")
                        .foregroundStyle(isFolderFilter ? Calm.accentInk.color : Calm.tertiary.color)
                    Text(folderMenuLabel)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(isFolderFilter ? Calm.primary.color : Calm.tertiary.color)
                    Image(systemName: "chevron.down").imageScale(.small)
                        .foregroundStyle(Calm.tertiary.color)
                }
                .padding(.horizontal, metrics.space(7))
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(CalmChatButton(selected: isFolderFilter))
            .help(buckets.isEmpty ? L("Filtrar conversas por pasta") : L("Filtrar por pasta (\(buckets.count) \(buckets.count == 1 ? L("pasta") : L("pastas")))"))
            .accessibilityLabel(L("Filtrar por pasta: \(folderMenuLabel)"))

            Spacer(minLength: 0)
        }
        .font(metrics.font(Calm.caption, weight: Calm.emphasis))
        .lineLimit(1)
    }

    private func emptyMessage(buckets: [ChatSidebarFilter.FolderBucket]) -> String {
        switch filter {
        case .all:
            return L("Suas conversas aparecem aqui")
        case .saved:
            return L("Nenhuma conversa salva")
        case .noFolder:
            return L("Nenhuma conversa sem pasta")
        case .folder(let path):
            let name = buckets.first(where: { $0.path == path })?.name ?? URL(fileURLWithPath: path).lastPathComponent
            return L("Nenhuma conversa em \(name.isEmpty ? "/" : name)")
        }
    }
}

private struct CalmChatRow: View {
    let chat: ChatCoordinator
    let row: ChatGroup.Row
    let showsFolder: Bool
    let onFilterFolder: (String) -> Void
    @Environment(\.miniboxScale) private var metrics
    @State private var hovering = false

    var body: some View {
        let selected = row.id == chat.main.session.sessionID
        let live = chat.live[row.id]
        let running = live?.isRunning == true
        let failed = live?.turns.last.map { $0.error != nil && !$0.isInterrupted } == true
        let status = running ? L("Respondendo…") : failed ? L("Sem resposta") : row.isDraft ? L("Rascunho") : row.isPinned ? L("Conversa salva") : L("Conversa")
        let save = row.isPinned ? L("Remover de Salvas") : L("Salvar conversa")
        let folderName = showsFolder ? row.workspaceName : nil
        let tooltipLines = [row.title, status, row.workspaceShortPath.map { L("Pasta: \($0)") }, row.detail].compactMap { $0 }

        Button { chat.open(row.id, in: chat.main) } label: {
            HStack(alignment: folderName == nil ? .center : .top, spacing: metrics.space(10)) {
                Group {
                    if running {
                        ProgressView().controlSize(.mini).accessibilityLabel(L("Respondendo…"))
                    } else {
                        Image(systemName: failed ? "exclamationmark.triangle" : row.isDraft ? "pencil" : row.isPinned ? "bookmark.fill" : "bubble.left")
                            .font(metrics.font(Calm.caption)).foregroundStyle(failed ? Calm.warning.color : Calm.tertiary.color)
                            .accessibilityLabel(status)
                    }
                }
                .padding(.top, folderName == nil ? 0 : metrics.space(3))
                VStack(alignment: .leading, spacing: metrics.space(2)) {
                    Text(row.title)
                        .font(metrics.font(Calm.body, weight: selected ? Calm.emphasis : Calm.regular))
                        .lineLimit(1)
                    if let folderName {
                        HStack(spacing: metrics.space(4)) {
                            Image(systemName: "folder")
                            Text(folderName)
                        }
                        .font(metrics.font(11))
                        .foregroundStyle(Calm.tertiary.color)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, metrics.space(10))
            .padding(.vertical, folderName == nil ? 0 : metrics.space(5))
            .padding(.trailing, hovering && !row.isDraft ? metrics.space(28) : 0)
            .frame(minHeight: metrics.controlHeight(Calm.rowHeight))
        }
        .buttonStyle(CalmChatButton()).calmSidebarSelection(selected).calmSidebarVisibility()
        .miniBoxTooltip(tooltipLines.joined(separator: "\n"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu { actions(save) }
        .accessibilityActions { actions(save) }
        .overlay(alignment: .trailing) {
            if hovering && !row.isDraft {
                Menu { actions(save) } label: { Image(systemName: "ellipsis").frame(width: metrics.controlHeight(30)) }
                    .menuStyle(.button).menuIndicator(.hidden).miniBoxIconLabel(name: L("Mais opções de \(row.title)"))
            }
        }
        .calmAnimation(MiniBoxTheme.Motion.hover, value: hovering)
        .onHover { hovering = $0 }
    }

    @ViewBuilder private func actions(_ save: String) -> some View {
        if !row.isDraft {
            Button(save) { chat.togglePin(row.id) }
            if let path = row.normalizedWorkspacePath, let name = row.workspaceName {
                Button(L("Filtrar por \(name)")) { onFilterFolder(path) }.buttonStyle(.plain)
            }
            if let source = row.context, MiniBoxChatSurface.shared.canOpen(source) {
                Button(L("Abrir a \(source.kind.noun.lowercased())")) { MiniBoxChatSurface.shared.openSource(source) }.buttonStyle(.plain)
            }
            Button(L("Apagar"), role: .destructive) { chat.delete(row.id) }.buttonStyle(.plain)
        }
    }
}
