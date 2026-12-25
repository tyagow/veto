import SwiftUI
import AppKit
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import MiniBoxRefine
@testable import MiniBoxBrainstorm
@testable import PrismTool

@MainActor
struct VetoFlowTests {
    private func press(_ code: UInt16, in model: PresentationStageModel) throws {
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                               context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
        #expect(model.takeReadingKey(key))
    }

    @Test func fourFlows() async throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        let folder = FileManager.default.temporaryDirectory.appending(path: name)
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }

        for keyboard in [false, true] {
            let reading = try await VetoScreen.lerEmail.reading(defaults: defaults)
            let field = VetoWriteTests.Field()
            let writer = RefinePanelController(store: RefineStore(defaults: defaults), presentsPanel: false) { _ in
                RefineContextEngine(finder: MiniBoxPlaceFinder(database: URL(filePath: "/dev/null")), complete: { _,_,_,_ in
                    "Helena, a economia é de R$ 7.440 a menos por mês."
                }, search: { _, question, _, _ in
                    #expect(question.contains("São R$ 7.440 a menos por mês"))
                    return #"{"fatos":[{"fato":"R$ 7.440 a menos por mês","arquivo":"janela","trecho":"São R$ 7.440 a menos por mês"}],"faltou":[]}"#
                }, engineLabel: "Teste")
            }
            reading.onReplyReading = { text, source in
                writer.prepareReading(draft: text, source: source.lines.joined(separator: "\n"), name: source.name, field: field)
            }
            if keyboard { try press(125, in: reading); try press(125, in: reading) }
            else { reading.markReading(1) }
            #expect(reading.readingQuote.contains("R$ 7.440"))
            // A topic page closes first. The reply belongs to the whole message.
            if keyboard { try press(53, in: reading); try press(36, in: reading) } else { reading.leaveReading(); reading.readingAction() }
            let content = try await VetoWriteTests.ready(writer)
            #expect(content.proofs.first?.quote.contains("7.440") == true && !content.marks.isEmpty)
            await writer.placeReply(writer.state.shownOutput) { _ in Issue.record("Não colocou") }
            #expect(field.text.contains("7.440"))
            await writer.undoDelivery { pid in
                guard pid == field.pid else { return false }
                field.text = writer.state.previousText
                return true
            }?.value
            #expect(field.text == field.previousText)

            let studio = VetoThinkTests.studio(defaults, folder: folder)
            let session = studio.session
            session.goOn(with: VetoThinkTests.record())
            try #require(session.board.table.count == 3)
            if keyboard { session.hear("Quero a primeira"); session.hear("Ver o plano") }
            else { session.choose(session.board.table[0]); session.showsPlan = true }
            #expect(session.showsPlan && session.board.hasPlan)
            let plan = session.board.markdown
            studio.onWrite = { writer.presentAnswer($0, sourcePID: nil, canPasteBack: false, backToPlan: {}) }
            studio.stage.writePlan()
            #expect(writer.state.writing && writer.state.shownOutput == plan && plan.contains("Pix"))
            studio.close()

            var opened = ""
            let search = VetoSearchTests.model(.buscar) { opened = $0 }
            search.historyQuery = "ontem"
            search.finishTyping()
            let result = try #require(search.results.first { $0.title == "Falha no login" })
            if keyboard {
                for _ in search.results where search.selectedID != result.id { search.move(1) }
                search.openSelection { $0.perform() }
            } else { search.selectedID = result.id; result.perform() }
            #expect(opened == "Falha no login")
            let chat = PrismMiniApp()
            chat.onOpenMainWindow = {}
            search.askAction { chat.openChat(about: $0.historyContext) }?.perform()
            #expect(chat.chat.main.session.contextReference?.title == opened)
            #expect(chat.chat.main.session.ingested.text.contains("Avisar os clientes"))

            let failure = try await VetoScreen.lerErro.reading(defaults: defaults)
            let lines = failure.deck.themes.map(\.title)
            try #require(lines.count == 2 && failure.readingError != nil)
            if keyboard { try press(36, in: failure) } else { failure.readingAction() }
            #expect(failure.deck.themes.map(\.title) == lines && failure.readingBusy)
            await failure.work?.value
            #expect(failure.deck.themes.map(\.title) == lines)
        }
    }
}
