import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import PrismTool

@MainActor
struct VetoAskTests {
    static let question = "Quanto tempo o login ficou fora?"
    static let answer = "O login ficou fora por 18 minutos."
    static let table = """
    | Operadora | Taxa |
    | --- | --- |
    | Orbe | 2,3% |
    | Pátio | 2,1% |
    """
    static var source: MiniBoxKnowledgeItem {
        MiniBoxKnowledgeItem(source: "radar", itemID: "demo", title: "Falha no login", date: .now,
                             text: "O login caiu às 17h e voltou às 17h18. O aviso saiu logo depois.")
    }

    static func turn(_ screen: VetoScreen) -> PrismConversationTurn {
        let message = switch screen {
        case .perguntarTabela: table
        case .perguntarAnonima: "Fale em particular. Comece pelo que aconteceu e dê tempo para a pessoa responder."
        case .perguntarOrigem: answer + "\n\n" + MiniBoxKnowledgeLink.markdown(source)
        default: answer
        }
        let prompt = screen == .perguntarTabela ? "Compare a Orbe e o Pátio" : screen == .perguntarAnonima ? "Como dar uma notícia difícil?" : question
        return .init(prompt: prompt, markdown: message, status: "Lendo a conversa", error: screen == .perguntarErro ? "A IA deste Mac reiniciou." : nil,
                     isRunning: screen == .perguntarEscrevendo, tier: .quickSummary)
    }

    @Test func compactAssistantAnswer() {
        let citation = MiniBoxKnowledgeLink.markdown(Self.source)
        let essential = "Hoje\n\n1. Aprovar \(citation)\n2. Revisar\n3. Responder\n4. Conferir"
        func parts(_ text: String) -> [VetoAskPart] { VetoAskPart.parts(PrismRichMarkdownParser.parse(text, isRunning: false)) }
        let answer = parts(essential + "\n\n## Detalhes\n\nHistórico do pedido")
        let preview = VetoAskAnswer.preview(answer)
        #expect(preview.more && preview.parts == parts(essential))
        #expect(!VetoAskAnswer.preview(preview.parts).more)
    }

    @Test func originAndContext() async throws {
        let app = PrismMiniApp()
        let context = MiniBoxChatContext(id: "veto:history:teste", sourceAppID: "history", sourceItemID: "teste", kind: .other,
                                         title: "Contrato da Orbe", body: "A taxa cai para 2,3%.")
        var opened = false
        app.onOpenMainWindow = { opened = true }
        app.openChat(about: context)
        #expect(opened && app.chat.main.session.contextReference?.title == context.title)
        #expect(app.chat.main.session.ingested.text == context.body)
        let knowledge = MiniBoxKnowledge()
        knowledge.register(.init(id: "radar", name: "Radar", now: { [] }, items: { [Self.source] }))
        let url = try #require(URL(string: "veto-item:radar:demo"))
        let item = await VetoAskAnswer.source(url, knowledge: knowledge)
        #expect(item?.id == Self.source.id && item?.text == Self.source.text)
        let table = try #require(VetoAskAnswer(turn: Self.turn(.perguntarTabela)).parts.compactMap { part -> [[String]]? in
            if case .table(let rows) = part.block { rows } else { nil }
        }.first)
        #expect(table.count == 3 && table.last == ["Pátio", "2,1%"])
        #expect(VetoAskSheet.history(ChatCoordinator.blank(isEphemeral: true)) == "Não fica no histórico")
        let error = VetoAskAnswer(turn: Self.turn(.perguntarErro))
        #expect(error.question == Self.question && error.turn.markdown == Self.answer && error.turn.error != nil)
    }
}

@MainActor
struct VetoAssistantTests {
    static func demo(_ open: @escaping @MainActor (String) -> Bool) -> VetoAssistant {
        let items = ["Responder à Helena sobre a Orbe", "Escolher quem avisa os clientes", "Autorizar o aviso do certificado"].enumerated().map { i, title in
            MiniBoxKnowledgeItem(source: "radar", itemID: "pedido-\(i)", title: title, date: Date(timeIntervalSince1970: Double(i)),
                                 text: "Espera resposta.\n\(title). Abra o pedido no Radar para ver a mensagem inteira.")
        }
        let lines = items.reversed().map { MiniBoxKnowledgeLine("Espera resposta desde ontem: " + $0.title, itemID: $0.itemID) }
        return VetoAssistant(lines: lines, items: items, open: open)
    }

