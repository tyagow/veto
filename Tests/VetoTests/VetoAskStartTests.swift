import Foundation
import Testing
@testable import PrismTool

@Suite struct VetoAskStartTests {
    @Test("The start shows the four newest conversations, and each row says its own day")
    func recent() {
        func row(_ title: String, _ detail: String, draft: Bool = false) -> ChatGroup.Row { .init(id: UUID(), title: title, detail: detail, isDraft: draft) }
        let groups = [ChatGroup(title: "Hoje", rows: [row("Rascunho novo", "Rascunho", draft: true), row("Taxa", "há 2 h · Notas")]),
                      ChatGroup(title: "Ontem", rows: [row("Notícia", "18:30")]), ChatGroup(title: "Últimos 7 dias", rows: [row("Roteiro", "há 3 dias"), row("Login", "há 5 dias")])]
        let recent = VetoAskStart.recent(groups)
        #expect(recent.map(\.title) == ["Rascunho novo", "Taxa", "Notícia", "Roteiro"])
        #expect(recent.map(\.when) == ["Rascunho", "há 2 h", "ontem, 18:30", "há 3 dias"])
        #expect(VetoAskStart.recent(groups, without: [groups[0].rows[1].id]).map(\.title) == ["Rascunho novo", "Notícia", "Roteiro", "Login"])
        #expect(VetoAskStart.recent([]).isEmpty)
    }

    @Test("A title that was cut never ends in half a number", arguments: [
        ("Aprovar o pagamento da loja de R$ 18.2…", "Aprovar o pagamento da loja de…"), ("Texto copiado 68FABE45-0E9E…", "Texto copiado…"),
        ("O PR #482 muda o cache e a fila de pedi…", "O PR #482 muda o cache e a fila de pedi…"), ("Loja 12", "Loja 12"), ("68FABE45…", "68FABE45…")
    ])
    func half(_ title: String, _ shown: String) { #expect(VetoAskStart.whole(title) == shown) }

    @Test("An edit of the Image Studio is not a conversation to go on with")
    func studio() {
        func item(_ method: String) -> PrismSessionSummary {
            .init(id: UUID(), title: "Imagem", sourceAppName: "SnapShot", captureMethod: method, preview: "", createdAt: .now, updatedAt: .now, turnCount: 1, hasImage: true, hasVisual: false)
        }
        let items = [item("Estúdio de Imagem"), item("Quick Chat")]
        #expect(VetoAskStart.fromStudio(items) == [items[0].id])
    }
}
