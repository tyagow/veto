import SwiftUI

private typealias Calm = MiniBoxTheme.Calm

struct CalmCommandPalette: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var model: CommandPaletteModel
    let focus: FocusState<Bool>.Binding
    let onRun: (MiniBoxSearchResult) -> Void
    @State private var width: CGFloat = 0

    private var isHistory: Bool { model.layout == .history }

    var body: some View {
        VStack(spacing: 0) {
            field
            line
            if model.isFiltered || isHistory {
                HStack(spacing: 0) {
                    filters
                    SearchReadingChip(model: model).padding(.trailing, metrics.space(12))
                }
            }
            if model.results.isEmpty {
                VStack(spacing: metrics.space(8)) {
                    Text(model.query.isEmpty ? L("Nada aqui ainda") : L("Nada com “\(model.query)”"))
                        .fontWeight(Calm.emphasis).lineLimit(2)
                    Text(model.query.isEmpty && isHistory ? L("O que você abrir fica guardado aqui.") : L("Tente outra palavra.")).font(metrics.font(Calm.caption)).foregroundStyle(Calm.secondary.color)
                }
                .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    results
                    if let preview = model.preview, width >= 660 {
                        Calm.hairline.color.frame(width: 1)
                        CalmSearchPreview(preview: preview).frame(width: width * 0.42).id(model.selectedID)
                    }
                }
            }
            line
            footer
        }
        .background { GeometryReader { space in Color.clear.onAppear { width = space.size.width }.onChange(of: space.size.width) { width = $1 } } }
        .font(metrics.font(Calm.body)).foregroundStyle(Calm.primary.color)
        .background(Calm.canvas.color)
        .environment(\.colorScheme, .dark)
        .environment(\.calmInteractions, true)
    }

    private var line: some View { Calm.hairline.color.frame(height: 1) }

    private var field: some View {
        HStack(spacing: metrics.space(Calm.iconGap)) {
            Image(systemName: "magnifyingglass").foregroundStyle(Calm.secondary.color)
            TextField(isHistory ? L("Buscar no histórico") : L("Buscar em tudo"), text: $model.query, prompt: Text(isHistory ? L("Buscar no que você já abriu") : L("O que você quer fazer?")).foregroundColor(Calm.tertiary.color))
                .textFieldStyle(.plain).focused(focus)
            if !model.query.isEmpty {
                Button { model.query = ""; model.focusTrigger += 1 } label: {
                    Image(systemName: "xmark").foregroundStyle(Calm.secondary.color)
                        .frame(width: metrics.controlHeight(Calm.buttonHeight), height: metrics.controlHeight(Calm.buttonHeight))
                }
                .buttonStyle(MiniBoxCalmButton()).miniBoxIconLabel(name: L("Limpar"), side: .bottom)
            }
        }
        .padding(.horizontal, metrics.space(16)).frame(height: metrics.controlHeight(52))
        .background(Calm.surface.color)
        .miniBoxWindowDragHandle()
    }

    private var filters: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: metrics.space(Calm.rowGap)) {
                    ForEach([nil] + model.categories.map(Optional.some), id: \.self) { category in
                        let selected = model.category == category
                        let count = category.map { model.counts[$0, default: 0] } ?? model.counts.values.reduce(0, +)
                        Button { model.category = category } label: {
                            HStack(spacing: metrics.space(6)) {
                                Text(category?.title ?? L("Tudo")).fontWeight(selected ? Calm.emphasis : Calm.regular)
                                    .foregroundStyle(selected ? Calm.primary.color : Calm.secondary.color)
                                Text("\(count)").monospacedDigit().foregroundStyle(Calm.tertiary.color)
                            }
                            .padding(.horizontal, metrics.space(10)).frame(height: metrics.controlHeight(30))
                            .background(selected ? Calm.raised.color : .clear, in: RoundedRectangle(cornerRadius: Calm.smallRadius))
                        }
                        .buttonStyle(MiniBoxCalmButton()).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .font(metrics.font(Calm.caption)).padding(metrics.space(8))
            }
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: model.category) { _, category in proxy.scrollTo(category) }
        }
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: metrics.space(Calm.rowGap)) {
                    ForEach(model.sections) { section in
                        if !section.title.isEmpty {
                            Text(section.title).font(metrics.font(Calm.caption, weight: Calm.emphasis))
                                .foregroundStyle(Calm.tertiary.color).accessibilityAddTraits(.isHeader)
                                .padding(.horizontal, metrics.space(Calm.rowInset)).padding(.top, metrics.space(8))
                        }
                        ForEach(section.items) { item in
                            row(item, selected: item.id == model.selectedID).id(item.id)
                        }
                    }
                }
                .padding(metrics.space(8))
            }
            .onChange(of: model.selectedID) { _, id in if let id { proxy.scrollTo(id) } }
            .onContinuousHover { phase in if case .active = phase { model.isPointing = true } else { model.isPointing = false } }
        }
        .frame(maxHeight: .infinity)
    }

    private func row(_ item: MiniBoxSearchResult, selected: Bool) -> some View {
        let detail = [item.title, item.subtitle].filter { !$0.isEmpty }.joined(separator: " · ")
        return Button { onRun(item) } label: {
            HStack(spacing: metrics.space(Calm.iconGap)) {
                Image(systemName: item.symbolName).foregroundStyle(Calm.secondary.color).frame(width: metrics.icon(20))
                // A detail with room for one letter says nothing: then the title has the whole line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: metrics.space(Calm.iconGap)) {
                        name(item, selected).fixedSize()
                        if !item.subtitle.isEmpty {
                            Text(item.subtitle).font(metrics.font(Calm.caption)).foregroundStyle(Calm.tertiary.color)
                                .frame(minWidth: metrics.space(90), idealWidth: metrics.space(90), maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    name(item, selected)
                }
                Spacer(minLength: 0)
                if let badge = item.badge ?? (isHistory ? item.date.map { MiniBoxMoment.label($0) } : nil) {
                    Text(badge).font(metrics.font(Calm.caption)).foregroundStyle(Calm.secondary.color).fixedSize()
                }
            }
            .lineLimit(1).padding(.horizontal, metrics.space(Calm.rowInset))
            .frame(height: metrics.controlHeight(Calm.rowHeight))
            .calmSidebarSelection(selected)
        }
        .buttonStyle(MiniBoxCalmButton())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .miniBoxTooltip(detail.isEmpty ? L("Abrir resultado") : detail)
        .contextMenu {
            Button(L("Abrir")) { onRun(item) }
            if item.remove != nil { Button(L("Tirar do histórico")) { model.remove(item) } }
        }
    }

    private func name(_ item: MiniBoxSearchResult, _ selected: Bool) -> some View {
        Text(item.title).fontWeight(selected ? Calm.emphasis : Calm.regular)
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            hints(compact: false)
            hints(compact: true)
        }
        .font(metrics.font(Calm.caption)).foregroundStyle(Calm.tertiary.color).lineLimit(1)
        .padding(.horizontal, metrics.space(16)).frame(height: metrics.controlHeight(Calm.buttonHeight))
        .background(Calm.surface.color)
        .miniBoxWindowDragHandle()
    }

    private func hints(compact: Bool) -> some View {
        HStack(spacing: metrics.space(14)) {
            Text(compact ? "↑↓" : L("↑↓ escolher"))
                .accessibilityLabel(L("Escolher resultado com as setas"))
                .miniBoxTooltip(L("Escolher resultado com as setas"))
            Text(model.selected?.staysOpen == true ? L("↩ mudar") : model.selectedID?.hasPrefix("prism.quickchat.") == true ? L("↩ enviar") : L("↩ abrir"))
            Text(compact ? "Tab" : L("Tab filtrar"))
            if model.query.isEmpty, model.selected?.remove != nil { Text(compact ? "⌘⌫" : L("⌘⌫ tirar do histórico")) }
            Spacer(minLength: 0)
            Text(model.isFiltered ? L("Esc voltar") : L("Esc fechar"))
        }
    }
}

