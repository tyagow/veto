import AppKit
import Foundation
@testable import MiniBoxBrainstorm
@testable import MiniBoxCore
@testable import MiniBoxPresentation
import os
@testable import MiniBoxRefine
import SwiftUI
import Testing

extension SharedSearchBarTests {
/// What was opened can be found and opened again. Invented content only, in folders of the test.
@Suite("History of what was opened", .serialized)
@MainActor
struct PresentationHistoryTests {
    private nonisolated static let deck = """
    {"essencia":"O Sul fez quase metade das entregas","imagem":null,"temas":[
    {"titulo":"Entregas","frase":"O Sul fez 310","natureza":"comparacao","itens":[{"rotulo":"Sul","valor":"310","fala":"O Sul fez 310","linha":1}],"linhas":[1]}]}
    """

    private final class Place {
        let folder = FileManager.default.temporaryDirectory.appending(path: "presentation-history-\(UUID().uuidString)")
        let name = "presentation-history-\(UUID().uuidString)"
        let defaults: UserDefaults
        init() { defaults = UserDefaults(suiteName: name)! }
        @MainActor func history() -> PresentationHistory { PresentationHistory(folder: folder, defaults: defaults) }
        deinit {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: name)
        }
    }

    private static func source(_ text: String = "O Sul fez 310 entregas.\nA etiquetagem atrasou três dias na Estação Aurora.", name: String = "Notas") -> PresentationSource {
        PresentationSource(kind: .selection, name: name, text: text)
    }

    private static func model(_ place: Place, _ history: PresentationHistory, asked: OSAllocatedUnfairLock<Int> = .init(initialState: 0), fails: Bool = false) -> PresentationStageModel {
        let planner = PresentationPlanner { _, _, _, _ in
            asked.withLock { $0 += 1 }
            if fails { throw MiniBoxAIRunnerError.emptyResponse }
            return Self.deck
        }
        return PresentationStageModel(planner: planner, preferences: PresentationPreferences(defaults: place.defaults), history: history)
    }

