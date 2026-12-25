import Foundation
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import PrismTool
import Testing

@Suite("Anonymous conversation", .serialized)
@MainActor
struct PrismEphemeralTests {
    private func chat(_ text: String = "", isEphemeral: Bool) -> PrismCardSession {
        let chat = PrismCardSession(ingested: IngestedText(text: text, sourceAppName: "Quick Chat", method: "Quick Chat"), isEphemeral: isEphemeral)
        chat.turns = [PrismConversationTurn(prompt: "Pergunta secreta", markdown: "Resposta secreta", tier: .quickSummary)]
        return chat
    }

    @Test("Nothing reaches the disk and the title never carries the subject")
    func staysOffDisk() {
        let secret = chat("Texto secreto", isEphemeral: true)
        #expect(!secret.persistToStore())
        secret.setExplicitTitle("Assunto secreto")
        secret.updateIngestedSource(IngestedText(text: "Outro texto secreto", sourceAppName: "Quick Chat", method: "Quick Chat"))
        #expect(secret.title == PrismCardSession.ephemeralTitle && !secret.persistToStore())
        #expect(PrismSessionStore.shared.loadSession(id: secret.sessionID) == nil)
        #expect(chat(isEphemeral: false).persistToStore())
    }

    /// Names and contents of every file the Chat keeps that has `words`.
    private func files(with words: String) -> [String] {
        let root = PrismSessionStore.shared.rootDirectory
        let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.filter { $0.path.contains(words) || (try? Data(contentsOf: $0))?.range(of: Data(words.utf8)) != nil }.map(\.lastPathComponent)
    }

    @Test("The whole folder of the Chat has no word of it, while it is open and after it ends")
    func folderHasNoTrace() {
        let word = "segredo\(UUID().uuidString)"
        let secret = PrismCardSession(ingested: IngestedText(text: word, sourceAppName: "Quick Chat", method: "Quick Chat"), isEphemeral: true)
        secret.turns = [PrismConversationTurn(prompt: word, markdown: word, tier: .quickSummary)]
        secret.commandText = word
        let desk = ChatCoordinator()
        desk.show(secret, in: desk.main)
        secret.persistToStore()
        secret.onTurnCompleted?(secret)
        _ = desk.newChat(in: desk.main)
        #expect(files(with: word).isEmpty && files(with: secret.sessionID.uuidString).isEmpty)
        desk.endAnonymous()
        #expect(files(with: word).isEmpty && files(with: secret.sessionID.uuidString).isEmpty)

        // The same words in a normal conversation are found, so the search above really reads the folder.
        let normal = chat(word, isEphemeral: false)
        defer { PrismSessionStore.shared.deleteSession(id: normal.sessionID) }
        #expect(normal.persistToStore() && !files(with: word).isEmpty)
    }

    @Test("It survives a visit to another conversation and dies when it ends")
    func lifetime() {
        var secret: PrismCardSession? = chat(isEphemeral: true)
        weak var trace = secret
        let desk = ChatCoordinator()
        if let secret { desk.show(secret, in: desk.main) }
        desk.show(chat(isEphemeral: false), in: desk.main)
        #expect(desk.anonymous === secret && desk.anonymous?.turns.count == 1)
        #expect(PrismSessionStore.shared.index.allSatisfy { $0.id != secret?.sessionID })
        desk.endAnonymous()
        secret = nil
        #expect(desk.anonymous == nil && trace == nil)
    }
}
