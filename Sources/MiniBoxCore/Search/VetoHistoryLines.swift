import SwiftUI

extension SearchReading {
    init?(periodOnly query: String, now: Date) {
        guard let found = SearchPeriod.find(in: MiniBoxCommandSearch.folded(query), now: now),
              found.rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        intent = .find
        period = found.period
    }
}

extension MiniBoxSearchResult {
    @MainActor package var historyContext: MiniBoxChatContext {
        let info = preview?()
        let body = ([info?.lead ?? subtitle] + (info?.points ?? []) + [info?.origin ?? ""])
            .filter { !$0.isEmpty }.joined(separator: "\n")
        return MiniBoxChatContext(id: "veto:history:" + id, sourceAppID: "history", sourceItemID: id,
                                  kind: .other, title: title, body: body.isEmpty ? title : body)
    }
}

enum VetoSearchCoverage {
    static func counts(_ results: [MiniBoxSearchResult]) -> [(MiniBoxSearchCategory, Int)] {
        let groups = Dictionary(grouping: results, by: \.category)
        return MiniBoxSearchCategory.allCases.compactMap { category in
            guard category != .action, let count = groups[category]?.count else { return nil }
            return (category, count)
        }
    }
}

struct VetoHistoryLines: View {
    @Bindable var model: CommandPaletteModel
    var focus: FocusState<Bool>.Binding
    let onRun: (MiniBoxSearchResult) -> Void
    let onAsk: (@MainActor (MiniBoxSearchResult) -> Void)?
    let close: () -> Void
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme
    @State private var clock = VetoBridgeClock()
    @State private var voice = MiniBoxVoiceDictationController()

    private var header: VetoContextHeader {
        let query = model.query
        let category = model.category?.title
        let label = model.reading != nil ? L("Entendi", use: "reading") : query.isEmpty ? L("Mostrando") : L("Procurando")
        let title = model.reading.map(model.name) ?? (query.isEmpty ? category ?? L("Tudo, do mais novo ao mais antigo") : "“\(query)”")
        let n = model.results.count
        return VetoContextHeader(L("Buscar"), context: [(label, title), (L("Achei"), n == 1 ? L("1 item") : n == 0 ? L("Nada") : L("\(n) itens"))], back: model.showsMoreHistory) {
            if model.showsMoreHistory { model.showsMoreHistory = false } else { close() }
        }
    }

    private func footer(slots: Int) -> VetoFooter {
        let extra = model.results.count - slots
        let more = extra > 0 ? VetoAction(extra == 1 ? L("Mais 1 linha") : L("Mais \(extra) linhas")) { model.showsMoreHistory.toggle() } : nil
        let open = model.selected.map { _ in VetoAction(L("Abrir de novo")) { model.openSelection(onRun) } }
        var other = [VetoAction]()
        if let ask = model.askAction(onAsk) { other.append(ask) }
        if let offer = model.offer {
            other.append(VetoAction(L("Usar ") + model.name(of: offer)) { model.use(offer) })
        }
        if let selected = model.selected, selected.remove != nil {
            other.append(VetoAction(L("Apagar")) { model.remove(selected) })
        }
        return VetoFooter(open ?? VetoAction(model.isFiltered ? L("Limpar busca") : L("Pronto")) {
            if !model.goBack() { close() }
        }, secondary: other, note: voice.state.errorMessage ?? L("Fica só neste Mac"), more: more)
    }

    private func firstSlot(_ count: Int) -> Int {
        let selected = model.results.firstIndex { $0.id == model.selectedID } ?? 0
        return min(selected / count * count, max(0, model.results.count - count))
    }

