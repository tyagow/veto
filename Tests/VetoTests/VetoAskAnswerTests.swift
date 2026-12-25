import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import PrismTool

/// One invented conversation with every kind of content an answer can bring.
@MainActor
enum VetoAskSample {
    static let rich = """
    Troque a operadora na **sexta-feira**. A taxa menor paga a troca em 2 meses.

    ### O que fazer

    1. Avisar a equipe
       - Mandar o aviso até quinta
       - Citar o `#financeiro`

    2. Trocar a chave
    3. Conferir 10 pedidos

    | Operadora | Taxa | Prazo |
    | --- | --- | --- |
    | **Orbe** | 2,3% | 2 dias |
    | Pátio | 2,1% | 30 dias |

    > O contrato atual termina em março.

    - [x] Contrato lido
    - [ ] Chave trocada

    ```bash
    curl -s https://exemplo.test/pedidos?limite=10 | jq '.itens[].status'
    ```

    ```mermaid
    flowchart LR
      A[Avisar] --> B[Trocar a chave]
      B --> C[Conferir pedidos]
    ```

    ---

    Depois disso, cancele o contrato antigo.
    """

    static func turn() -> PrismConversationTurn {
        var turn = PrismConversationTurn(prompt: "instrução longa que a pessoa não escreveu", displayPrompt: "Devo trocar de operadora agora?",
                                         markdown: rich, status: "", isRunning: false, tier: .quickSummary)
        turn.webSources = [PrismWebSource(title: "Tabela de taxas", url: "https://exemplo.test/taxas")]
        return turn
    }
}

@MainActor
struct VetoAskAnswerTests {
    @Test func listsKeepLevelsAndCount() {
        let blocks = VetoAskAnswer(turn: VetoAskSample.turn()).parts.map(\.block)
        #expect(blocks.contains(.item(depth: 0, marker: "1", text: "Avisar a equipe")))
        #expect(blocks.contains(.item(depth: 1, marker: "•", text: "Mandar o aviso até quinta")))
        #expect(blocks.contains(.item(depth: 0, marker: "2", text: "Trocar a chave")))
        #expect(blocks.contains(.item(depth: 0, marker: "3", text: "Conferir 10 pedidos")))
        let numbers = VetoAskPart.prose("1. a\n1. b\n1. c\n\nOutro\n\n4) d\n+ e")
        #expect(numbers == [.item(depth: 0, marker: "1", text: "a"), .item(depth: 0, marker: "2", text: "b"), .item(depth: 0, marker: "3", text: "c"),
                            .paragraph("Outro"), .item(depth: 0, marker: "4", text: "d"), .item(depth: 0, marker: "•", text: "e")])
        #expect(VetoAskPart.prose("- item longo\n  que continua\n\nFim\nda frase") ==
                [.item(depth: 0, marker: "•", text: "item longo\nque continua"), .paragraph("Fim\nda frase")])
        #expect(VetoAskPart.prose("Total: 2. 5 é ruído\n##### Pequeno\n**-3%** no mês") ==
                [.paragraph("Total: 2. 5 é ruído"), .heading(5, "Pequeno"), .paragraph("**-3%** no mês")])
    }

    @Test func everyKindIsDrawn() {
        let answer = VetoAskAnswer(turn: VetoAskSample.turn())
        let blocks = answer.parts.map(\.block)
        #expect(answer.question == "Devo trocar de operadora agora?")
        #expect(blocks.contains(.quote("O contrato atual termina em março.")) && blocks.contains(.rule))
        #expect(blocks.contains(.check(depth: 0, done: true, text: "Contrato lido")) && blocks.contains(.check(depth: 0, done: false, text: "Chave trocada")))
        #expect(blocks.contains { if case .visual(.mermaid) = $0 { true } else { false } })
        #expect(blocks.contains { if case .code("bash"?, _) = $0 { true } else { false } })
        for part in answer.parts { #expect(answer.turn.segments.indices.contains(part.segment)) }
    }

    @Test func extrasCloseButNeverHideWhatIsInUse() {
        func item(_ id: String, on: Bool = false) -> ChatActionItem { .init(id: id, symbol: "folder", title: id, isOn: on) {} }
        let groups = [[item("mode.fast", on: true)], [item("folder", on: true), item("memory", on: true)], [item("file")]]
        #expect(VetoAskComposer.extras(groups, open: true).flatMap { $0 }.map(\.id) == ["folder", "memory", "file"])
        #expect(VetoAskComposer.extras(groups, open: false).flatMap { $0 }.map(\.id) == ["folder"])
    }

    /// The old "Mais" list is gone, so every option it had must be an icon with a valid symbol and a name.
    @Test func everyOptionHasAnIcon() {
        let chat = ChatCoordinator()
        let view = ChatView(chat: chat, window: chat.main, calm: true, vetoSettings: {})
        let items = view.composerActionGroups.flatMap { $0 }
        let ids = Set(items.map(\.id))
        #expect(ids.isSuperset(of: ["mode.fast", "folder", "skills", "memory", "instructions", "attach-image", "paste-image", "clipboard", "file", "shortcuts"]))
        for item in items + view.answerItems(VetoAskSample.turn()) {
            #expect(!item.title.isEmpty && NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil) != nil, "\(item.id)")
        }
    }
}

