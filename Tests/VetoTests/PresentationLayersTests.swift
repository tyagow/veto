import Foundation
@testable import MiniBoxPresentation
import os
import Testing

/// The layers of the private AI: the map first, then the points of one subject at a time. Invented content only.
@Suite("Layers of the presentation")
@MainActor
struct PresentationLayersTests {
    private nonisolated static let text = (1...30).map { "Linha \($0): a oficina Aurora registrou 120 entregas no Norte, 310 no Sul e um atraso de três dias na etiquetagem." }.joined(separator: "\n")
    private nonisolated static let map = """
    {"essencia":"O Sul entrega mais","imagem":null,"temas":[
    {"titulo":"Responder","frase":"A oficina espera você","natureza":"tarefa","itens":[{"rotulo":"Atraso","valor":"três dias","fala":"Explique o atraso","linha":1}],"linhas":[1]},
    {"titulo":"Entregas","frase":"O Sul fez mais","natureza":"comparacao","itens":[],"linhas":[2]},
    {"titulo":"Etiquetas","frase":"A etiquetagem atrasou","natureza":"causa","itens":[],"linhas":[3]}]}
    """
    private nonisolated static let points = #"{"itens":[{"rotulo":"Norte","valor":"120","fala":"O Norte fez 120","linha":2},{"rotulo":"Sul","valor":"310","fala":"O Sul fez 310","linha":2},{"rotulo":"Leste","valor":"777","fala":"O Leste fez 777","linha":2}],"quadro":[],"porque":"Custa 999","acao":""}"#

    private final class Asked: Sendable {
        private let all = OSAllocatedUnfairLock(initialState: [String]())
        func add(_ text: String) -> Int { all.withLock { $0.append(text); return $0.count } }
        var list: [String] { all.withLock { $0 } }
    }

    private static func source(_ text: String = text) -> PresentationSource { PresentationSource(kind: .selection, name: "Notas", text: text) }

    private static func model(_ asked: Asked, gate: AsyncStream<Void>? = nil, details: @escaping @Sendable (Int) throws -> String) -> PresentationStageModel {
        let gate = gate.map { stream in OSAllocatedUnfairLock(uncheckedState: stream.makeAsyncIterator()) }
        let planner = PresentationPlanner { _, user, _, _ in
            let number = asked.add(user)
            if number == 1 { return Self.map }
            if let gate { var turn = gate.withLockUnchecked { $0 }; _ = await turn.next() }
            return try details(number)
        }
        let preferences = PresentationPreferences(defaults: UserDefaults(suiteName: "presentation-layers-\(UUID().uuidString)")!)
        return PresentationStageModel(planner: planner, preferences: preferences)
    }