    @ViewBuilder private func results(_ layout: VetoSheetLayout) -> some View {
        let count = max(1, layout.lineSlots)
        let all = model.results
        let first = firstSlot(count)
        let color = VetoTrace.palette(scheme)
        VStack(alignment: .leading, spacing: 12) {
            VetoField(L("O que você procura?"), text: $model.historyQuery, voice: voice, focus: focus)
            if all.isEmpty {
                VetoLine(model.emptyTitle,
                         support: model.isFiltered ? model.coverage : L("Também o que você escrever, pensar e perguntar."),
                         id: "empty", state: .on) {}
            } else {
                let rowHeight = max(44, (layout.left.height - 60 * metrics.text - CGFloat(count) * 12) / CGFloat(count))
                ForEach(0..<count, id: \.self) { slot in
                    let i = first + slot
                    if all.indices.contains(i) {
                        let item = all[i]
                        let active = model.selectedID == item.id
                        let day = item.date.map { MiniBoxMoment.group($0) }
                        let label = [day, item.category.title, item.subtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                        Button {
                            model.showsMoreHistory = false
                            model.selectedID = item.id
                            clock.start(still: model.traceStill())
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 12) {
                                    VetoText(item.title, role: .item, id: item.id + ".title", weight: .semibold)
                                        .lineLimit(1).layoutPriority(1)
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .foregroundStyle(active ? color.focus.color : color.quiet.color)
                                        .opacity(active ? 0.6 + 0.4 * clock.bridge : 0.65)
                                }
                                ViewThatFits(in: .horizontal) {
                                    VetoText(label, role: .caption, id: item.id + ".detail").fixedSize()
                                    VetoText([day, item.category.title].compactMap { $0 }.joined(separator: " · "),
                                             role: .caption, id: item.id + ".category")
                                }.foregroundStyle(color.quiet.color)
                            }.frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight, alignment: .leading)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .miniBoxIconLabel(name: L("Ver a prévia de ") + item.title)
                    } else { Color.clear.frame(height: rowHeight) }
                }
            }
        }.onHover { model.isPointing = $0 }
    }

    @ViewBuilder private var preview: some View {
        if let row = model.selected {
            let value = model.preview
            VetoText(value?.lead ?? row.title, role: .title, id: row.id + ".lead")
            if let image = value?.picture { Image(nsImage: image).resizable().scaledToFit() }
            ForEach(Array((value?.points ?? [row.subtitle]).enumerated()), id: \.offset) { i, point in
                VetoText(point, role: .body, id: row.id + ".point.\(i)")
            }
            if let source = value?.origin, !source.isEmpty { VetoText(source, role: .caption, id: row.id + ".origin") }
        } else if model.isFiltered {
            VetoText(L("Nenhum resultado"), role: .title, id: "none")
            VetoText(model.coverage, role: .body, id: "coverage")
        } else {
            VetoText(L("O que entra no histórico"), role: .title, id: "empty.title")
            VetoText(L("Leituras, textos, ideias e perguntas ficam neste Mac."), role: .body, id: "empty.body")
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = VetoSheetLayout(size: proxy.size, form: .cheia, text: metrics.text)
            VetoSheet(.cheia, header: header, footer: footer(slots: layout.lineSlots)) { layout in
                results(layout)
            } place: { layout in
                VetoProofPlace(count: 0, selected: nil) { _ in
                    if model.showsMoreHistory {
                        let slots = max(1, layout.lineSlots)
                        let first = firstSlot(slots)
                        ForEach(Array(model.results.enumerated()), id: \.element.id) { i, item in
                            if !(first..<(first + slots)).contains(i) {
                                Button {
                                    model.selectedID = item.id
                                    model.showsMoreHistory = false
                                } label: {
                                    VetoText(item.title, role: .item, id: "more." + item.id)
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                }.buttonStyle(.plain).miniBoxIconLabel(name: L("Ver a prévia de ") + item.title)
                            }
                        }
                    } else { preview }
                }
            }
        }
        .onAppear { clock.start(still: true) }
        .onChange(of: model.isPresented) {
            if !model.isPresented { voice.stopListening(commitFinal: false) }
        }
        .onChange(of: model.selectedID) {
            model.showsMoreHistory = false
            clock.start(still: model.traceStill())
        }
    }
}