    @Test("A presentation is kept, and the other app opens it again without asking the AI")
    func reopens() async throws {
        let place = Place(), asked = OSAllocatedUnfairLock(initialState: 0)
        let first = Self.model(place, place.history(), asked: asked)
        first.present(Self.source())
        await first.work?.value
        first.clear()
        #expect(asked.withLock { $0 } == 1)

        // Another app, or the next day: nothing in memory.
        let history = place.history(), second = Self.model(place, history, asked: asked)
        let record = try #require(history.all.first)
        #expect(history.all.count == 1 && record.title == "O Sul fez quase metade das entregas")
        second.present(try #require(history.open(record.id)).source, saved: record)
        #expect(second.status == .ready && second.deck.themes.map(\.title) == ["Entregas"], "it is there at once")
        await second.work?.value
        #expect(asked.withLock { $0 } == 1)

        // The same text from a new shortcut is the same line, and still no request.
        let third = Self.model(place, place.history(), asked: asked)
        third.present(Self.source(name: "Safari"))
        #expect(third.status == .ready)
        await third.work?.value
        #expect(asked.withLock { $0 } == 1 && place.history().all.count == 1)

        // "De novo" asks again, and stays the same line.
        third.retry()
        await third.work?.value
        #expect(asked.withLock { $0 } == 2 && place.history().all.count == 1)
    }

    @Test("Closed before the AI answers, or without any AI, the text is still in the history")
    func keepsWithoutAnswer() async {
        let place = Place(), model = Self.model(place, place.history(), fails: true)
        model.present(Self.source())
        #expect(place.history().all.count == 1)
        await model.work?.value
        let record = place.history().all.first
        #expect(record?.deck == nil && record?.title == "O Sul fez 310 entregas.")
    }

    @Test("Turned off, nothing is written and nothing is found")
    func off() async {
        let place = Place(), history = place.history()
        history.isOn = false
        let model = Self.model(place, history)
        model.present(Self.source())
        await model.work?.value
        #expect(model.status == .ready && !FileManager.default.fileExists(atPath: place.folder.path))
    }

    @Test("The search finds the conclusion, the subjects and any word of the text, without accents")
    func search() async {
        let place = Place(), history = place.history()
        history.save(PresentationRecord(source: Self.source(), deck: PresentationDeck.parse(Self.deck)))
        history.save(PresentationRecord(source: Self.source("Pauta da reunião de segunda.", name: "Agenda")))
        var opened: UUID?
        func found(_ words: String) -> [MiniBoxSearchResult] { history.results(words) { opened = $0 } }
        #expect(found("").count == 2)
        #expect(found("metade").map(\.title) == ["O Sul fez quase metade das entregas"])
        #expect(found("reuniao").map(\.title) == ["Pauta da reunião de segunda."])
        // Only deep in the text: the line says why it was found.
        let deep = found("aurora tres")
        #expect(deep.count == 1 && deep[0].subtitle.contains("Estação Aurora"))
        #expect(found("inexistente").isEmpty)
        deep[0].perform()
        #expect(opened == history.all.first { $0.deck != nil }?.id)
        let preview = deep[0].preview?()
        #expect(preview?.lead == "O Sul fez quase metade das entregas" && preview?.points == ["Entregas: O Sul fez 310"])
    }

    @Test("The picture is kept apart, readable only by this user, and comes back with the presentation")
    func picture() async throws {
        let place = Place(), history = place.history(), chart = try PresentationStageTests.chart()
        let record = PresentationRecord(source: PresentationSource(kind: .screen, name: "Planilha", text: "Entregas", image: chart), deck: PresentationDeck.parse(Self.deck))
        history.save(record)
        let file = place.folder.appending(path: "\(record.id.uuidString).picture")
        for _ in 0..<400 where !FileManager.default.fileExists(atPath: file.path) { try await Task.sleep(for: .milliseconds(5)) }
        let json = try String(contentsOf: place.folder.appending(path: "\(record.id.uuidString).json"), encoding: .utf8)
        #expect(json.count < 4_000, "the picture is not inside the text")
        let back = try #require(place.history().open(record.id))
        #expect(back.source.image.flatMap(NSImage.init(data:)) != nil && back.source.lines == record.source.lines && back.deck == record.deck)
        let mode = try FileManager.default.attributesOfItem(atPath: place.folder.appending(path: "\(record.id.uuidString).json").path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        // A large photo gets smaller and stays a picture.
        let small = PresentationHistory.small(chart, longest: 300, enough: 10)
        #expect(small.count <= chart.count && NSImage(data: small) != nil)
    }

    @Test("Only the newest stay, and a broken file does not hide the others")
    func limit() throws {
        let place = Place(), history = place.history()
        for number in 0..<3 { history.save(PresentationRecord(opened: Date(timeIntervalSince1970: Double(number)), source: Self.source("Texto número \(number)"))) }
        try Data("{".utf8).write(to: place.folder.appending(path: "\(UUID().uuidString).json"))
        #expect(place.history().all.map { $0.source.lines[0] } == ["Texto número 2", "Texto número 1", "Texto número 0"])
        #expect(history.count == 3)
    }

    @Test("The list begins with what was opened, by day, and what can be done comes after")
    func byDay() {
        let search = MiniBoxCommandSearch.shared, id = "test.history.\(UUID())", now = Date(timeIntervalSince1970: 1_797_700_000)
        var removed: [String] = []
        let items: [(String, Double?)] = [("Ação", nil), ("Velho", 40), ("Ontem", 1), ("Agora", 0), ("Semana", 4)]
        search.registerProvider(id: id) { query in
            var found: [MiniBoxSearchResult] = []
            for (title, days) in items where !removed.contains(title) {
                guard let score = MiniBoxCommandSearch.matchScore(query: query, title: title) else { continue }
                let date = days.map { now.addingTimeInterval(-$0 * 86_400) }
                found.append(MiniBoxSearchResult(id: "\(id).\(title)", title: title, subtitle: "", category: .studio, symbolName: "star", score: score, date: date,
                                                 preview: { MiniBoxSearchPreview(lead: title) }, remove: { removed.append(title) }, perform: {}))
            }
            return found
        }
        defer { search.unregisterProvider(id: id) }
        let model = CommandPaletteModel(layout: .history) { now }
        // Other suites may have their own results: only the ones of this test count.
        model.category = .studio
        func mine() -> [String] { model.sections.flatMap { section in section.items.filter { $0.id.hasPrefix(id) }.map { "\(section.title): \($0.title)" } } }
        #expect(mine() == ["Hoje: Agora", "Ontem: Ontem", "Últimos 7 dias: Semana", "Antes: Velho", "Fazer: Ação"])
        #expect(model.preview?.lead == model.selected?.title)
        if let first = model.results.first(where: { $0.id.hasPrefix(id) }) { model.remove(first) }
        #expect(removed == ["Agora"] && mine().first == "Ontem: Ontem" && model.selected != nil)
        model.query = "ontem"
        #expect(mine() == [": Ontem"])
    }

    @Test("A row found later takes its place: first when nothing was chosen, and the chosen row stays chosen")
    func laterRows() {
        let search = MiniBoxCommandSearch.shared, id = "test.later.\(UUID())"
        var hasMore = false
        search.registerProvider(id: id) { query in
            ((hasMore ? [("Achado depois", 70)] : []) + [("Primeira", 40), ("Segunda", 30)]).map { MiniBoxSearchResult(id: id + $0.0, title: $0.0, subtitle: "", category: .studio, symbolName: "star", score: $0.1, perform: {}) }
        }
        defer { search.unregisterProvider(id: id) }
        let model = CommandPaletteModel(layout: .history)
        search.onMore[ObjectIdentifier(model)] = { [weak model] in model?.refreshWithMore() }
        defer { search.onMore[ObjectIdentifier(model)] = nil }
        model.category = .studio
        model.query = id
        func ours() -> [String] { model.results.filter { $0.id.hasPrefix(id) }.map(\.title) }
        #expect(ours() == ["Primeira", "Segunda"])
        hasMore = true
        search.foundMore()
        #expect(ours() == ["Achado depois", "Primeira", "Segunda"] && model.selectedID == model.results.first?.id)
        model.move(1)
        let chosen = model.selectedID
        search.foundMore()
        #expect(model.selectedID == chosen)
    }

    @Test("A refined text comes back with its original, and can be taken out")
    func refined() throws {
        let place = Place(), store = RefineStore(defaults: place.defaults)
        let item = RefineHistoryItem(templateName: "Claro", templateSymbol: "wand.and.stars", sourceAppName: "Notas", originalText: "texto ruim da oficina", refinedText: "## Texto bom da **oficina**\n\n- Abre às 9 h", engineLabel: "Local", elapsedMs: 10)
        store.recordHistory(item)
        let controller = RefinePanelController(store: store)
        controller.registerSearch()
        defer { MiniBoxCommandSearch.shared.unregisterProvider(id: "refine") }
        let found = MiniBoxCommandSearch.shared.search(query: "ruim oficina", category: .refine)
        #expect(found.map(\.title) == ["Texto bom da oficina · Abre às 9 h"], "the words, without the Markdown")
        #expect(found.first?.preview?()?.points == ["Texto bom da oficina", "Abre às 9 h"])
        found.first?.remove?()
        #expect(RefineStore(defaults: place.defaults).history.isEmpty)
    }

    @Test("A talk of the studio comes back as it was")
    func talk() throws {
        let place = Place(), store = BrainstormStore(folder: place.folder)
        var record = BrainstormRecord()
        record.turns = [BrainstormThinker.Turn(isPerson: true, text: "Quero uma oficina aberta no sábado")]
        try store.save(record)
        let session = BrainstormSession(store: store)
        session.goOn(with: try #require(store.all().first))
        #expect(session.record.id == record.id && session.record.turns == record.turns)
        session.end()
        #expect(store.all().count == 1)
    }

    @Test("Writes PNG previews", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_RENDER_PREVIEWS"] == "1"))
    func previews() async throws {
        let env = ProcessInfo.processInfo.environment
        let directory = URL(fileURLWithPath: env["MINIBOX_PREVIEW_DIR"] ?? FileManager.default.temporaryDirectory.path, isDirectory: true)
        UserDefaults.standard.set(true, forKey: MiniBoxCalmLook.key)
        defer { UserDefaults.standard.removeObject(forKey: MiniBoxCalmLook.key) }
        let place = Place(), history = place.history(), now = Date()
        var chart = PresentationRecord(opened: now.addingTimeInterval(-600), source: PresentationSource(kind: .screen, name: "Planilha", text: "Entregas por oficina em novembro", image: try PresentationStageTests.chart()))
        chart.deck = PresentationDeck.parse(Self.deck)
        history.save(chart)
        history.save(PresentationRecord(opened: now.addingTimeInterval(-90_000), source: Self.source("Pauta da reunião de segunda.\nEscolher a transportadora da Estação Aurora.\nFechar o saldo de novembro.", name: "Agenda")))
        history.save(PresentationRecord(opened: now.addingTimeInterval(-400_000), source: Self.source("A transportadora Rota Verde cobra R$ 19,80 por entrega.", name: "Safari")))
        try await Task.sleep(for: .milliseconds(300))
        let search = MiniBoxCommandSearch.shared, id = "test.previews"
        search.registerProvider(id: id) { query in
            history.results(query) { _ in } + [("Refinar", "Melhora o texto marcado", "⌥⇧R"), ("Minha tela", "Apresenta a janela da frente", "⌥⇧P")].compactMap { title, detail, keys in
                MiniBoxCommandSearch.matchScore(query: query, title: title, subtitle: detail).map {
                    MiniBoxSearchResult(id: title, title: title, subtitle: detail, category: .action, symbolName: "star", badge: keys, score: $0) {}
                }
            }
        }
        defer { search.unregisterProvider(id: id) }
        search.registerTextSize()
        defer { search.unregisterProvider(id: "minibox.text") }
        let yesterday = #"{"faz":"achar","tipo":"apresentacao","palavras":"reunião"}"#
        for (name, query, text, answer) in [("home", "", 1.0, ""), ("search", "transportadora", 1.0, ""), ("none", "xyzw", 1.0, ""), ("large", "", 1.44, ""),
                                            ("phrase", "o que apresentei ontem da reunião", 1.0, yesterday), ("phrase-large", "o que apresentei ontem da reunião", 1.44, yesterday),
                                            ("phrase-offer", "apresentei ontem da reunião", 1.0, yesterday), ("phrase-rest", "o que apresentei ontem da girafa", 1.0, #"{"faz":"achar","tipo":"apresentacao","palavras":"girafa"}"#),
                                            ("phrase-action", "não consigo ler isso", 1.0, #"{"faz":"acao","acao":1}"#)] {
            let model = CommandPaletteModel(layout: .history, patience: .seconds(60), read: { SearchReading(answer: answer, query: $0, actions: ["text.bigger"]) })
            model.query = query
            model.refresh()
            if name == "phrase-offer" { model.move(1) }
            for _ in 0..<200 where !answer.isEmpty && model.reading == nil && model.offer == nil { try await Task.sleep(for: .milliseconds(10)) }
            let size = CommandPaletteController.placement(text: text, pointer: CGPoint(x: 700, y: 500), screens: [(CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 0, y: 0, width: 1512, height: 949))],
                                                          size: CommandPaletteController.historySize, share: 0.64)!.frame.size
            let host = NSHostingView(rootView: CommandPaletteView(model: model) { _ in }.environment(\.miniboxScale, MiniBoxScaleMetrics(text: text)).frame(width: size.width, height: size.height))
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(400))
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            try #require(image.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("history-\(name).png"))
        }
    }
}
}
