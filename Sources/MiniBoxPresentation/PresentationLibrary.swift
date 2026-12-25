import MiniBoxCore
import SwiftUI

/// The templates, alive, for the reader to pick. More than one may be used in the same category; the stage then takes
/// the one the text has the data for, and alternates when there are several subjects of that kind.
struct PresentationLibrary: View {
    @Environment(\.presentationStyle) private var style
    @Environment(\.presentationLayout) private var layout
    let model: PresentationStageModel
    @State private var category: PresentationNature?

    var body: some View {
        let palette = style.palette, gap = 24 * layout.u
        VStack(alignment: .leading, spacing: gap) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Biblioteca").font(style.font(50 * layout.u * style.large, .bold)).accessibilityAddTraits(.isHeader)
                    Text("Escolha como você gosta de ver cada tipo de informação. Pode ser mais de um.")
                        .font(style.font(23 * layout.u * style.text)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 20)
                PresentationChip(title: "Pronto", symbol: "checkmark", selected: true) { model.panel = nil }
            }
            FlowWrapRow(spacing: 8, alignment: .leading) {
                PresentationChip(title: "Todas", selected: category == nil) { category = nil }
                ForEach(PresentationNature.allCases) { nature in
                    PresentationChip(title: nature.title, selected: category == nature) { category = nature }
                }
            }
            GeometryReader { geometry in
                let columns = geometry.size.width > geometry.size.height * 3.4 ? 4 : geometry.size.width < 760 * style.control ? 1 : 2
                let width = (geometry.size.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
                let rows = CGFloat((PresentationTemplate.allCases.count + columns - 1) / columns)
                // With more rows than fit, the next one shows its top, so it is clear that there is more.
                let high = max((rows > 2 ? 250 : 330) * style.control, rows > 2 ? (geometry.size.height - 2 * gap) / 2.3 : (geometry.size.height - gap * (rows - 1)) / rows)
                ScrollView(.vertical) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: gap), count: columns), alignment: .leading, spacing: gap) {
                        ForEach(PresentationTemplate.allCases) { template in
                            PresentationLibraryCard(model: model, template: template, category: category, size: CGSize(width: width, height: high)).frame(width: width, height: high)
                        }
                    }
                }
                .scrollDisabled(high * rows + gap * (rows - 1) <= geometry.size.height + 1)
            }
        }
        .foregroundStyle(palette.paperInk.color)
        .padding(layout.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.paper.color)
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityElement(children: .contain)
    }
}

private struct PresentationLibraryCard: View {
    @Environment(\.presentationStyle) private var style
    @Environment(\.presentationLayout) private var layout
    let model: PresentationStageModel
    let template: PresentationTemplate
    let category: PresentationNature?
    let size: CGSize

    var body: some View {
        let palette = style.palette, preferences = model.preferences, scope = PresentationPreferences.scope(template, in: category)
        let isUsed = preferences.uses(template, in: category), canRemove = preferences.canRemove(template, in: category)
        let inUse = scope.filter { preferences.library[$0]?.contains(template) == true }.count
        // A low card puts the words beside the example, so the example keeps the shape of a screen.
        let isLow = size.width > size.height * 1.75, pad = 18 * layout.u
        let arrange = isLow ? AnyLayout(HStackLayout(alignment: .top, spacing: 22 * layout.u)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12 * layout.u))
        let words = isLow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14 * layout.u)) : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        arrange {
            PresentationPreview(template: template)
                .frame(width: isLow ? min((size.height - 2 * pad) * 1.6, size.width * 0.6) : nil)
                .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
                .opacity(scope.isEmpty ? 0.3 : 1)
            words {
                VStack(alignment: .leading, spacing: 3) {
                    Text(template.title).font(style.font(27 * layout.u * style.control, .bold))
                    Text(scope.isEmpty ? "Não serve para \(category?.title ?? "")." : template.summary)
                        .font(style.font(19 * layout.u * style.control)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                PresentationChip(title: isUsed ? "Usando" : inUse > 0 && scope.count > 1 ? "Usar em todas" : "Usar", symbol: isUsed ? "checkmark" : "plus", selected: isUsed) {
                    preferences.toggle(template, in: category)
                }
                .disabled(scope.isEmpty || isUsed && !canRemove)
                .help(isUsed && !canRemove ? "É o único desta categoria. Escolha outro antes de tirar este." : "")
            }
        }
        .padding(pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.raised.color, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.floating))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.floating).strokeBorder(palette.paperInk.color, lineWidth: isUsed ? 4 : 0))
        .accessibilityElement(children: .contain).accessibilityLabel(template.title)
    }
}