/// The part of the phrase that became a filter, or the one that waits for a click.
struct SearchReadingChip: View {
    @Environment(\.miniboxScale) private var metrics
    let model: CommandPaletteModel

    var body: some View {
        if let offer = model.offer {
            chip(model.name(of: offer), symbol: "plus", help: L("Usar o que entendi da frase")) { model.use(offer) }
        } else if let period = model.reading?.period {
            chip(period.name, symbol: "xmark", help: L("Mostrar qualquer data")) { model.dropPeriod() }
        }
    }

    private func chip(_ name: String, symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: metrics.space(6)) {
                Text(name).fontWeight(Calm.emphasis).foregroundStyle(Calm.primary.color)
                Image(systemName: symbol).imageScale(.small).foregroundStyle(Calm.secondary.color)
            }
            .font(metrics.font(Calm.caption)).lineLimit(1).fixedSize()
            .padding(.horizontal, metrics.space(10)).frame(height: metrics.controlHeight(30))
            .background(Calm.raised.color, in: RoundedRectangle(cornerRadius: Calm.smallRadius))
        }
        .buttonStyle(MiniBoxCalmButton()).miniBoxTooltip(help).accessibilityHint(help)
    }
}

/// What the selected one says, to be read without opening it.
private struct CalmSearchPreview: View {
    @Environment(\.miniboxScale) private var metrics
    let preview: MiniBoxSearchPreview

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.space(12)) {
                if let picture = preview.picture {
                    Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: Calm.smallRadius))
                        .frame(maxHeight: metrics.space(150), alignment: .leading).accessibilityHidden(true)
                }
                Text(preview.lead).font(metrics.font(Calm.body, weight: Calm.emphasis)).lineSpacing(3)
                ForEach(Array(preview.points.enumerated()), id: \.offset) { _, point in
                    Text(point).font(metrics.font(Calm.body)).foregroundStyle(Calm.secondary.color).lineSpacing(3)
                }
                if !preview.origin.isEmpty { Text(preview.origin).font(metrics.font(Calm.caption)).foregroundStyle(Calm.tertiary.color) }
            }
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).padding(metrics.space(16))
        }
        .accessibilityElement(children: .combine)
    }
}
