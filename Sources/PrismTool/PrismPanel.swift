import Foundation

/// One question and its answer as the big panel shows them.
public struct PrismPanelTurn: Equatable, Sendable {
    public let question: String
    public let answer: String
    public let problem: String?
    public let isRunning: Bool

    public init(question: String, answer: String, problem: String? = nil, isRunning: Bool = false) {
        self.question = question
        self.answer = answer
        self.problem = problem
        self.isRunning = isRunning
    }
}

public extension PrismMiniApp {
    /// Asks in a normal conversation of the Chat, with the model of the Chat. Returns the conversation, for the next question.
    func panelAsk(_ words: String, in id: UUID?) -> UUID {
        let session: PrismCardSession
        if let id, let open = chat.session(id: id) {
            session = open
        } else {
            session = ChatCoordinator.blank()
            // The answer is read on the panel, so the "Resposta pronta" notice stays quiet.
            chat.panelOpened(session)
        }
        session.run(instruction: words, queueIfBusy: true)
        return session.sessionID
    }

    func panelTurns(_ id: UUID) -> [PrismPanelTurn] {
        guard let session = chat.session(id: id) else { return [] }
        return session.turns.map {
            PrismPanelTurn(question: $0.displayPrompt ?? $0.prompt ?? "", answer: PrismToolText.visible($0.markdown), problem: $0.error, isRunning: $0.isRunning)
        }
    }

    func panelEnded(_ id: UUID) {
        guard let session = chat.session(id: id) else { return }
        chat.panelClosed(session)
    }
}
