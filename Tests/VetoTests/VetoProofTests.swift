import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation

@MainActor
struct VetoProofTests {
    private static func words(_ proof: VetoProof, _ index: Int, _ line: Int) -> [String] {
        (proof.themes[index].marks[line] ?? []).map { String(proof[line]!.text[$0]) }
    }

    private static func theme(_ id: Int, _ title: String, _ line: String = "", conditions: [String]? = nil, lines: [Int]) -> PresentationTheme {
        PresentationTheme(id: id, title: title, line: line, nature: .conceito, conditions: conditions, lines: lines)
    }

    static let proposal = """
    # Proposta de manutenção do galpão
    Olá! Conforme combinamos, segue a proposta revisada para a manutenção do galpão 2.
    O valor total ficou em **R$ 48.900**, dividido em 3 parcelas de R$ 16.300. Na primeira versão eram R$ 57.200, mas tiramos a troca do piso.
    A obra leva 12 dias úteis e pode começar em 11 de janeiro, desde que o contrato volte assinado até 5 de janeiro.
    Se passar dessa data, a equipe vai para outro cliente e só temos agenda de novo em março.
    Dois pontos precisam da sua decisão: se a pintura externa entra agora (mais R$ 6.400) e se a obra pode acontecer com o estoque dentro do galpão.
    O seguro da obra não está incluído. O Diego perguntou sobre isso e ainda não respondi, porque depende da sua apólice.
    A garantia é de 24 meses para o telhado e de 12 meses para a parte elétrica.
    Fico no aguardo. Renata
    """
    static let themes = [
        theme(0, "Assine o contrato até 5 de janeiro", "Depois dessa data, a equipe só volta em março.", conditions: ["12 dias úteis"], lines: [4, 5]),
        theme(1, "Decida a pintura externa", "Custa mais R$ 6.400.", lines: [6]),
        theme(2, "O total caiu para R$ 48.900", "São 3 parcelas de R$ 16.300.", conditions: ["R$ 48.900"], lines: [3]),
    ]
    static let source = PresentationSource(kind: .window, name: "Mail, Proposta", text: proposal)

