import MiniBoxCore
import SwiftUI

/// The rows of the list by day. Anonymous conversations never come here.
struct ChatGroup: Identifiable {
    struct Row: Identifiable, Equatable {
        let id: UUID
        let title: String
        let detail: String
        var isPinned = false
        var isDraft = false
        /// The meeting (or card, or moment) the conversation is about: the row shows its chip and a way back to it.
        var context: MiniBoxChatContext.Reference?
        /// The workspace folder attached to this conversation, when any.
        var workspacePath: String?

        var normalizedWorkspacePath: String? {
            guard let workspacePath else { return nil }
            let trimmed = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return PrismWorkspaceStore.normalizedDirectoryPath(trimmed)
        }

        var workspaceName: String? {
            normalizedWorkspacePath.map { path in
                let name = URL(fileURLWithPath: path).lastPathComponent
                return name.isEmpty ? "/" : name
            }
        }

        var workspaceShortPath: String? {
            normalizedWorkspacePath.map { PrismWorkspaceStore.shortDisplayPath($0) }
        }
    }

    let title: String
    let rows: [Row]
    var id: String { title }

    static func make(_ items: [PrismSessionSummary], drafts: [Row] = [], now: Date = .now, calendar: Calendar = .current, calm: Bool = false) -> [ChatGroup] {
        func row(_ item: PrismSessionSummary) -> Row {
            Row(id: item.id, title: PrismCardSession.displayTitle(item.title), detail: item.detail(now: now, calendar: calendar),
                isPinned: item.isPinned, context: item.contextReference, workspacePath: item.workspacePath)
        }
        let newest = items.sorted { $0.updatedAt > $1.updatedAt }
        if calm {
            let today = calendar.startOfDay(for: now)
            var style = Date.FormatStyle.dateTime.day().month(.abbreviated).year().locale(InterfaceLanguage.current.locale)
            style.timeZone = calendar.timeZone
            var groups = Dictionary(grouping: newest) { item -> String in
                let date = calendar.startOfDay(for: item.updatedAt)
                switch calendar.dateComponents([.day], from: date, to: today).day ?? 0 {
                case ...0: return L("Hoje")
                case 1: return L("Ontem")
                case 2...6: return L("Últimos 7 dias")
                default: return date.formatted(style)
                }
            }
            var result = [ChatGroup(title: L("Hoje"), rows: drafts + (groups.removeValue(forKey: L("Hoje")) ?? []).map(row))]
            for (title, items) in groups.sorted(by: { $0.value[0].updatedAt > $1.value[0].updatedAt }) {
                result.append(ChatGroup(title: title, rows: items.map(row)))
            }
            return result.filter { !$0.rows.isEmpty }
        }
        let others = newest.filter { !$0.isPinned }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let today = others.filter { calendar.isDate($0.updatedAt, inSameDayAs: now) || $0.updatedAt > now }
        let before = others.filter { calendar.isDate($0.updatedAt, inSameDayAs: yesterday) }
        let recent = Set((today + before).map(\.id))
        return [
            ChatGroup(title: L("Fixadas"), rows: newest.filter(\.isPinned).map(row)),
            ChatGroup(title: L("Hoje"), rows: drafts + today.map(row)),
            ChatGroup(title: L("Ontem"), rows: before.map(row)),
            ChatGroup(title: L("Anteriores"), rows: others.filter { !recent.contains($0.id) }.map(row))
        ].filter { !$0.rows.isEmpty }
    }

    @MainActor static func make(from chat: ChatCoordinator, window: ChatWindowState, calm: Bool = false, now: Date = .now) -> [ChatGroup] {
        // The assistant has its own button above the list, so its one conversation is not a row too.
        let items = PrismSessionStore.shared.filteredIndex(query: window.query, filter: window.filter)
            .filter { $0.contextReference?.kind != .assistant }
        let isFiltered = !window.query.isEmpty || window.filter != .all
        let drafts = isFiltered ? [] : chat.drafts(besides: window.session).filter { $0.contextReference?.kind != .assistant }.map {
            Row(id: $0.sessionID, title: $0.commandText.trimmingCharacters(in: .whitespacesAndNewlines),
                detail: L("Rascunho"), isDraft: true, workspacePath: $0.workspacePath)
        }
        return make(items, drafts: drafts, now: now, calm: calm)
    }
}

