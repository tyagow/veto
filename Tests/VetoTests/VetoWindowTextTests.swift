import AppKit
import Testing
@testable import MiniBoxCore

/// The pages here are made up, with the shape that Electron and Safari give to theirs.
struct VetoWindowTextTests {
    typealias Node = MiniBoxWindowText.Node
    static let window = CGRect(x: 0, y: 33, width: 1512, height: 949)

    private func text(_ words: String, y: CGFloat, x: CGFloat = 456, h: CGFloat = 17, w: CGFloat = 700) -> Node { Node("AXStaticText", "", CGRect(x: x, y: y, width: w, height: h), text: words) }
    /// Out of sight, as a browser says it: one point high, at the edge.
    private func hidden(_ words: String) -> Node { text(words, y: 85, h: 1) }
    private func group(_ nodes: Node...) -> Node { Node("AXGroup", "", .zero, nodes) }
    private func strong(_ node: Node) -> Node { Node("AXGroup", "AXStrongStyleGroup", .zero, [node]) }

    private func sidebar() -> Node { group(text("Conversa de ontem sobre outro assunto", y: 100, x: 20, w: 200), text("Uma lista de pastas que não interessa", y: 130, x: 20, w: 200)) }
    private func composer() -> Node { group(Node("AXTextArea", "", CGRect(x: 465, y: 863, width: 710, height: 54), [text("um rascunho meu", y: 870)]), Node("AXButton", "", .zero, [text("Enviar", y: 930)])) }

    private func answer() -> Node {
        group(Node("AXHeading", "", .zero, [hidden("Renovação com a Orbe")]),
              group(hidden("A Orbe propôs subir o preço em "), strong(hidden("12%")), hidden(" a partir de março, e a proposta vale até sexta-feira às 18 horas.")),
              Node("AXList", "AXContentList", .zero, [
                  group(Node("AXListMarker", "", .zero, [text("• ", y: 120)]), strong(text("Aceitar", y: 120)), text(" agora mantém o suporte e o preço por um ano.", y: 120)),
                  group(Node("AXListMarker"), text("Pedir 8% por dois anos, que é o que o financeiro prefere para o orçamento.", y: 150)),
              ]),
              Node("AXTable", "", .zero, [
                  Node("AXRow", "", .zero, [Node("AXCell", "", .zero, [text("Plano", y: 200)]), Node("AXCell", "", .zero, [text("Custo", y: 200)])]),
                  Node("AXRow", "", .zero, [Node("AXCell", "", .zero, [strong(text("Anual", y: 230))]), Node("AXCell", "", .zero, [text("R$ 4.200", y: 230)])]),
                  Node("AXColumn", "", .zero, [Node("AXCell", "", .zero, [text("Plano", y: 200)])]),
              ]),
              group(text("Eu recomendo pedir os 8% hoje, porque a Orbe já aceitou isso com outro cliente do mesmo tamanho. Se ela recusar, ainda há tempo para aceitar os 12%.", y: 400, h: 40)),
              group(hidden("Diga qual dos dois caminhos você quer.")))
    }

