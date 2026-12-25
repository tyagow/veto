import SwiftUI

/// What opens over the dot. Every action is in sight, in groups: first what can be read now, then what to do with the
/// marked text, then the conversation, Veto itself and the last readings.
struct MiniBoxCenterTraceMenu: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme
    @Environment(\.vetoProbe) private var probe
    @Environment(\.vetoWait) private var wait
    @State private var presented = false
    @FocusState private var searching: Bool
    private var motion = VetoMotion()
    let model: MiniBoxCenterModel
    let close: () -> Void

    init(model: MiniBoxCenterModel, close: @escaping () -> Void) {
        self.model = model
        self.close = close
    }

    // MARK: The plan of the menu, shared with the keyboard

    private static let width: CGFloat = 740, header: CGFloat = 64, footer: CGFloat = 46
    private static let big: CGFloat = 104, tile: CGFloat = 60, title: CGFloat = 38, gap: CGFloat = 8, edge: CGFloat = 16
    private static let doing = L("Agora")

    static func ordered(_ actions: [MiniBoxCenterAction], status: [MiniBoxCenterAction]) -> [MiniBoxCenterAction] {
        let now = status.map { action in
            var action = action
            action.group = doing
            return action
        }
        return now + actions
    }

    static func columns(in area: CGSize, scale: CGFloat) -> Int { min(width * scale, area.width) < 620 * scale ? 2 : 3 }

    /// The actions of each group, in rows. The arrows move over the same rows that are drawn.
    static func groups(_ actions: [MiniBoxCenterAction], columns: Int) -> [(title: String, rows: [[Int]])] {
        var result: [(title: String, rows: [[Int]])] = []
        for (index, action) in actions.enumerated() {
            if result.last?.title != action.group { result.append((action.group, [])) }
            let last = result.count - 1
            if let row = result[last].rows.last, row.count < columns { result[last].rows[result[last].rows.count - 1].append(index) }
            else { result[last].rows.append([index]) }
        }
        return result
    }

    static func size(_ actions: [MiniBoxCenterAction], in area: CGSize, scale: CGFloat) -> CGSize {
        let height = groups(actions, columns: columns(in: area, scale: scale)).reduce(header + footer + edge + 4) { sum, group in
            let rows = CGFloat(group.rows.count)
            return sum + (group.title.isEmpty ? rows * (big + gap) + edge - gap : title + rows * (tile + gap))
        }
        return CGSize(width: min(width * scale, area.width), height: min(area.height, height * scale))
    }

    /// The place an arrow key goes to. Left and right follow the reading order; up and down keep the column.
    static func move(_ hot: Int?, by key: UInt16, in actions: [MiniBoxCenterAction], columns: Int) -> Int? {
        guard !actions.isEmpty else { return nil }
        guard let hot, actions.indices.contains(hot) else { return 0 }
        if key == 124 { return (hot + 1) % actions.count }
        if key == 123 { return (hot + actions.count - 1) % actions.count }
        let rows = groups(actions, columns: columns).flatMap(\.rows)
        guard let row = rows.firstIndex(where: { $0.contains(hot) }), let column = rows[row].firstIndex(of: hot) else { return 0 }
        let next = rows[(row + (key == 125 ? 1 : -1) + rows.count) % rows.count]
        // A row with fewer tiles has wider ones: go to the one that is under this place.
        return next[min(next.count - 1, Int((Double(column) + 0.5) / Double(rows[row].count) * Double(next.count)))]
    }

    // MARK: Drawing

    private var palette: VetoTrace.Palette { VetoTrace.palette(scheme) }

    /// The keys that start it: the ones that work everywhere, or the letter that works while the menu is open.
    private func keys(_ action: MiniBoxCenterAction) -> String {
        action.shortcut.isEmpty ? action.key == "\0" ? "" : String(action.key).uppercased() : action.shortcut
    }

    /// The words of each action are in sight and the footer explains it, so it needs no tooltip.
    private func respond(_ button: some View, _ index: Int) -> some View {
        let selected = model.hot == index, action = model.actions[index]
        return button.buttonStyle(.plain)
            .animation(motion.animation, value: selected)
            .onHover { inside in if inside { model.hot = index } }
            .accessibilityLabel(action.title).accessibilityHint(action.detail)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .id(index)
    }

    private func icon(_ action: MiniBoxCenterAction, _ side: CGFloat) -> some View {
        Image(systemName: action.symbol).resizable().scaledToFit()
            .frame(width: side * metrics.text, height: side * metrics.text)
    }

    /// The first thing Veto does: read. The first of them is what a click on the dot does too.
    private func hero(_ index: Int) -> some View {
        let action = model.actions[index], selected = model.hot == index, first = index == model.actions.firstIndex { $0.group.isEmpty }
        let ink = first ? palette.onAction.color : palette.ink.color
        return respond(Button { model.onPick(index) } label: {
            let title = Text(verbatim: action.title)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    icon(action, 26).foregroundStyle(first ? ink : palette.focus.color)
                    Spacer(minLength: 0)
                    VetoText(keys(action), role: .caption, id: action.id + ".key", weight: .semibold).foregroundStyle(first ? ink : palette.quiet.color)
                }
                Spacer(minLength: 0)
                VetoText(title, role: .item, id: action.id, weight: .semibold, source: action.title)
            }
            .lineLimit(1).foregroundStyle(ink).padding(14 * metrics.text)
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: Self.big * metrics.text)
            .background {
                let shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card)
                if first {
                    shape.fill(palette.action.color)
                        .overlay { shape.strokeBorder(palette.ink.color.opacity(selected ? 0.9 : 0), lineWidth: 2) }
                } else {
                    shape.fill(palette.place.color).overlay { shape.fill(palette.focus.color.opacity(selected ? 0.14 : 0)) }
                        .overlay { shape.strokeBorder(selected ? palette.focus.color : palette.rule.color) }
                }
            }
            .contentShape(Rectangle())
        }, index)
    }

    private func tile(_ index: Int) -> some View {
        let action = model.actions[index], selected = model.hot == index
        let recent = action.id.hasPrefix("recent."), assistant = action.id == "assistant"
        let waiting = assistant ? model.traceWaiting ?? 0 : 0
        return respond(Button { model.onPick(index) } label: {
            let title = Text(verbatim: action.title)
            HStack(spacing: 12) {
                icon(action, 22).foregroundStyle(palette.focus.color)
                VStack(alignment: .leading, spacing: 1) {
                    VetoText(title, role: .secondary, id: action.id, weight: .medium, source: action.title)
                    if assistant {
                        VetoReserved(3, selected: model.traceClosed ? 2 : waiting > 0 ? 1 : 0) { variant in
                            VetoText(variant == 2 ? L("MiniBox fechado") : variant == 1 ? L("Precisa de você: \(waiting)") : keys(action), role: .caption,
                                     id: "assistant.key.\(variant)", weight: variant == 1 ? .semibold : nil)
                                .foregroundStyle(variant == 1 ? palette.focus.color : palette.quiet.color).monospacedDigit()
                        }
                    } else {
                        VetoText(recent ? action.detail : keys(action), role: .caption, id: action.id + ".key").foregroundStyle(palette.quiet.color)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .lineLimit(1).foregroundStyle(palette.ink.color).padding(.horizontal, 12)
            .frame(height: Self.tile * metrics.text)
            .background(palette.focus.color.opacity(selected ? 0.14 : 0), in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
            .contentShape(Rectangle())
        }, index)
    }

    private var header: some View {
        HStack(spacing: 12) {
            if model.traceSearch != nil {
                Image(systemName: "magnifyingglass").vetoIcon(18, weight: .medium)
                TextField(L("Buscar uma ação"), text: Binding(get: { model.traceSearch ?? "" }, set: {
                    model.traceSearch = $0
                    model.hot = model.traceMatches.first
                })).textFieldStyle(.plain).vetoControlText().focused($searching).onAppear { searching = true }
            } else {
                if let front = model.traceFront {
                    Image(nsImage: front.icon).resizable().scaledToFit().frame(width: 32 * metrics.text, height: 32 * metrics.text).accessibilityHidden(true)
                    VetoText(front.name, role: .item, id: "front", weight: .semibold).foregroundStyle(palette.ink.color).lineLimit(1)
                    VetoText(L("na frente agora"), role: .caption, id: "front.now").lineLimit(1).layoutPriority(-1)
                } else {
                    VetoMark().fill(palette.focus.color).frame(width: 26 * metrics.text, height: 26 * metrics.text)
                    VetoText(L("O que você quer fazer?"), role: .item, id: "front", weight: .semibold).foregroundStyle(palette.ink.color).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button { model.traceSearch = "" } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").vetoIcon(16, weight: .medium)
                        VetoText(L("Buscar"), role: .caption, id: "search")
                    }.padding(.horizontal, 10).frame(minHeight: 40).contentShape(Rectangle())
                }.buttonStyle(VetoPress()).miniBoxIconLabel(name: L("Buscar uma ação"), shortcut: "⌘F")
            }
            Button(action: close) {
                Image(systemName: "xmark").vetoIcon(15, weight: .medium).frame(width: 36, height: 36)
            }.buttonStyle(VetoPress()).miniBoxIconLabel(name: model.traceSearch != nil ? L("Voltar") : L("Fechar"), shortcut: "esc")
        }
        .foregroundStyle(palette.quiet.color)
        .padding(.horizontal, 20).frame(height: Self.header * metrics.text)
        .overlay(alignment: .bottom) { palette.rule.color.frame(height: 1) }
        .environment(\.vetoRegion, .header)
        .miniBoxWindowDragHandle()
    }

    @ViewBuilder private var everything: some View {
        let groups = Self.groups(model.actions, columns: model.traceColumns)
        ForEach(groups, id: \.title) { group in
            VStack(alignment: .leading, spacing: Self.gap * metrics.text) {
                if !group.title.isEmpty {
                    VetoText(group.title, role: .caption, id: "group." + group.title, weight: .semibold).foregroundStyle(palette.quiet.color)
                        .padding(.horizontal, 12)
                        .frame(height: (Self.title - Self.gap) * metrics.text, alignment: .bottomLeading)
                }
                ForEach(group.rows, id: \.self) { row in
                    HStack(spacing: Self.gap * metrics.text) {
                        ForEach(row, id: \.self) { index in
                            // The list can get shorter while the menu is open, and a row is redrawn before the group is.
                            if model.actions.indices.contains(index) {
                                if group.title.isEmpty { hero(index) } else { tile(index) }
                            }
                        }
                    }
                }
            }
            .padding(.bottom, (group.title.isEmpty ? Self.edge - Self.gap : 0) + Self.gap * metrics.text)
        }
    }

    @ViewBuilder private var found: some View {
        let matches = model.traceMatches
        if matches.isEmpty { VetoText(L("Nenhuma ação encontrada"), role: .item).foregroundStyle(palette.quiet.color).padding() }
        ForEach(matches, id: \.self) { if model.actions.indices.contains($0) { tile($0) } }
    }

    var body: some View {
        let hot = model.hot.flatMap { model.actions.indices.contains($0) ? model.actions[$0] : nil }
        let grown = presented || motion.animation == nil || wait != .live
        VStack(spacing: 0) {
            header
            ScrollViewReader { scroll in
                VetoScroll("actions") {
                    VStack(alignment: .leading, spacing: 0) {
                        if model.traceSearch == nil { everything } else { found }
                    }.padding(.horizontal, Self.edge).padding(.top, Self.edge)
                }
                .onChange(of: model.hot) { _, index in if let index { scroll.scrollTo(index) } }
            }
            HStack(spacing: 12) {
                // What the action under the pointer does, before the click.
                VetoText(hot.map { $0.id.hasPrefix("recent.") ? $0.title : $0.detail } ?? "", role: .caption, id: "detail." + (hot?.id ?? "")).foregroundStyle(palette.ink.color)
                Spacer(minLength: 0)
                VetoText(L("↩ abrir   esc fechar"), role: .caption, id: "keys").foregroundStyle(palette.quiet.color).fixedSize()
            }
            .lineLimit(1).padding(.horizontal, 28)
            .frame(maxWidth: .infinity).frame(height: Self.footer * metrics.text)
            .overlay(alignment: .top) { palette.rule.color.frame(height: 1) }
            .environment(\.vetoRegion, .footer)
        }
        .background(palette.background.color)
        .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.panel))
        .overlay { RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.panel).strokeBorder(palette.rule.color).allowsHitTesting(false) }
        .vetoMeasurements(probe)
        // One short fade, with a hint of the side it comes from.
        .scaleEffect(grown ? 1 : 0.985, anchor: model.traceAnchor).opacity(grown ? 1 : 0)
        .onAppear { withAnimation(motion.animation == nil ? nil : .easeOut(duration: 0.12)) { presented = true } }
    }
}