/// Filter for the Calm sidebar: all conversations, saved, one specific workspace folder, or without folder.
enum ChatSidebarFilter: Equatable, Hashable, Sendable {
    case all
    case saved
    case folder(String)
    case noFolder

    struct FolderBucket: Identifiable, Equatable, Sendable {
        let path: String
        let name: String
        let shortPath: String
        let count: Int
        let disambiguatedLabel: String
        var id: String { path }
    }

    /// Unique folders present across `rows`, ordered by most-recent appearance, with counts and disambiguated names.
    static func folderBuckets(from rows: [ChatGroup.Row]) -> [FolderBucket] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for row in rows {
            guard let path = row.normalizedWorkspacePath else { continue }
            if counts[path] == nil { order.append(path) }
            counts[path, default: 0] += 1
        }
        let baseNames: [String: String] = Dictionary(uniqueKeysWithValues: order.map { path in
            let name = URL(fileURLWithPath: path).lastPathComponent
            return (path, name.isEmpty ? "/" : name)
        })
        var nameFreq: [String: Int] = [:]
        for name in baseNames.values { nameFreq[name, default: 0] += 1 }
        return order.map { path in
            let name = baseNames[path] ?? "/"
            let short = PrismWorkspaceStore.shortDisplayPath(path)
            let label = (nameFreq[name] ?? 0) > 1 ? short : name
            return FolderBucket(path: path, name: name, shortPath: short, count: counts[path] ?? 0, disambiguatedLabel: label)
        }
    }

    /// Applies the active filter to grouped conversations, dropping empty groups.
    static func apply(_ filter: ChatSidebarFilter, to groups: [ChatGroup]) -> [ChatGroup] {
        switch filter {
        case .all:
            return groups
        case .saved:
            let saved = groups.flatMap(\.rows).filter(\.isPinned)
            return saved.isEmpty ? [] : [ChatGroup(title: L("Salvas"), rows: saved)]
        case .folder(let target):
            let normalized = PrismWorkspaceStore.normalizedDirectoryPath(target)
            return groups.compactMap { group in
                let kept = group.rows.filter { $0.normalizedWorkspacePath == normalized }
                return kept.isEmpty ? nil : ChatGroup(title: group.title, rows: kept)
            }
        case .noFolder:
            return groups.compactMap { group in
                let kept = group.rows.filter { $0.normalizedWorkspacePath == nil }
                return kept.isEmpty ? nil : ChatGroup(title: group.title, rows: kept)
            }
        }
    }
}

private extension PrismSessionSummary {
    func detail(now: Date, calendar: Calendar) -> String {
        if let contextReference {
            return [contextReference.chipTitle, Self.age(of: updatedAt, now: now, calendar: calendar)].joined(separator: " · ")
        }
        let isPlain = isChat || sourceAppName.isEmpty
        return [Self.age(of: updatedAt, now: now, calendar: calendar), isPlain ? nil : sourceAppName, hasVisual ? L("Diagrama") : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    static func age(of date: Date, now: Date, calendar: Calendar) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return L("agora") }
        if minutes < 60 { return L("há \(minutes) min") }
        if calendar.isDate(date, inSameDayAs: now) { return L("há \(minutes / 60) h") }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 1 { return date.formatted(.dateTime.hour().minute().locale(InterfaceLanguage.current.locale)) }
        if days < 7 { return L("há \(days) dias") }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(InterfaceLanguage.current.locale))
    }
}

extension PrismCardSession {
    nonisolated static func displayTitle(_ title: String) -> String {
        ["", "Quick Chat", "New Scratchpad"].contains(title) ? L("Conversa nova") : title
    }
    var displayTitle: String { Self.displayTitle(title) }
}

// MARK: - List

