import SwiftUI
@testable import MiniBoxCore
@testable import PrismTool
import Testing

@Suite("Chat: one conversation, one place", .serialized)
@MainActor
struct ChatCoordinatorTests {
    private func talk(_ title: String, isEphemeral: Bool = false) -> PrismCardSession {
        let session = ChatCoordinator.blank(isEphemeral: isEphemeral)
        session.setExplicitTitle(title)
        session.turns = [PrismConversationTurn(prompt: title, markdown: "Resposta", isRunning: false, tier: .quickSummary)]
        session.persistToStore()
        return session
    }

    @Test("The card and the Chat page share one object, and the move keeps the running answer")
    func oneObject() {
        let desk = ChatCoordinator()
        let session = ChatCoordinator.blank()
        desk.panelOpened(session)
        // No await before the cancel, so no request leaves this test.
        session.run(instruction: "Pergunta longa")
        let turn = session.turns.first?.id
        desk.show(session, in: desk.main)
        desk.panelClosed(session)
        #expect(desk.main.session === session && desk.session(id: session.sessionID) === session)
        #expect(session.isRunning && session.turns.map(\.id) == [turn].compactMap { $0 })
        session.cancel()
    }

    @Test("Every entry opens the main window and shows its conversation there")
    func routes() {
        let desk = ChatCoordinator()
        let router = ChatRouter(chat: desk)
        var opened = 0
        router.onOpenMainWindow = { opened += 1 }
        let session = talk("Veio do Radar")
        router.present(session)
        #expect(opened == 1 && desk.main.session === session)
        // "Perguntar ao Chat" of a Radar item: an unsent draft in a new conversation, in sight.
        router.presentQuickChat(prompt: "O que muda para mim?", title: "Card", autoRun: false)
        let draft = desk.main.session
        #expect(opened == 2 && draft !== session)
        #expect(draft.commandText == "O que muda para mim?" && draft.isTickerDraft && draft.turns.isEmpty)
        router.openChat()
        #expect(opened == 3 && desk.main.session === draft)
        router.openAnonymous()
        #expect(opened == 4 && desk.main.session.isEphemeral)
        let found = router.presentSaved(session.sessionID)
        #expect(found && opened == 5 && desk.main.session.sessionID == session.sessionID)
        desk.delete(session.sessionID)
    }

    @Test("Another conversation does not stop the answer, and the same object comes back")
    func answerGoesOn() {
        let desk = ChatCoordinator()
        let session = desk.newChat(in: desk.main)
        session.run(instruction: "Continue sem mim")
        desk.newChat(in: desk.main)
        #expect(session.isRunning && desk.session(id: session.sessionID) === session)
        session.cancel()
        desk.newChat(in: desk.main, workspace: FileManager.default.temporaryDirectory.path)
        #expect(desk.live[session.sessionID] == nil)
    }

    @Test("The anonymous conversation is never saved, never listed and has one copy")
    func anonymous() {
        let desk = ChatCoordinator()
        let secret = talk("Assunto secreto", isEphemeral: true)
        desk.show(secret, in: desk.main)
        desk.panelOpened(secret)
        desk.openAnonymous(in: desk.main)
        #expect(desk.main.session === secret && desk.live[secret.sessionID] == nil)
        #expect(PrismSessionStore.shared.loadSession(id: secret.sessionID) == nil)
        let ids = ChatGroup.make(from: desk, window: desk.main).flatMap(\.rows).map(\.id)
        #expect(!ids.contains(secret.sessionID))
        _ = NSApplication.shared
        let turnID = secret.turns[0].id
        func panel() -> FluidPanel {
            MiniBoxDesktopCard.show(id: turnID, key: nil, title: "Chat", scale: .init(text: 1, density: .balanced)) { Text("Resposta") }
        }
        let answer = panel()
        // A panel still shows it, so closing the main window does not end it.
        desk.windowClosed()
        #expect(desk.anonymous === secret)
        #expect(panel() === answer)
        desk.panelClosed(secret)
        desk.windowClosed()
        #expect(desk.anonymous == nil && desk.main.session !== secret)
        let reopened = panel()
        #expect(reopened !== answer)
        reopened.close()
    }

    @Test("Delete takes one click and the undo brings the same conversation back")
    func undo() throws {
        let desk = ChatCoordinator()
        let session = talk("Apagar por engano")
        desk.show(session, in: desk.main)
        desk.delete(session.sessionID)
        #expect(desk.removed?.id == session.sessionID && desk.main.session !== session)
        #expect(PrismSessionStore.shared.loadSession(id: session.sessionID) == nil)
        desk.undoDelete()
        #expect(desk.main.session === session && desk.removed == nil)
        let saved = try #require(PrismSessionStore.shared.loadSession(id: session.sessionID))
        #expect(saved.record.title == "Apagar por engano")
        desk.delete(session.sessionID)
    }

