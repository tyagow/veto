import Foundation
import MiniBoxCore

/// A new question, spoken or written, and the last conversations. The app with the Chat answers here. In MiniBox the question
/// and the conversation open in the Veto, and the last conversations are still here to read.
@MainActor
public final class ChatPanelWidget: MiniBoxPanelWidget {
    /// A saved conversation. Its text is read from the disk one time for each change.
    struct Talk: Equatable {
        let id: UUID
        let title: String
        let updatedAt: Date
        let turns: [PrismPanelTurn]
    }

    public let id = "chat"
    public let name = "Chat"
    public let symbol = "bubble.left.fill"
    public let tint = MiniBoxPanelTint.violet
    /// Nil while the Chat is off.
    private let find: @MainActor () -> PrismMiniApp?
    private var outside: (open: ChatDoor.Open, isThere: @MainActor () -> Bool)?
    private var asked: UUID?
    private var saved: [UUID: Talk] = [:]

    public init(chat: @escaping @MainActor () -> PrismMiniApp?) { find = chat }

    public init(open: @escaping ChatDoor.Open, isThere: @escaping @MainActor () -> Bool) {
        find = { nil }
        outside = (open, isThere)
    }

    private var chat: PrismMiniApp? { find() }

    public var isWorking: Bool {
        guard let asked, let chat else { return false }
        return chat.panelTurns(asked).contains(where: \.isRunning)
    }

    public func panelClosed() {
        if let asked { chat?.panelEnded(asked) }
        asked = nil
        saved = [:]
    }

    public func content() -> MiniBoxPanelContent {
        let chat = chat
        if let outside, !outside.isThere() {
            return MiniBoxPanelContent(number: "–", phrase: L("O Chat está no Veto."), note: L("Instale o Veto neste Mac para conversar."), lines: [])
        }
        guard chat != nil || outside != nil else { return MiniBoxPanelContent(number: "–", phrase: L("O Chat está desligado."), note: L("Liga em Ajustes."), lines: []) }
        let store = PrismSessionStore.shared
        let recent = store.index.filter { $0.turnCount > 0 && $0.id != asked }.sorted { $0.updatedAt > $1.updatedAt }
        let talks = recent.prefix(5).map { summary in
            if let known = saved[summary.id], known.updatedAt == summary.updatedAt { return known }
            let turns = (store.loadSession(id: summary.id)?.record.turns ?? []).map {
                PrismPanelTurn(question: $0.displayPrompt ?? $0.prompt ?? "", answer: $0.markdown, problem: $0.error)
            }
            let talk = Talk(id: summary.id, title: summary.title, updatedAt: summary.updatedAt, turns: turns)
            saved[summary.id] = talk
            return talk
        }
        let today = store.index.filter { $0.turnCount > 0 && Calendar.current.isDateInToday($0.updatedAt) }.count
        return Self.content(today: today, talks: Array(talks), now: Date(), current: asked.flatMap { chat?.panelTurns($0) } ?? [], answersHere: outside == nil,
                            ask: { [weak self] words in
                                guard let self else { return }
                                if let outside { return outside.open(MiniBoxAppMessage(.ask, words).with { $0.runs = true }) }
                                asked = self.chat?.panelAsk(words, in: asked)
                            }, open: { [weak self] id in
                                self?.outside?.open(MiniBoxAppMessage(.conversation).with { $0.item = id.uuidString })
                                self?.chat?.openSavedSession(id: id)
                            })
    }

    static func content(today: Int, talks: [Talk], now: Date, current: [PrismPanelTurn], answersHere: Bool = true,
                        ask: @escaping @MainActor (String) -> Void = { _ in },
                        open: @escaping @MainActor (UUID) -> Void = { _ in }) -> MiniBoxPanelContent {
        let isWriting = current.last?.isRunning == true
        let first = MiniBoxPanelLine(
            id: "nova", title: current.isEmpty ? L("Nova pergunta") : PanelText.oneLine(current[current.count - 1].question),
            detail: current.isEmpty ? (answersHere ? L("Fale ou escreva") : L("Fale ou escreva. A resposta abre no Veto")) : isWriting ? L("Respondendo…") : L("Resposta pronta"),
            reading: current.isEmpty ? L("Segura a pinça para falar, ou escreve aqui embaixo. Antes de enviar, o painel mostra o que ouviu.") : text(of: current),
            move: MiniBoxPanelMove(title: L("Falar"), symbol: "mic.fill", kind: .write(hint: L("Escreva a pergunta e aperte Enter"), send: ask))
        )
        return MiniBoxPanelContent(
            number: "\(today)",
            phrase: isWriting ? L("Respondendo agora.") : today == 0 ? L("Pergunta o que quiser.") : PanelText.count(today, L("conversa hoje."), L("conversas hoje.")),
            note: talks.first.map { L("A última: \(PanelText.oneLine($0.title, limit: 70))") } ?? L("Nenhuma conversa guardada."),
            lines: [first] + talks.map { talk in
                MiniBoxPanelLine(id: talk.id.uuidString, title: PanelText.oneLine(talk.title), detail: PanelText.ago(talk.updatedAt, now: now),
                                 reading: text(of: talk.turns),
                                 move: MiniBoxPanelMove(title: answersHere ? L("Abrir no Chat") : L("Abrir no Veto"), symbol: "arrow.up.forward.app", kind: .open { open(talk.id) }))
            }
        )
    }

    /// The last answer first: it is the one to read. The older ones come below.
    private static func text(of turns: [PrismPanelTurn]) -> String {
        turns.reversed().map { turn in
            let answer = turn.problem.map { L("Não respondeu: \($0)") } ?? (turn.answer.isEmpty && turn.isRunning ? "…" : turn.answer)
            return turn.question.isEmpty ? answer : "**\(PanelText.oneLine(turn.question, limit: 400))**\n\n\(answer)"
        }.joined(separator: "\n\n---\n\n")
    }
}