struct ChatList: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chat: ChatCoordinator
    @Bindable var window: ChatWindowState
    /// Opens "buscar nas conversas" over the window, from this list's field.
    let onSearch: () -> Void
    /// The floating window has these tools in its header.
    let showsTools: Bool
    let onToggleList: () -> Void
    let onNew: () -> Void
    let onAnonymous: () -> Void
    /// The drawer over the conversation: the nearly opaque popover glass instead of the frosted column.
    var floats = false

    private var inset: CGFloat { metrics.space(ChatStyle.Sidebar.inset) }
    private var textInset: CGFloat { metrics.space(ChatStyle.Sidebar.textInset) }

    var body: some View {
        let groups = ChatGroup.make(from: chat, window: window)
        VStack(spacing: inset) {
            if showsTools { tools }
            search
            rows(groups)
        }
        .padding(.top, metrics.space(ChatStyle.Sidebar.margin))
        .overlay(alignment: .bottom) { undoBar }
        .chatSidebarSurface(floats: floats)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: chat.removed?.id)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: groups.flatMap(\.rows).map(\.id))
    }

    private var tools: some View {
        HStack(spacing: metrics.space(4)) {
            Button(action: onNew) {
                Label(L("Nova"), systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(ChatPrimaryButton()).help(L("Nova conversa (⌘N)"))
            ChatIconButton("theatermasks", L("Conversa anônima"), shortcut: "⌘⇧N", color: PrismChatMode.web.color, isOn: chat.anonymous != nil, action: onAnonymous)
            ChatIconButton("sidebar.left", L("Esconder a lista"), shortcut: "⌃⌘S", action: onToggleList)
        }
        .padding(.horizontal, inset)
    }

    /// The field opens the search panel in its own place: the panel's field lands exactly here and grows from it.
    private var search: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        return Button(action: onSearch) {
            HStack(spacing: metrics.space(8)) {
                Image(systemName: "magnifyingglass").foregroundStyle(MiniBoxTheme.Obsidian.muted)
                Text(L("Buscar conversas")).foregroundStyle(MiniBoxTheme.Obsidian.muted).lineLimit(1)
                Spacer(minLength: metrics.space(4))
                Text("⌘F").font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.faint)
            }
            .font(metrics.font(.callout))
            .padding(.horizontal, textInset)
            .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(32), maxHeight: metrics.controlHeight(32))
            .background(MiniBoxTheme.Obsidian.pressed, in: shape)
            .overlay(shape.strokeBorder(MiniBoxTheme.Obsidian.line))
            .contentShape(shape)
        }
        .buttonStyle(ChatPressStyle())
        .opacity(window.isSearchOpen ? 0 : 1)
        .chatSearchAnchor(.over)
        .help(L("Buscar em todas as conversas (⌘F)"))
        .accessibilityLabel(L("Buscar em todas as conversas"))
        .padding(.horizontal, inset)
    }

    private func rows(_ groups: [ChatGroup]) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: metrics.space(2)) {
                    if let anonymous = chat.anonymous { anonymousRow(anonymous) }
                    ForEach(groups) { group in
                        Text(group.title).font(metrics.font(.caption).weight(.semibold)).foregroundStyle(ChatStyle.Sidebar.header)
                            .padding(.leading, textInset).padding(.top, metrics.space(12)).padding(.bottom, metrics.space(4))
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.rows) { row in
                            ChatRowView(row: row, session: chat.live[row.id], isSelected: row.id == window.session.sessionID, isHighlighted: row.id == window.highlighted,
                                        onOpen: { chat.open(row.id, in: window) }, onPin: { chat.togglePin(row.id) },
                                        onDelete: { chat.delete(row.id) })
                        }
                    }
                    if groups.isEmpty, chat.anonymous == nil { empty }
                }
                .padding(.horizontal, inset)
                .padding(.bottom, metrics.space(chat.removed == nil ? 12 : 64))
            }
            // The list fades out under the column's rounded bottom instead of being cut by a straight edge.
            .mask { ChatScrollEdgeMask(height: metrics.space(ChatStyle.Sidebar.margin)) }
            .onChange(of: window.highlighted) { _, id in if let id { reader.scrollTo(id) } }
        }
    }

    /// Icon in the accent, one bold line, one muted line that says what to do, and a button when there is one fix.
    private var empty: some View {
        let isSearch = !window.query.isEmpty || window.filter != .all
        return VStack(spacing: metrics.space(8)) {
            Image(systemName: isSearch ? "magnifyingglass" : "bubble.left").font(metrics.iconFont(20)).foregroundStyle(prismAccent)
            Text(isSearch ? L("Nada encontrado") : L("Suas conversas aparecem aqui"))
                .font(metrics.font(.callout).weight(.semibold)).foregroundStyle(ChatStyle.Sidebar.title)
            Text(isSearch ? L("Tente outra palavra ou mostre tudo.") : L("Escreva no campo ao lado ou comece uma nova com ⌘N."))
                .font(metrics.font(.caption)).foregroundStyle(ChatStyle.Sidebar.detail)
            if isSearch {
                Button(L("Mostrar tudo")) { window.query = ""; window.filter = .all }.buttonStyle(ChatActionButton())
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity).padding(.horizontal, textInset).padding(.vertical, metrics.space(32))
    }

    private func anonymousRow(_ session: PrismCardSession) -> some View {
        let color = PrismChatMode.web.color
        let shape = RoundedRectangle(cornerRadius: metrics.corner(ChatStyle.Sidebar.rowRadius), style: .continuous)
        let isSelected = window.session === session
        return HStack(spacing: metrics.space(4)) {
            Button(action: onAnonymous) {
                HStack(spacing: metrics.space(8)) {
                    Image(systemName: "theatermasks.fill").foregroundStyle(color)
                    VStack(alignment: .leading, spacing: metrics.space(2)) {
                        Text(L("Anônima")).font(metrics.font(.body).weight(.semibold)).foregroundStyle(ChatStyle.Sidebar.title)
                        Text(session.isRunning ? L("Respondendo…") : L("Só na memória")).font(metrics.font(.caption)).foregroundStyle(ChatStyle.Sidebar.detail)
                    }
                    Spacer(minLength: 0)
                }.contentShape(shape)
            }.buttonStyle(ChatPressStyle())
            ChatIconButton("trash", L("Encerrar e apagar"), color: MiniBoxTheme.actionToken(for: .destructive).foregroundColor, tooltipSide: .top, action: chat.endAnonymous)
        }
        .padding(.leading, textInset).padding(.trailing, metrics.space(4)).padding(.vertical, metrics.space(4))
        .frame(minHeight: metrics.controlHeight(ChatStyle.Sidebar.rowHeight))
        .background(color.opacity(isSelected ? 0.14 : 0.05), in: shape)
        .overlay(shape.strokeBorder(color.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    @ViewBuilder private var undoBar: some View {
        if let removed = chat.removed {
            let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
            HStack(spacing: metrics.space(8)) {
                VStack(alignment: .leading, spacing: metrics.space(2)) {
                    Text(L("Apagada")).foregroundStyle(ChatStyle.Sidebar.title)
                    Text(PrismCardSession.displayTitle(removed.title)).font(metrics.font(.caption)).foregroundStyle(ChatStyle.Sidebar.detail)
                }.lineLimit(1)
                Spacer(minLength: 0)
                Button(L("Desfazer"), action: chat.undoDelete).buttonStyle(ChatActionButton(role: .warning)).fixedSize().help(L("Desfazer (⌘Z)"))
            }
            .font(metrics.font(.callout))
            .padding(.leading, textInset).padding(.trailing, metrics.space(8)).padding(.vertical, metrics.space(8))
            .background { MiniBoxGlassBackdrop(.popover, blurs: false).clipShape(shape) }
            .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75))
            .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
            .padding(inset)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

struct ChatRowView: View {
    @Environment(\.miniboxScale) private var metrics
    let row: ChatGroup.Row
    /// The live conversation. Only this row reads it, so a running answer does not draw the whole list again.
    let session: PrismCardSession?
    let isSelected: Bool
    let isHighlighted: Bool
    let onOpen: () -> Void
    let onPin: () -> Void
    let onDelete: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    private var showsTools: Bool { (isHovering || isHighlighted) && !row.isDraft }
    /// The way back to the meeting, when the app that owns it is on.
    private var source: MiniBoxChatContext.Reference? {
        row.context.flatMap { MiniBoxChatSurface.shared.canOpen($0) ? $0 : nil }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(ChatStyle.Sidebar.rowRadius), style: .continuous)
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: metrics.space(2)) {
                Text(row.title).font(metrics.font(.body).weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(ChatStyle.Sidebar.title).truncationMode(.tail)
                detail
            }
            .lineLimit(1)
            .padding(.horizontal, metrics.space(ChatStyle.Sidebar.textInset)).padding(.vertical, metrics.space(4))
            // The tools cover the end of the title on hover, so the title gives them room instead of running under them.
            .padding(.trailing, showsTools ? metrics.controlHeight(30) * (source == nil ? 2 : 3) : 0)
            .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(ChatStyle.Sidebar.rowHeight), alignment: .leading)
            .background(isSelected ? prismAccent.opacity(ChatStyle.Sidebar.selectedOpacity) : isHovering ? MiniBoxTheme.Obsidian.hover : .clear, in: shape)
            .overlay(shape.strokeBorder(prismAccent.opacity(isHighlighted ? 0.8 : isSelected ? 0.4 : 0)))
            .contentShape(shape)
        }
        .buttonStyle(ChatPressStyle())
        .overlay(alignment: .trailing) {
            if showsTools {
                HStack(spacing: 0) {
                    if let source {
                        ChatIconButton("arrow.uturn.backward", L("Abrir a \(source.kind.noun.lowercased())"), tooltipSide: .top) {
                            MiniBoxChatSurface.shared.openSource(source)
                        }
                    }
                    ChatIconButton(row.isPinned ? "pin.slash" : "pin", row.isPinned ? L("Soltar") : L("Fixar no topo"), tooltipSide: .top, action: onPin)
                    ChatIconButton("trash", L("Apagar"), shortcut: "⌘⌫", color: MiniBoxTheme.actionToken(for: .destructive).foregroundColor, tooltipSide: .top, action: onDelete)
                }
                .padding(.trailing, metrics.space(4)).transition(.opacity)
            }
        }
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.hover, value: isHovering)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: row.isPinned ? L("Soltar") : L("Fixar"), onPin)
        .accessibilityAction(named: L("Apagar"), onDelete)
        .id(row.id)
    }

    private var detail: some View {
        let isAnswering = session?.isRunning == true
        let hasFailed = !isAnswering && session?.turns.last.map { $0.error != nil && !$0.isInterrupted } == true
        return HStack(spacing: metrics.space(4)) {
            if isAnswering { ProgressView().controlSize(.mini) }
            else if hasFailed { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(MiniBoxTheme.signalAmber) }
            else if row.isDraft { Image(systemName: "pencil").foregroundStyle(prismAccent) }
            else if row.isPinned {
                Image(systemName: "pin.fill").foregroundStyle(MiniBoxTheme.signalAmber)
                    .miniBoxTooltip(L("Conversa fixada")).accessibilityLabel(L("Conversa fixada"))
            } else if let context = row.context { Image(systemName: context.kind.symbol).foregroundStyle(prismAccent) }
            if !isAnswering, !hasFailed, let folder = row.workspaceName {
                HStack(spacing: metrics.space(3)) {
                    Image(systemName: "folder")
                    Text(folder)
                }
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                .lineLimit(1)
                Text("·").foregroundStyle(MiniBoxTheme.Obsidian.faint)
            }
            Text(isAnswering ? L("Respondendo…") : hasFailed ? L("Sem resposta") : row.detail)
                .foregroundStyle(isAnswering ? prismAccent : ChatStyle.Sidebar.detail)
        }
        .font(metrics.font(.caption)).imageScale(.small)
        .miniBoxTooltip(row.workspaceShortPath.map { L("Pasta: \($0)") } ?? "")
    }
}