    private static func until(_ holds: () -> Bool) async {
        for _ in 0..<400 where !holds() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test("A long text comes as a map and then one subject at a time, the most important first")
    func order() async {
        let asked = Asked(), model = Self.model(asked) { _ in Self.points }
        model.present(Self.source())
        await model.work?.value
        let list = asked.list
        #expect(list.count == 3)
        #expect(list[0].hasSuffix(PresentationPlanner.map))
        #expect(list[1].contains("“Entregas” (O Sul fez mais)") && list[2].contains("“Etiquetas” (A etiquetagem atrasou)"))
        // The same beginning in every request: the server does not read the material again.
        let material = PresentationPlanner.prompt(Self.source(), hasImage: false)
        #expect(list.allSatisfy { $0.hasPrefix(material) })
        let themes = model.deck.themes
        #expect(themes.map(\.title) == ["Responder", "Entregas", "Etiquetas"] && themes.map(\.id) == [0, 1, 2])
        // What the text does not state never enters, also in the second layer.
        #expect(themes[1].items.map(\.value) == ["120", "310", ""] && themes[1].items.allSatisfy { !$0.sentence.contains("777") } && themes[1].why.isEmpty)
        #expect(themes.allSatisfy { !$0.isBrief } && model.status == .ready)
    }

    @Test("A style of the app saved in another language is still the same style, and one of the person stays as it was")
    func savedStyles() throws {
        let saved = #"{"id":"deep","name":"Deep","depth":"Aprofundada","instructions":""}"#
        #expect(try JSONDecoder().decode(ReadingStyle.self, from: Data(saved.utf8)) == .deep)
        let own = ReadingStyle(name: "Operações", depth: .short, instructions: "Priorize entregas")
        #expect(try JSONDecoder().decode(ReadingStyle.self, from: JSONEncoder().encode(own)) == own)
    }

    @Test("A number in English words is a claim too")
    func englishNumbers() {
        #expect(PresentationNumber.claimed(in: "Twelve clients left in fifteen days.") == ["12.0", "15.0"])
        #expect(PresentationNumber.stated(in: "The contract lasts twelve months.").contains("12.0"))
        #expect(PresentationNumber.claimed(in: "Twenty-four clients, twenty days, vinte e cinco casas.") == ["24.0", "20.0", "20.0", "5.0"])
        #expect(PresentationNumber.stated(in: "Twenty-four clients") == ["24.0"])
    }

    @Test("Changing depth reruns the same material without changing the default or reusing the wrong reading")
    func styles() async throws {
        let domain = UUID().uuidString, defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let preferences = PresentationPreferences(defaults: defaults)
        let style = ReadingStyle(name: "Operações", depth: .deep, instructions: "Priorize entregas")
        preferences.saveStyle(style, replacing: nil)
        preferences.defaultStyle = style
        let reloaded = PresentationPreferences(defaults: defaults)
        #expect(reloaded.defaultStyle == style)
        let asked = Asked()
        let planner = PresentationPlanner { system, user, _, _ in
            _ = asked.add(system)
            return user.contains("detalhes de um tema") ? Self.points : Self.map
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = PresentationHistory(folder: folder, defaults: defaults)
        let model = PresentationStageModel(planner: planner, preferences: reloaded, history: history)
        model.present(Self.source(), style: .short)
        await model.work?.value
        #expect(asked.list.count == 1 && model.deck.themes.count == 3 && model.compactReading)
        #expect(model.readingSummary.hasSuffix("A etiquetagem atrasou"))
        model.present(Self.source())
        await model.work?.value
        #expect(model.readingStyle == style && model.deck.themes.count == 3)
        #expect(asked.list.count == 4 && asked.list.dropFirst().allSatisfy { $0.contains(style.instructions) })
        model.present(Self.source(), style: .short)
        await model.work?.value
        #expect(asked.list.count == 4 && model.compactReading && model.deck.themes.count == 3)
        reloaded.removeStyle(style)
        #expect(PresentationPreferences(defaults: defaults).defaultStyle == .standard)
    }

    @Test("A copied update starts with one result, even after a full reading of the same text")
    func copiedUpdate() async {
        let domain = UUID().uuidString, defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let source = PresentationSource(kind: .clipboard, name: "Clipboard", text: "38 testes passaram.\nSe quiser, posso revisar a configuração.")
        let asked = Asked()
        let planner = PresentationPlanner { _, prompt, _, _ in
            _ = asked.add(prompt)
            return #"{"essencia":"38 testes passaram.","temas":[]}"#
        }
        let writer = PresentationWriter(complete: { _, _, _, _ in
            Issue.record("An optional offer should not start a reply")
            return ""
        })
        let model = PresentationStageModel(planner: planner, writer: writer, preferences: PresentationPreferences(defaults: defaults))
        model.present(source, saved: .init(source: source, deck: .init(essence: "Responda ao autor"), answer: .init(action: "Responda")))
        model.present(source)
        await model.work?.value
        #expect(asked.list.count == 1 && model.status == .ready && model.compactReading && model.readingSummary == "38 testes passaram.")
        #expect(asked.list.first?.contains("Se quiser") == true && model.source == source)
        #expect(model.answer == PresentationAnswer() && model.preferences.defaultStyle == .standard)
    }

    @Test("A short text comes whole in one request")
    func short() async {
        let asked = Asked(), model = Self.model(asked) { _ in Self.points }
        model.present(Self.source("O Sul fez 310 entregas e o Norte fez 120."))
        await model.work?.value
        #expect(asked.list.count == 1 && !asked.list[0].contains("PEDIDO DE AGORA"))
    }

    @Test("The points never move the subject that is open: they come when the reader leaves it")
    func openSubject() async {
        let (stream, go) = AsyncStream.makeStream(of: Void.self), asked = Asked(), model = Self.model(asked, gate: stream) { _ in Self.points }
        model.present(Self.source())
        await Self.until { asked.list.count == 2 }
        #expect(model.status == .ready && model.deck.themes.map(\.isBrief) == [false, true, true], "the map is enough to begin")
        model.open(1)
        let before = model.deck.themes[1]
        go.yield()
        await Self.until { asked.list.count == 3 }
        go.yield()
        await model.work?.value
        #expect(model.deck.themes[1] == before, "the open subject stays as it is")
        #expect(model.deck.themes[2].items.count == 3)
        model.open(2)
        #expect(model.deck.themes[1].items.count == 3 && model.selected == 2)
    }

    @Test("The idea that is passing waits too, and a window of its own gets its points at once", arguments: [PresentationPreferences.Place.full, .spread])
    func passingIdea(_ place: PresentationPreferences.Place) async {
        let (stream, go) = AsyncStream.makeStream(of: Void.self), asked = Asked(), model = Self.model(asked, gate: stream) { _ in Self.points }
        model.preferences.form = .farol
        model.preferences.place = place
        model.isShown = true
        model.present(Self.source())
        await Self.until { asked.list.count == 2 && model.isStarted }
        while (model.showStep ?? 0) < 2 { model.next() }
        go.yield()
        await Self.until { asked.list.count == 3 }
        #expect(model.deck.themes[1].items.count == (place == .full ? 0 : 3))
        if place == .spread { #expect(model.cards.count == 2 && model.cards[1].window.theme.items.count == 3) }
        model.next()
        #expect(model.showStep == 3 && model.deck.themes[1].items.count == 3)
        go.yield()
        await model.work?.value
        model.clear()
    }

    @Test("When a subject brings nothing, the map stays, and nothing waits for ever")
    func failure() async {
        struct Off: Error {}
        let asked = Asked(), model = Self.model(asked) { number in if number == 2 { return "não sei" }; throw Off() }
        model.present(Self.source())
        await model.work?.value
        #expect(model.deck.themes.map(\.line) == ["A oficina espera você", "O Sul fez mais", "A etiquetagem atrasou"])
        #expect(model.deck.themes.allSatisfy { !$0.isBrief } && model.status == .ready)
    }

    @Test("Closed in the middle, the same text goes on from where it was")
    func reopened() async {
        let (stream, go) = AsyncStream.makeStream(of: Void.self), asked = Asked(), model = Self.model(asked, gate: stream) { _ in Self.points }
        model.present(Self.source())
        await Self.until { asked.list.count == 2 }
        go.yield()
        await Self.until { asked.list.count == 3 }
        let first = model.work
        model.clear()
        go.yield()
        await first?.value
        #expect(model.deck.themes.isEmpty, "a closed stage gets nothing")
        model.present(Self.source())
        #expect(model.status == .ready && model.deck.themes[1].items.count == 3 && model.deck.themes[2].isBrief)
        await Self.until { asked.list.count == 4 }
        go.yield()
        await model.work?.value
        #expect(asked.list.count == 4 && model.deck.themes[2].items.count == 3)
    }
}