    @Test func oldestFirstAndClosed() async throws {
        var opened = ""
        let assistant = Self.demo { opened = $0; return true }
        #expect(assistant.requests.map(\.id) == ["pedido-0", "pedido-1", "pedido-2"])
        let first = try #require(assistant.requests.first)
        #expect(assistant.open(first.id) && opened == "pedido-0")
        let guest = MiniBoxKnowledgeGuest(isOpen: { false }, show: { _ in Issue.record("Não há pedido para abrir") })
        let knowledge = MiniBoxKnowledge()
        guest.register(to: knowledge)
        let value = await VetoAssistant.read(knowledge)
        #expect(value?.requests.isEmpty == true && value?.note == "O MiniBox está fechado. Não há dados de Radar agora.")
    }
}

private struct AskExample: View {
    let screen: VetoScreen
    let chat: ChatCoordinator
    @FocusState var focus: Bool
    static let chats = [ChatGroup(title: "Hoje", rows: [.init(id: UUID(), title: "Taxa de cartão da Orbe", detail: "há 2 h"),
                                                        .init(id: UUID(), title: "Aprovar o pagamento da reforma da loja do centro, no valor de R$ 18.2…", detail: "há 5 h")]),
                        ChatGroup(title: "Ontem", rows: [.init(id: UUID(), title: "Roteiro da viagem", detail: "18:30")])]

    var body: some View {
        if screen == .assistente || screen == .assistenteFechado {
            let closed = VetoAssistant(lines: [MiniBoxKnowledgeLine("O MiniBox está fechado. Não há dados de Radar agora.")], items: [], open: { _ in false })
            VetoAssistantSheet(assistant: screen == .assistente ? VetoAssistantTests.demo { _ in true } : closed, close: {}, ask: { _ in })
        } else {
            let owner = ChatView(chat: chat, window: chat.main, calm: true, vetoSettings: {})
            VetoAskSheet(owner: owner, focus: $focus, window: chat.main, proof: screen == .perguntarOrigem ? VetoAskTests.source : nil)
                // The real list has what the other tests made.
                .environment(\.vetoChats, Self.chats)
        }
    }
}

extension VetoShiftTests {
    @Test func askSheets() async throws {
        var largest: CGFloat = 0, comparisons = 0
        for screen in VetoScreen.allCases where screen.rawValue.hasPrefix("perguntar") || screen.rawValue.hasPrefix("assistente") {
            let chat = ChatCoordinator()
            if screen == .perguntarAnonima { chat.openAnonymous(in: chat.main) }
            if screen != .perguntar { chat.main.session.turns = [VetoAskTests.turn(screen)] }
            for (w,h) in VetoSheetLayoutTests.screens {
                for scale in VetoSheetLayoutTests.scales {
                    for dark in [false, true] {
                        try autoreleasepool {
                            let example = AskExample(screen: screen, chat: chat)
                            let window = VetoTestWindow(example, screen: CGSize(width: w, height: h), form: .cheia, scale: scale, dark: dark,
                                                        singleColumn: screen.rawValue.hasPrefix("perguntar") && screen != .perguntarOrigem)
                            defer { window.window.contentView = nil }
                            try window.transition { _ in }
                            try window.photo(screen.rawValue)
                            if screen == .perguntarEscrevendo {
                                try window.transition { if $0 == 1 { chat.main.session.turns[0].isRunning = false } }
                                chat.main.session.turns[0].isRunning = true
                            }
                            largest = max(largest, window.shift)
                            comparisons += window.comparisons
                        }
                        await Task.yield()
                    }
                }
            }
        }
        #expect(comparisons > 0)
        print("Perguntar e Assistente · \(largest) pt · \(comparisons) comparações")
    }
}