/// A template at work on an invented text. It goes through its sentences by itself.
struct PresentationPreview: View {
    @Environment(\.presentationStyle) private var style
    let template: PresentationTemplate
    @State private var engine = PresentationEngine()
    @State private var beat = 0

    var body: some View {
        let window = Self.window(template)
        var plain = style
        plain.text = 1
        plain.spacing = 1
        plain.least = 0
        let small = plain, screen = PresentationScreen(layer: .theme, windows: [window], selected: 0, beat: beat)
        return TimelineView(.animation(minimumInterval: 1 / 40, paused: style.motion != .full)) { time in
            Canvas { context, size in
                engine.show(screen, style: small)
                if engine.isFresh { engine.settle(size: size) }
                engine.advance(to: time.date, size: size)
                engine.draw(in: context)
            }
        }
        .accessibilityElement().accessibilityLabel("Exemplo de \(template.title)")
        .task {
            // Without motion the example stays on its last sentence.
            guard style.motion == .full else { beat = window.beats.count - 1; return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.8))
                beat = (beat + 1) % window.beats.count
            }
        }
    }

    static func window(_ template: PresentationTemplate) -> PresentationScreen.Window {
        let theme = switch template {
        case .sentence:
            PresentationTheme(id: 0, title: "Entregas", line: "O Sul fez quase metade das entregas.", nature: .comparacao, items: [
                .init(label: "Sul", value: "310", sentence: "Foram 310 entregas só no Sul."), .init(label: "Leste", value: "190"),
                .init(label: "Norte", value: "120"), .init(label: "Oeste", value: "75")])
        case .worlds:
            PresentationTheme(id: 0, title: "Transportadora", nature: .decisao, items: [.init(label: "Ficar com a atual"), .init(label: "Trocar para a Rota Verde")],
                              rows: [.init(label: "Frete", values: ["R$ 23,10", "R$ 19,80"]), .init(label: "Multa", values: ["Sem multa", "R$ 4.500"]), .init(label: "Adaptação", values: ["Nenhuma", "12 dias"])])
        case .wheel:
            PresentationTheme(id: 0, title: "Datas", nature: .tempo, items: [
                .init(label: "Prazo", value: "11 de novembro", sentence: "A migração devia acabar aqui."), .init(label: "Fim", value: "14 de novembro", sentence: "Ela acabou 3 dias depois."),
                .init(label: "Resposta", value: "22 de dezembro", sentence: "Responder à Rota Verde.")])
        case .machine:
            PresentationTheme(id: 0, title: "Fechar o mês", line: "Três passos e o mês fecha.", nature: .passos, items: [
                .init(label: "Saldo", sentence: "Confira o saldo da oficina."), .init(label: "Notas", sentence: "Emita as notas pendentes."), .init(label: "Resumo", sentence: "Envie o resumo ao Caio.")])
        case .reason, .next, .page:
            PresentationTheme(id: 0, title: "O que fazer", nature: .tarefa, items: [
                .init(label: "Rota Verde", value: "22 de dezembro", sentence: "Responda à Rota Verde.", context: "O frete subiu para R$ 23,10. Ela cobra R$ 19,80."),
                .init(label: "Saldo", sentence: "Confira o saldo da oficina Leste.", context: "A oficina ficou dois dias sem pedidos."),
                .init(label: "Resumo", sentence: "Envie o resumo do mês.", context: "É o último passo para fechar o mês.", who: "o Caio")])
        }
        return .init(theme: theme, template: template, beats: theme.beats(template))
    }
}