/// The list as four icons, for a narrow window or when the user hides it.
struct ChatRail: View {
    @Environment(\.miniboxScale) private var metrics
    let chat: ChatCoordinator
    let window: ChatWindowState
    let onToggleList: () -> Void
    let onNew: () -> Void
    let onAnonymous: () -> Void
    let onSearch: () -> Void

    var body: some View {
        VStack(spacing: metrics.space(4)) {
            ChatIconButton("sidebar.left", L("Mostrar as conversas"), shortcut: "⌃⌘S", isOn: window.isDrawerOpen, tooltipSide: .trailing, action: onToggleList)
            ChatIconButton("plus", L("Nova conversa"), shortcut: "⌘N", tooltipSide: .trailing, action: onNew)
            ChatIconButton("magnifyingglass", L("Buscar em todas as conversas"), shortcut: "⌘F", isOn: window.isSearchOpen, tooltipSide: .trailing, action: onSearch)
                .chatSearchAnchor(.beside)
            ChatIconButton("theatermasks", L("Conversa anônima"), shortcut: "⌘⇧N", color: PrismChatMode.web.color, isOn: chat.anonymous != nil, tooltipSide: .trailing, action: onAnonymous)
        }
        .padding(metrics.space(ChatStyle.Sidebar.inset))
        // The same rounded glass column as the list, inset from the window edges: never a square strip.
        .frame(maxHeight: .infinity, alignment: .top)
        .chatSidebarSurface()
        .padding(.leading, metrics.space(ChatStyle.Sidebar.margin)).padding(.vertical, metrics.space(ChatStyle.Sidebar.margin))
    }
}

/// Fades the top and bottom edge of a scrolling list, so rows slide under the rounded column instead of being cut.
struct ChatScrollEdgeMask: View {
    let height: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: height)
            Rectangle().fill(.black)
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: height)
        }
    }
}
