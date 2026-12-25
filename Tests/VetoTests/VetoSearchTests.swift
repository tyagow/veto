import SwiftUI
import Testing
@testable import MiniBoxCore

@MainActor
struct VetoSearchTests {
    static let query = "o que refinei ontem"

    static func model(_ screen: VetoScreen, perform: @escaping (String) -> Void = { _ in }) -> CommandPaletteModel {
        let search = MiniBoxCommandSearch()
        let now = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        search.registerProvider(id: "demo") { q in
            guard screen != .buscarVazio else { return [] }
            let data: [(String, String, MiniBoxSearchCategory, Date)] = [
                ("Contrato da Orbe", "A taxa cai de 2,9% para 2,3%. São R$ 7.440 a menos por mês.", .refine, yesterday),
                ("Entregas de novembro", "Quatro regiões", .presentation, yesterday.addingTimeInterval(-5000)),
                ("Falha no login", "Avisar os clientes", .refine, yesterday),
                ("Baterias para bicicletas", "Quatro opções", .presentation, now),
                ("Quedas da Orbe", "Preparar uma alternativa", .studio, now)
            ]
            return data.enumerated().compactMap { i, row in
                let (title, detail, category, date) = row
                guard q.isEmpty || title.localizedCaseInsensitiveContains(q) else { return nil }
                return MiniBoxSearchResult(id: "orbe\(i)", title: title, subtitle: detail, category: category, symbolName: "doc.text",
                                           date: date, preview: { MiniBoxSearchPreview(lead: title, points: [detail], origin: category.rawValue) },
                                           perform: { perform(title) })
            }
        }
        let model = CommandPaletteModel(layout: .history, search: search, now: { now })
        switch screen {
        case .buscarPalavra: model.query = "orbe"
        case .buscarFrase:
            model.query = query
            if let found = SearchReading(answer: #"{"faz":"achar","tipo":"refinado","palavras":""}"#, query: query, actions: [], now: now) {
                model.use(found)
            }
        case .buscarNada: model.query = "pneu"
        default: model.refresh()
        }
        return model
    }

    @Test func searchAndOpen() async throws {
        var opened = "", asked = ""
        let model = Self.model(.buscarFrase) { opened = $0 }
        #expect(model.category == .refine && model.reading?.period?.name == "Ontem")
        #expect(model.results.count == 2 && model.results.allSatisfy { $0.category == .refine })
        let item = try #require(model.selected)
        model.openSelection { $0.perform() }
        #expect(opened == item.title)
        #expect(model.askAction(nil) == nil)
        model.askAction { asked = $0.title }?.perform()
        #expect(asked == opened)
        let yesterday = Self.model(.buscar)
        yesterday.historyQuery = "ontem"
        yesterday.finishTyping()
        #expect(yesterday.reading?.period?.name == "Ontem" && yesterday.results.contains { $0.title == "Falha no login" })
        let actions = CommandPaletteModel(search: MiniBoxCommandSearch())
        #expect(actions.askAction { _ in } == nil)
        let current = model.results.map(\.id)
        model.historyQuery = "pneu"
        #expect(model.results.map(\.id) == current)
        for _ in 0..<400 where model.query != "pneu" { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.results.isEmpty && model.coverage.contains("Refinados 2") && model.coverage.contains("Estúdio 1"))
        #expect(model.emptyTitle == "Onde eu procurei")
        #expect(Self.model(.buscarVazio).emptyTitle == "O que você ler aparece aqui")
    }

    static func actions() -> CommandPaletteModel {
        let service = MiniBoxCommandSearch()
        service.registerProvider(id: "demo") { _ in
            let quote = "A taxa cai de 2,9% para 2,3%. São R$ 7.440 a menos por mês."
            var rows = ["Contrato da Orbe", "Entregas de novembro", "Falha no login", "Baterias para bicicletas"].enumerated().map { i, title in
                MiniBoxSearchResult(id: "orbe\(i)", title: title, subtitle: i == 0 ? quote : "Novembro",
                                    category: i == 0 ? .refine : .presentation, symbolName: "doc.text",
                                    date: .now.addingTimeInterval(Double(-86400-i*5000)), perform: {})
            }
            rows.append(.init(id: "action.prism", title: "Chat", subtitle: "Perguntar", category: .action, symbolName: "bubble.left", perform: {}))
            rows.append(.init(id: "place.radar", title: "Radar", subtitle: "Abrir o Radar", category: .action, symbolName: "dot.radiowaves.left.and.right", perform: {}))
            return rows
        }
        let model = CommandPaletteModel(search: service)
        model.refresh()
        return model
    }
}

extension VetoShiftTests {
    @Test func historySheets() async throws {
        var comparisons = 0, largest: CGFloat = 0
        for screen in VetoScreen.allCases where screen.rawValue.hasPrefix("buscar") {
            for (w,h) in VetoSheetLayoutTests.screens {
                for scale in VetoSheetLayoutTests.scales {
                    for dark in [false, true] {
                        try autoreleasepool {
                            let size = CGSize(width: w, height: h)
                            let model = VetoSearchTests.model(screen)
                            let view = CommandPaletteView(model: model, onRun: { _ in }, onAsk: { _ in })
                            let window = VetoTestWindow(view, screen: size, form: .cheia, scale: scale, dark: dark)
                            defer { window.window.contentView = nil }
                            try window.transition { _ in }
                            try window.photo(screen.rawValue)
                            try window.transition { if $0 == 1 { model.historyQuery += "x" } }
                            model.historyQuery = model.query
                            if model.results.count > 1 { try window.transition(opening: true) { if $0 == 1 { model.move(1) } } }
                            if model.results.count > window.layout.lineSlots {
                                try window.transition(opening: true) { if $0 == 1 { model.showsMoreHistory = true } }
                                try window.transition(opening: true) { if $0 == 1 { _ = model.goBack() } }
                            }
                            largest = max(largest, window.shift)
                            comparisons += window.comparisons
                            if screen == .buscar, ProcessInfo.processInfo.environment["VETO_FOTOS"] != nil {
                                let bounds = CGRect(origin: .zero, size: size)
                                let frame = try #require(CommandPaletteController.placement(text: scale, pointer: CGPoint(x: 110, y: 200), screens: [(bounds,bounds)])).frame
                                let actions = CommandPaletteView(model: VetoSearchTests.actions(), onRun: { _ in })
                                    .environment(\.miniboxShellNativeBlur, false)
                                let palette = VetoTestWindow(actions, screen: size, form: .cheia, scale: scale, dark: dark, size: frame.size)
                                defer { palette.window.contentView = nil }
                                try palette.photo("minibox-actions")
                            }
                        }
                        await Task.yield()
                    }
                }
            }
        }
        #expect(comparisons > 0)
        print("Buscar · \(largest) pt · \(comparisons) comparações")
    }
}