    @Test func theWholeAnswerInTheOrderOfThePage() throws {
        let old = group(group(hidden(String(repeating: "Uma resposta antiga bem comprida. ", count: 60))))
        let page = Node("AXWebArea", "", Self.window, [group(sidebar(), group(group(old, group(hidden("Vale renovar com a Orbe?")), answer()), composer()))])
        let reading = try #require(MiniBoxWindowText.reading(of: page, frame: Self.window, pointer: CGPoint(x: 700, y: 410)))
        #expect(reading.text == """
        Vale renovar com a Orbe?
        ## Renovação com a Orbe
        A Orbe propôs subir o preço em 12% a partir de março, e a proposta vale até sexta-feira às 18 horas.
        - Aceitar agora mantém o suporte e o preço por um ano.
        - Pedir 8% por dois anos, que é o que o financeiro prefere para o orçamento.
        Plano | Custo
        Anual | R$ 4.200
        Eu recomendo pedir os 8% hoje, porque a Orbe já aceitou isso com outro cliente do mesmo tamanho. Se ela recusar, ainda há tempo para aceitar os 12%.
        Diga qual dos dois caminhos você quer.
        """)
        #expect(reading.goesBeyond && !reading.hasPicture)
    }

    /// Only its last line is in sight: it is what came before, and not what is being read.
    @Test func anOldAnswerAtTheEdgeStaysOut() throws {
        let old = group(group(hidden(String(repeating: "Uma resposta antiga bem comprida. ", count: 50))), group(text("Fim da resposta antiga.", y: 90)))
        let page = Node("AXWebArea", "", Self.window, [group(sidebar(), group(group(old, group(text("Vale renovar com a Orbe?", y: 120)), answer()), composer()))])
        let reading = try #require(MiniBoxWindowText.reading(of: page, frame: Self.window, pointer: nil))
        #expect(reading.text.hasPrefix("Vale renovar com a Orbe?\n## Renovação") && !reading.text.contains("antiga"))
    }

    /// Without a box to write in it is a page: all of it is the subject, from the first line.
    @Test func aPageIsReadFromItsStart() throws {
        let far = (0..<30).map { group(hidden("Parágrafo \($0) que está fora da tela e também conta.")) }
        let near = (0..<8).map { group(text("Linha \($0) à vista, com palavras suficientes para contar.", y: 120 + CGFloat($0) * 30)) }
        let page = Node("AXWebArea", "", Self.window, [group(sidebar(), Node("AXGroup", "", .zero, far + near))])
        let reading = try #require(MiniBoxWindowText.reading(of: page, frame: Self.window, pointer: nil))
        #expect(reading.text.hasPrefix("Parágrafo 0 ") && reading.text.contains("Linha 7 à vista") && !reading.text.contains("pastas"))
    }

    /// A panel of numbers: each card is one line, so a number stays with its name.
    @Test func aCardIsOneLine() {
        func card(_ name: String, _ value: String, _ change: String) -> Node { group(group(text(name, y: 100)), group(group(text(value, y: 120)), group(text(change, y: 120)))) }
        let cards = group(card("Vendas", "R$ 900", "+4%"), card("Pedidos atendidos no prazo", "143", "-2%"), card("Devoluções abertas nesta semana", "12", "+1"))
        let list = Node("AXList", "", .zero, [group(group(text("Rui", y: 300)), group(text("em férias", y: 300)))])
        #expect(MiniBoxWindowText.blocks([cards, list]).map(\.text) == ["Vendas · R$ 900 · +4%", "Pedidos atendidos no prazo · 143 · -2%", "Devoluções abertas nesta semana · 12 · +1", "- Rui · em férias"])
        let long = group(group(text("Uma frase inteira, que é um parágrafo de verdade no texto.", y: 100)), group(text("Outra frase inteira, que também é um parágrafo de verdade.", y: 130)))
        #expect(MiniBoxWindowText.blocks([long]).count == 2)
    }

    @Test func aVeryLongPageKeepsWhatIsAroundTheScreen() throws {
        let long = String(repeating: "Palavras que ocupam espaço. ", count: 40)
        let before = (0..<40).map { group(hidden("Antes \($0). " + long)) }, after = (0..<40).map { group(hidden("Depois \($0). " + long)) }
        let near = [group(text("Aqui estou lendo. " + long, y: 300, h: 200))]
        let page = Node("AXWebArea", "", Self.window, [Node("AXGroup", "", .zero, before + near + after)])
        let text = try #require(MiniBoxWindowText.reading(of: page, frame: Self.window, pointer: nil)).text
        #expect(text.count <= MiniBoxWindowText.limit && text.count > MiniBoxWindowText.limit - 2_400)
        #expect(text.contains("Aqui estou lendo.") && text.contains("Antes 39.") && !text.contains("Antes 0. "))
    }

    /// Too little text, or a large drawing: the photo tells more.
    @Test func thePhotoStaysWhenItTellsMore() throws {
        #expect(MiniBoxWindowText.reading(of: Node("AXWebArea", "", Self.window, [group(text("Só um título", y: 100))]), frame: Self.window, pointer: nil) == nil)
        let words = (0..<8).map { group(text("Uma legenda longa o bastante para contar como texto \($0).", y: 700 + CGFloat($0) * 20)) }
        let chart = Node("AXImage", "", CGRect(x: 456, y: 100, width: 700, height: 500))
        let page = Node("AXWebArea", "", Self.window, [Node("AXGroup", "", .zero, [chart] + words)])
        #expect(try #require(MiniBoxWindowText.reading(of: page, frame: Self.window, pointer: nil)).hasPicture)
    }

    @Test func aTerminalGivesWhatIsOnTheScreenAndWhatCameBefore() throws {
        let old = String(repeating: "linha antiga do terminal\n", count: 900), now = "│ O teste passou em 12 s │\n\n────────\nFalta o estorno.\n"
        let all = old + now, seen = NSRange(location: (old as NSString).length, length: (now as NSString).length)
        let reading = try #require(MiniBoxWindowText.terminal(all, seen: seen))
        #expect(reading.text.hasSuffix("O teste passou em 12 s\nFalta o estorno.") && reading.goesBeyond && reading.text.count < 6_400)
        #expect(MiniBoxWindowText.terminal("curto", seen: NSRange(location: 0, length: 5)) == nil)
    }

    /// With a window of this Mac: VETO_JANELA="T3 Code". Only counts are printed, never the words.
    @Test func aRealWindow() async throws {
        guard let name = ProcessInfo.processInfo.environment["VETO_JANELA"] else { return }
        MiniBoxWindowText.probe = { field, nodes in
            func roles(_ n: MiniBoxWindowText.Node, _ d: Int) -> String { d == 0 || n.children.isEmpty ? "" : "(" + n.children.prefix(6).map { "\($0.role.dropFirst(2).prefix(6))\($0.total)" + roles($0, d - 1) }.joined(separator: " ") + ")" }
            print("JANELA campo", field, "partes", nodes.count)
            for (i, n) in nodes.enumerated().suffix(14) { print("JANELA  \(i) total \(n.total) visto \(n.seen) x \(Int(n.frame.minX)) y \(Int(n.frame.minY)) l \(Int(n.frame.width)) a \(Int(n.frame.height))", roles(n, 2).prefix(170)) }
        }
        defer { MiniBoxWindowText.probe = nil }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && (app.localizedName ?? "").hasPrefix(name) {
            let start = Date(), found = MiniBoxWindowText.ask(app.processIdentifier, at: .zero, byPointer: false, until: start.addingTimeInterval(3))
            let lines = found?.text.components(separatedBy: "\n") ?? []
            print("JANELA", app.localizedName ?? "", "letras", found?.text.count ?? 0, "linhas", lines.count, "titulos", lines.count { $0.hasPrefix("## ") }, "itens", lines.count { $0.hasPrefix("- ") },
                  "tabelas", lines.count { $0.contains(" | ") }, "curtas", lines.count { $0.count < 12 }, "alem", found?.goesBeyond ?? false, "imagem", found?.hasPicture ?? false, String(format: "%.2f s", -start.timeIntervalSinceNow))
        }
    }
}