    @Test func theExactWords() {
        let proof = VetoProof(Self.source, Self.themes)
        #expect(Self.words(proof, 0, 4) == ["12 dias úteis", "contrato", "5 de janeiro"])
        #expect(Self.words(proof, 0, 5).contains("equipe") && Self.words(proof, 0, 5).contains("março"))
        #expect(Self.words(proof, 1, 6) == ["pintura externa", "R$ 6.400"])
        #expect(Self.words(proof, 2, 3).contains("R$ 48.900") && Self.words(proof, 2, 3).contains("3 parcelas de R$ 16.300"))
        for theme in proof.themes { #expect(theme.kind == .words) }
        #expect(proof.themes[0].best == 4 && proof.themes[1].best == 6 && proof.themes[2].best == 3)
        #expect(proof[3]?.text.contains("*") == false && proof[1]?.isHeading == true)
    }

    @Test func theOtherWay() {
        let proof = VetoProof(Self.source, Self.themes)
        #expect(proof.readers(of: 4) == [0] && proof.readers(of: 6) == [1] && proof.readers(of: 3) == [2])
        #expect(proof.readers(of: 7).isEmpty)
        // The insurance and the guarantee are not in the list. A title is not a loss.
        #expect(proof.unused == [2, 7, 8, 9])
        #expect(VetoProof(Self.source, []).unused.isEmpty)
    }

    @Test func nothingIsGuessed() {
        let lines = ["Avoid fast charging of the battery.", "A Orbe cobra 12,3% e foram 3 quedas em 2026.", "O preço novo é outro assunto.", "O Pátio cobra 2,3% por mês."]
        let source = PresentationSource(kind: .window, name: "x", text: lines.joined(separator: "\n"))
        let proof = VetoProof(source, [
            Self.theme(0, "Evite a carga rápida", lines: [1]),
            Self.theme(1, "Taxa de 2,3%", lines: [2]),
            Self.theme(2, "Compre 3 cadeiras em 2026", lines: []),
            Self.theme(3, "Assunto encerrado", lines: [3]),
            Self.theme(4, "Desconto de 2,3% do frete", lines: [99])])
        // Named by the reading, with no word in common: the line is shown and nothing is marked.
        #expect(proof.themes[0].kind == .cited && proof.themes[0].marks == [1: []])
        // "12,3%" is not "2,3%". The number finds its own line even when the reading names another one.
        #expect(Self.words(proof, 1, 2).isEmpty && Self.words(proof, 1, 4) == ["2,3%"] && proof.themes[1].best == 4)
        // A small count and a year are everywhere.
        #expect(proof.themes[2] == .init())
        // One common word is not a proof.
        #expect(proof.themes[3].kind == .cited)
        #expect(proof.themes[4].marks.keys.sorted() == [4])
        #expect(VetoProof(["R$ 2,30 por mês"]).evidence(for: ["2,3% ao ano"], lines: [1]).kind == .cited)
        // A small number without its word is not marked, and does not help another common word.
        let price = VetoProof(["O valor foi dividido em 3 parcelas, mas tiramos a troca do piso."])
        #expect(price.evidence(for: ["Trocar um sistema por vez em 2–3 h, sem troca"], lines: [1]).kind == .cited)
        // The month of the whole phrase is marked once.
        let month = VetoProof(["Passamos muito por mês. São R$ 7.440 a menos por mês."])
        #expect(month.evidence(for: ["R$ 7.440 a menos por mês"], lines: [1]).marks[1]?.map { String(month[1]!.text[$0]) } == ["R$ 7.440 a menos por mês"])
        #expect(VetoProof([]).evidence(for: ["Orbe"], lines: [1]) == .init())
    }

    @Test func wordsInOtherForms() {
        let proof = VetoProof(["Por mim, renove com a Orbe até sexta.", "A proposta tem um propósito.", "A reunia\u{303}o começa às 14:51."])
        func said(_ text: String, _ line: Int) -> [String] { (proof.evidence(for: [text], lines: [line]).marks[line] ?? []).map { String(proof[line]!.text[$0]) } }
        #expect(said("Renovar com a Orbe", 1) == ["renove com a Orbe"])
        #expect(said("Propósito da compra e proposta", 2) == ["proposta", "propósito"])
        #expect(said("Propósito e valor", 2).isEmpty)
        #expect(said("Reunião às 14:51", 3).last == "14:51" && said("Reunião às 14:51", 3).first == "reunia\u{303}o")
    }

    @Test func tablesAndLinks() {
        let proof = VetoProof(["| Opção | Taxa |", "|---|---|", "| **Orbe** | 2,3% |", "- Veja [o contrato novo](https://exemplo.test/a) hoje"])
        #expect(proof.passages.map(\.id) == [1, 3, 4])
        #expect(proof[3]?.text == "Orbe  ·  2,3%" && proof[4]?.text == "• Veja o contrato novo hoje")
        #expect(proof.evidence(for: ["Taxa de 2,3%"], lines: [3]).kind == .words)
    }

    @Test func onlyWhereItHelps() {
        #expect(VetoProof.helps(Self.source) && !VetoProof.helps(nil))
        let short = PresentationSource(kind: .selection, name: "x", text: "Segunda, 25 de janeiro, é feriado.")
        let picture = PresentationSource(kind: .window, name: "x", text: Self.proposal, image: Data([1]))
        let some = (VetoProof.helps(short), VetoProof.helps(picture))
        #expect(some == (false, false))
    }

    static func long(_ count: Int) -> PresentationSource {
        .init(kind: .window, name: "Ata longa", text: (1...count).map { "Item \($0): a equipe da filial \($0 % 37) entregou \($0 * 3 + 1000) caixas e pediu a revisão do contrato até o dia \($0 % 28 + 1)." }.joined(separator: "\n"))
    }

    @Test func fiveThousandLines() throws {
        let source = Self.long(5000)
        let themes = (0..<12).map { Self.theme($0, "Filial entregou \($0 * 1200 + 1300) caixas", "A equipe pediu a revisão do contrato.", lines: [$0 * 400 + 100]) }
        var proof: VetoProof?
        let first = ContinuousClock().measure { proof = VetoProof(source, themes) }
        let next = ContinuousClock().measure { proof?.read(themes, in: source) }
        let ready = try #require(proof)
        #expect(ready.passages.count == 5000 && ready.themes.allSatisfy { $0.kind == .words } && ready.themes[1].best != nil)
        print("PROVA 5.000 linhas: \(first) · de novo \(next)")
        #expect(first < .seconds(3) && next < .milliseconds(500))
    }

    // MARK: - On the page

    private func model(_ source: PresentationSource, _ themes: [PresentationTheme], _ defaults: UserDefaults) -> PresentationStageModel {
        let preferences = PresentationPreferences(defaults: defaults)
        preferences.form = .folha
        preferences.motion = .still
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in "" }, preferences: preferences)
        // It comes only when the reader calls it.
        model.wantsOriginalBeside = true
        model.present(source, saved: .init(source: source, deck: .init(essence: "Assine até 5 de janeiro, ou a obra fica para março.", themes: themes), answer: .init()))
        return model
    }

    private static let screens: [(CGFloat, CGFloat, CGFloat)] = [(1512, 982, 1), (1512, 823, 1), (2560, 1440, 1), (2560, 1440, 1.44), (1080, 1920, 1), (1512, 982, 1.44)]

    @Test func pointingMovesNothing() async throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        for (w, h, scale) in Self.screens {
            for dark in [true, false] {
                let model = model(Self.source, Self.themes, defaults)
                let window = VetoTestWindow(VetoReadSheet(model: model), screen: CGSize(width: w, height: h), form: .cheia, scale: scale, dark: dark, singleColumn: true)
                defer { window.window.contentView = nil }
                try window.transition { _ in }
                #expect(model.proofFocus.hasPlace == !(w == 1512 && scale > 1))
                try window.photo("prova-0-repouso")
                for index in 0..<3 {
                    try window.transition { if $0 == 1 { model.proofFocus.point(at: index) } }
                    try window.photo("prova-\(index + 1)-linha")
                }
                try window.transition { if $0 == 1 { model.proofFocus.line = 6 } }
                #expect(!model.proofFocus.hasPlace || model.isLit(1) && !model.isLit(2))
                try window.photo("prova-4-do-original")
                try window.transition { if $0 == 1 { model.proofFocus.line = 7 } }
                #expect(!(0..<3).contains(where: model.isLit))
                try window.transition { if $0 == 1 { model.proofFocus.line = nil; model.proofFocus.target = .unused(0) } }
                try window.photo("prova-5-fora")
                model.readSelection = 0
                try window.photo("prova-6-tema")
                #expect(window.shift <= 0.5)
            }
        }
    }

    @Test func theLongTextComesIntoSight() async throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let themes = [Self.theme(0, "A filial 26 entregou 1.300 caixas", lines: [100]), Self.theme(1, "Item 4.000: revise o contrato", "Foram 13.000 caixas.", lines: [4000])]
        let model = model(Self.long(5000), themes, defaults)
        let window = VetoTestWindow(VetoReadSheet(model: model), screen: CGSize(width: 1512, height: 982), form: .cheia, scale: 1, dark: true, singleColumn: true)
        defer { window.window.contentView = nil }
        try window.photo("prova-longa-0")
        for index in [0, 1] {
            let time = ContinuousClock().measure { model.proofFocus.point(at: index); window.host.layoutSubtreeIfNeeded() }
            print("PROVA apontar em 5.000 linhas: \(time)")
            for _ in 0..<20 { try await Task.sleep(for: .milliseconds(10)); window.host.layoutSubtreeIfNeeded() }
            try window.photo("prova-longa-\(index + 1)")
        }
    }

    /// A table of three options must still fit beside the original.
    @Test func aTableFitsBesideTheOriginal() throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        for (w, h) in [(1512, 982), (2560, 1440), (1080, 1920)] {
            let model = model(Self.source, VetoComparisonTests.deck.themes, defaults)
            let window = VetoTestWindow(VetoReadSheet(model: model), screen: CGSize(width: w, height: h), form: .cheia, scale: 1, dark: w != 2560, singleColumn: true)
            defer { window.window.contentView = nil }
            try window.photo("prova-tabela-lista")
            for index in 0..<3 {
                model.readSelection = index
                try window.photo("prova-tabela-\(index)")
            }
            let cells = window.log.samples.filter { $0.key.contains("cell.") }.values
            #expect(cells.allSatisfy { $0.frame.maxX <= window.layout.left.maxX })
        }
    }

    private func press(_ model: PresentationStageModel, _ code: UInt16) -> Bool {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                         characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code).map(model.takeReadingKey) == true
    }

    @Test func theArrowsWalkTheList() throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = model(Self.source, Self.themes, defaults)
        model.proofFocus.hasPlace = true
        #expect(press(model, 125) && model.isLit(0) && model.readSelection == nil)
        #expect(press(model, 125) && model.isLit(1) && model.proofEvidence?.best == 6)
        // A line that comes under a pointer at rest does not take the place of the arrows.
        model.proofFocus.point(at: 2)
        #expect(model.isLit(1))
        #expect(press(model, 124) && model.readSelection == 1 && model.readLayer == .proof)
        #expect(press(model, 124) && model.readLayer == .original)
        model.leaveReading()
        model.leaveReading()
        #expect(model.readSelection == nil && press(model, 126) && model.isLit(0))
        // Without a place for the original, the arrows open the line, as before.
        model.proofFocus.hasPlace = false
        #expect(press(model, 125) && model.readSelection == 0)
    }

    /// Text from a PDF can have its accents apart from their letters.
    @Test func looseAccentsBesideMoney() {
        let line = "O valor vai ate\u{301}R$ 1.500 por mes", source = PresentationSource(kind: .window, name: "PDF", text: line)
        let proof = VetoProof(source, [])
        let marks = proof.evidence(for: ["O valor vai ate\u{301} R$ 1.500 por mes", line], lines: [1]).marks[1] ?? []
        #expect(!marks.isEmpty)
    }

    @Test func theOpenedLineIsTheOneTheArrowsAreOn() {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = model(Self.source, Self.themes, defaults)
        model.proofFocus.hasPlace = true
        #expect(press(model, 125) && press(model, 124) && model.readSelection == 0)
        for index in 1...2 { #expect(press(model, 125) && model.readSelection == index); model.proofFocus.follow(index) }
        #expect(press(model, 53) && model.isLit(2))
        #expect(press(model, 124) && model.readSelection == 2)
        // The summary has no original beside it, so its answers keep their own excerpt.
        model.leaveReading()
        model.changeDepth(.short)
        #expect(model.compactReading && !model.showsProof)
        model.stop()
    }

    @Test func theSuggestionIsNotInTheText() {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = model(Self.source, Self.themes, defaults)
        model.proofFocus.point(at: 3)
        #expect(model.proofEvidence == VetoProof.Evidence())
    }
}