    @Test("The list groups by day and keeps pinned conversations first")
    func groups() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = Date(timeIntervalSince1970: 1_800_014_400)
        func item(_ title: String, daysAgo: Double, pinned: Bool = false) -> PrismSessionSummary {
            let date = now.addingTimeInterval(-daysAgo * 86400)
            return PrismSessionSummary(id: UUID(), title: title, sourceAppName: "Quick Chat", preview: "", createdAt: date, updatedAt: date,
                                       turnCount: 1, hasImage: false, hasVisual: false, isPinned: pinned)
        }
        let items = [item("Fixa", daysAgo: 9, pinned: true), item("Agora", daysAgo: 0), item("Ontem", daysAgo: 1), item("Antiga", daysAgo: 5)]
        let groups = ChatGroup.make(items, drafts: [], now: now, calendar: calendar)
        #expect(groups.map(\.title) == ["Fixadas", "Hoje", "Ontem", "Anteriores"])
        #expect(groups.map { $0.rows.map(\.title) } == [["Fixa"], ["Agora"], ["Ontem"], ["Antiga"]])
    }

    @Test("Sidebar carries folder metadata, builds disambiguated folder buckets, filters cleanly, and indexes folders in search")
    func folderVisibilityFilterAndSearch() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = Date(timeIntervalSince1970: 1_800_014_400)
        func item(_ title: String, daysAgo: Double, folder: String?, pinned: Bool = false) -> PrismSessionSummary {
            let date = now.addingTimeInterval(-daysAgo * 86400)
            return PrismSessionSummary(
                id: UUID(), title: title, sourceAppName: "Quick Chat", preview: "",
                createdAt: date, updatedAt: date, turnCount: 1, hasImage: false, hasVisual: false,
                isPinned: pinned, workspacePath: folder
            )
        }

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("chat-folder-test-\(UUID().uuidString)", isDirectory: true)
        let miniboxPath = base.appendingPathComponent("projects/minibox").path
        let srcAPath = base.appendingPathComponent("alpha/src").path
        let srcBPath = base.appendingPathComponent("beta/src").path

        let items = [
            item("Chat Minibox", daysAgo: 0, folder: miniboxPath + "/"),
            item("Chat Src A", daysAgo: 0.2, folder: srcAPath, pinned: true),
            item("Chat Src B", daysAgo: 1, folder: srcBPath),
            item("Chat Solto", daysAgo: 2, folder: nil),
        ]
        let groups = ChatGroup.make(items, drafts: [], now: now, calendar: calendar, calm: true)
        let rows = groups.flatMap(\.rows)
        #expect(rows.first?.workspaceName == "minibox")
        #expect(rows.last?.workspaceName == nil)

        let buckets = ChatSidebarFilter.folderBuckets(from: rows)
        #expect(buckets.map(\.name) == ["minibox", "src", "src"])
        #expect(buckets[0].disambiguatedLabel == "minibox")
        #expect(buckets[1].disambiguatedLabel != buckets[2].disambiguatedLabel)
        #expect(buckets.map(\.count) == [1, 1, 1])

        let onlyMinibox = ChatSidebarFilter.apply(.folder(miniboxPath), to: groups)
        #expect(onlyMinibox.flatMap(\.rows).map(\.title) == ["Chat Minibox"])

        let onlySaved = ChatSidebarFilter.apply(.saved, to: groups)
        #expect(onlySaved.flatMap(\.rows).map(\.title) == ["Chat Src A"])

        let onlyNoFolder = ChatSidebarFilter.apply(.noFolder, to: groups)
        #expect(onlyNoFolder.flatMap(\.rows).map(\.title) == ["Chat Solto"])

        let docs = items.map {
            ChatSearchDocument(id: $0.id, title: $0.title, updatedAt: $0.updatedAt, isPinned: $0.isPinned,
                               workspacePath: $0.workspacePath, turns: [])
        }
        let searchResult = ChatSearchEngine.search("minibox", in: docs)
        #expect(searchResult.groups.count == 1)
        #expect(searchResult.groups.first?.workspaceName == "minibox")
        #expect(searchResult.groups.first?.hits.contains(where: { $0.part == .folder }) == true)
    }
}