private struct RichExample: View {
    let chat: ChatCoordinator
    @FocusState var focus: Bool
    var body: some View {
        VetoAskSheet(owner: ChatView(chat: chat, window: chat.main, calm: true, vetoSettings: {}), focus: $focus, window: chat.main, proof: nil)
    }
}

private struct ComposerExample: View {
    let chat: ChatCoordinator
    let peeks: Bool
    @FocusState var focus: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VetoAskComposer(owner: ChatView(chat: chat, window: chat.main, calm: true, vetoSettings: {}), focus: $focus, window: chat.main, peeks: peeks)
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .foregroundStyle(VetoTrace.palette(scheme).ink.color).background(VetoTrace.palette(scheme).background.color)
    }
}

@MainActor
struct VetoAskPhotoTests {
    @Test func photos() throws {
        let chat = ChatCoordinator()
        chat.main.session.turns = [VetoAskSample.turn()]
        for (screen, scale, dark) in [(CGSize(width: 1512, height: 2600), 1.0, true), (CGSize(width: 1512, height: 982), 1.0, true),
                                      (CGSize(width: 1512, height: 982), 1.44, true), (CGSize(width: 1080, height: 1920), 1.0, false)] {
            let window = VetoTestWindow(RichExample(chat: chat), screen: screen, form: .cheia, scale: scale, dark: dark, singleColumn: true)
            defer { window.window.contentView = nil }
            try window.transition { _ in }
            try window.photo("conversa-rica")
        }
    }
    /// Away by default. The pointer shows every extra over the field, in a wide and in a narrow column.
    @Test func extrasFloatOnHover() throws {
        let kept = UserDefaults.standard.object(forKey: VetoAskComposer.extrasKey)
        defer { UserDefaults.standard.set(kept, forKey: VetoAskComposer.extrasKey) }
        UserDefaults.standard.removeObject(forKey: VetoAskComposer.extrasKey)
        let chat = ChatCoordinator()
        for (peeks, width) in [(false, 1100.0), (true, 1100.0), (true, 640.0)] {
            for dark in [true, false] {
                let window = VetoTestWindow(ComposerExample(chat: chat, peeks: peeks), screen: CGSize(width: 1512, height: 982), form: .cheia, scale: 1,
                                            dark: dark, size: CGSize(width: width, height: 260))
                defer { window.window.contentView = nil }
                try window.photo("extras-\(peeks ? "mouse" : "padrao")-\(Int(width))")
            }
        }
    }

    /// The commands of "/", an attached picture, and an answer that is still arriving.
    @Test func workingStates() throws {
        let chat = ChatCoordinator(), session = chat.main.session
        let dot = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))
        session.attachedImages = [ChatAttachedImage(id: "a", label: "Tela do pedido.png", pngData: dot, pixelSize: CGSize(width: 1, height: 1))]
        session.commandText = "/"
        #expect(!ChatView(chat: chat, window: chat.main, calm: true, vetoSettings: {}).slashMatches.isEmpty)
        var turn = PrismConversationTurn(prompt: "Qual é a taxa hoje?", markdown: "", status: "", isRunning: true, tier: .quickSummary)
        turn.steps = ["Procurando taxas", "Lendo exemplo.test"]
        turn.thinkingText = "Comparar as duas operadoras."
        let kept = UserDefaults.standard.object(forKey: VetoAskComposer.extrasKey)
        defer { UserDefaults.standard.set(kept, forKey: VetoAskComposer.extrasKey) }
        for (name, turns) in [("comandos", []), ("trabalhando", [turn])] {
            UserDefaults.standard.set(turns.isEmpty, forKey: VetoAskComposer.extrasKey)
            session.turns = turns
            if !turns.isEmpty { session.commandText = "Uma pergunta longa que precisa de mais de uma linha para caber no campo sem cortar nada do que a pessoa escreveu" }
            for dark in [true, false] {
                let window = VetoTestWindow(RichExample(chat: chat), screen: CGSize(width: 1512, height: 982), form: .cheia, scale: 1, dark: dark, singleColumn: true)
                defer { window.window.contentView = nil }
                try window.transition { _ in }
                try window.photo(name)
            }
        }
    }
}
