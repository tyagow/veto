import Foundation
import MiniBoxCore

public extension PrismMiniApp {
    /// The saved conversations. Anonymous ones are never on the disk, and the assistant does not read itself.
    func knowledgeSource(store: PrismSessionStore = .shared) -> MiniBoxKnowledgeSource {
        let library = ChatSearchLibrary(folder: store.rootDirectory.appendingPathComponent("sessions", isDirectory: true))
        return MiniBoxKnowledgeSource(id: "chat", name: "Conversas", now: {
            Self.readable(store.index).sorted { $0.updatedAt > $1.updatedAt }.prefix(6).map {
                MiniBoxKnowledgeLine("Conversa de \($0.updatedAt.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Locale(identifier: "pt_BR")))): \(PrismCardSession.displayTitle($0.title))",
                                     itemID: $0.id.uuidString)
            }
        }, items: {
            let entries = Self.readable(store.index).map {
                ChatSearchLibrary.Entry(id: $0.id, title: $0.title, updatedAt: $0.updatedAt, isPinned: $0.isPinned, workspacePath: $0.workspacePath)
            }
            return await library.documents(for: entries).map { document in
                MiniBoxKnowledgeItem(source: "chat", itemID: document.id.uuidString, title: document.title, date: document.updatedAt,
                                     text: document.lines.filter { $0.part != .title }
                                         .map { $0.part == .question ? "Pergunta: " + $0.text : $0.text }.joined(separator: "\n"))
            }
        }, open: { [weak self] id in
            guard let self, let id = UUID(uuidString: id), store.index.contains(where: { $0.id == id }) else { return false }
            openSavedSession(id: id)
            return true
        })
    }

    static func readable(_ index: [PrismSessionSummary]) -> [PrismSessionSummary] {
        index.filter { $0.turnCount > 0 && $0.contextReference?.kind != .assistant }
    }

    /// What another agent may read through `prism_latest`: never a meeting and never the assistant.
    static func shareable(_ index: [PrismSessionSummary]) -> [PrismSessionSummary] {
        index.filter { $0.contextReference?.kind.isStrictlyPrivate != true }
    }
}
