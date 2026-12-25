import AppKit
import Foundation
@testable import MiniBoxCore
@testable import PrismTool
import Testing

/// MiniBox and the Veto are two apps. What one asks of the other goes in a private file, and each file works one time.
@MainActor
@Suite("Link between MiniBox and the Veto", .serialized)
struct AppLinkTests {
    private final class Desk {
        let folder = FileManager.default.temporaryDirectory.appending(path: "link-\(UUID().uuidString)", directoryHint: .isDirectory)
        var opened: [(address: URL, comesForward: Bool)] = []
        deinit { try? FileManager.default.removeItem(at: folder) }
    }

    private func link(_ desk: Desk, isThere: Bool = true) -> MiniBoxAppLink {
        MiniBoxAppLink(folder: desk.folder, find: { _ in isThere ? URL(filePath: "/Applications/Veto.app") : nil }) { address, _, front in desk.opened.append((address, front)) }
    }

    private func files(_ desk: Desk) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: desk.folder.path)) ?? [] }

    @Test("A message arrives whole, only its owner can read it, and it works one time")
    func oneTime() throws {
        let desk = Desk(), link = link(desk)
        let message = MiniBoxAppMessage(.picture, "texto").with { $0.picture = Data([1, 2]); $0.width = 3; $0.instruction = "leia"; $0.runs = true }
        #expect(link.send(message, to: MiniBoxAppLink.veto))
        let address = try #require(desk.opened.first).address
        #expect(address.scheme == "veto" && address.host() == "link" && !address.absoluteString.contains("texto"))
        let file = desk.folder.appending(path: try #require(files(desk).first))
        func mode(_ url: URL) throws -> Int { try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) & 0o777 }
        #expect(try mode(file) == 0o600 && mode(desk.folder) == 0o700)
        #expect(link.take(address, as: MiniBoxAppLink.miniBox) == nil, "the address of the other app")
        #expect(link.take(address, as: MiniBoxAppLink.veto) == message)
        #expect(link.take(address, as: MiniBoxAppLink.veto) == nil && files(desk).isEmpty)
    }

    @Test("An address that nobody here wrote, an old message and a link to another file do nothing")
    func foreign() throws {
        let desk = Desk(), link = link(desk), id = try link.write(MiniBoxAppMessage(.ask, "antiga"))
        func take(_ last: String, after: TimeInterval = 0) -> MiniBoxAppMessage? {
            URL(string: "veto://link/" + last).flatMap { link.take($0, as: MiniBoxAppLink.veto, now: Date().addingTimeInterval(after)) }
        }
        #expect(take(UUID().uuidString) == nil && take("../../segredo") == nil && take("") == nil)
        #expect(take(id.uuidString, after: MiniBoxAppLink.life + 1) == nil)
        let secret = desk.folder.appending(path: "outro"), other = UUID()
        try JSONEncoder().encode(MiniBoxAppMessage(.ask, "segredo")).write(to: secret)
        try FileManager.default.createSymbolicLink(at: link.file(other), withDestinationURL: secret)
        #expect(take(other.uuidString) == nil && FileManager.default.fileExists(atPath: secret.path))
    }

    @Test("Without the other app nothing is written, and only what must be seen comes to the front")
    func missing() {
        let desk = Desk()
        #expect(!link(desk, isThere: false).send(MiniBoxAppMessage(.ask, "oi"), to: MiniBoxAppLink.veto) && files(desk).isEmpty && desk.opened.isEmpty)
        for kind in [MiniBoxAppMessage.Kind.ask, .listen, .radar, .thing] { link(desk).send(MiniBoxAppMessage(kind, "oi"), to: MiniBoxAppLink.veto) }
        #expect(desk.opened.map(\.comesForward) == [true, false, false, true])
    }

    @Test("Every way to the Chat becomes a message, and nothing opens here")
    func doors() throws {
        var sent: [MiniBoxAppMessage] = []
        ChatDoor.register { sent.append($0) }
        let bus = MiniBoxHandoff.shared
        #expect(bus.openQuickChatWithContext(prompt: "Veja", title: " Card\ndo Radar ", workspacePath: nil))
        #expect(bus.sendImageForAnalysis(ImageHandoffPayload(pngData: Data([1]), pixelWidth: 4, pixelHeight: 5, sourceName: "SnapShot", initialInstruction: "Resuma")))
        let text = MiniBoxEntity(kind: .text, text: "um texto", sourceAppID: "ticker", sourceName: "Radar")
        for action in bus.actions(for: .text) where ["prism.open", "prism.audiobrief"].contains(action.id) { action.handler(text) }
        #expect(sent.map(\.kind).prefix(2) == [.ask, .picture] && Set(sent.map(\.kind)) == [.ask, .picture, .read, .listen])
        #expect(sent[0].title == "Card do Radar" && !sent[0].runs && sent[1].runs && sent[1].width == 4 && sent[1].instruction == "Resuma")
        let found = MiniBoxCommandSearch.shared.search(query: "por que o céu é azul?", category: .action)
        try #require(found.first { $0.id == "prism.quickchat.ask" }).perform()
        #expect(sent.last == MiniBoxAppMessage(.ask, "por que o céu é azul?").with { $0.runs = true })
    }

    @Test("The assistant of the Veto reads what MiniBox knows, and says so when MiniBox is closed")
    func knowledge() async throws {
        let desk = Desk(), center = NotificationCenter()
        let known = MiniBoxKnowledge()
        known.register(MiniBoxKnowledgeSource(id: "radar", name: "Radar", now: { [MiniBoxKnowledgeLine("1 pergunta espera.", itemID: "a")] },
                                              items: { [MiniBoxKnowledgeItem(source: "radar", itemID: "a", title: "Deploy", date: Date(), text: "Aprovar?")] }))
        let host = MiniBoxKnowledgeHost(knowledge: known, folder: desk.folder, center: center)
        host.start()
        final class State { var isOpen = true; var shown: [String] = [] }
        let state = State(), asked = MiniBoxKnowledge()
        let guest = MiniBoxKnowledgeGuest(folder: desk.folder, center: center, patience: .seconds(5), isOpen: { state.isOpen }) { state.shown.append($0) }
        guest.register(to: asked)
        asked.prepare()
        let radar = try #require(asked.sources.first { $0.id == "radar" })
        #expect(await radar.items().map(\.title) == ["Deploy"])
        #expect(radar.now().map(\.text) == ["1 pergunta espera."])
        #expect(files(desk).isEmpty, "the report is deleted as soon as it is read")
        #expect(radar.open("a") && state.shown == ["radar:a"])
        state.isOpen = false
        asked.prepare()
        #expect(await radar.items().isEmpty)
        #expect(radar.now().first?.text.contains("está fechado") == true)
    }

    @Test("A copy in a build folder never wins over the installed app")
    func installedCopyWins() {
        let old = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/dist/MiniBox.app")
        let here = URL(filePath: "/Applications/MiniBox.app")
        #expect(MiniBoxAppLink.best(of: [old, here]) == here && MiniBoxAppLink.best(of: [old]) == old && MiniBoxAppLink.best(of: []) == nil)
    }
}
