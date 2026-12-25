import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxBrainstorm
@testable import MiniBoxPresentation

@MainActor
struct VetoThinkTests {
    static let idea = "E se a Orbe cair de novo?"
    static func studio(_ defaults: UserDefaults, folder: URL) -> BrainstormStudio {
        let voice = MiniBoxTalkVoice(defaults: defaults)
        voice.choice = .off
        let thinker = BrainstormThinker(complete: { _, _, _, _ in throw MiniBoxPi.Failure("Sem IA") })
        let session = BrainstormSession(thinker: thinker, store: .init(folder: folder),
                                        ear: MiniBoxListener { _ in throw MiniBoxListener.Problem.noMicrophone },
                                        voice: voice, looker: .init(names: { MiniBoxFolderFinder(home: folder) }))
        return BrainstormStudio(session: session, preferences: .init(defaults: defaults))
    }

    static func record() -> BrainstormRecord {
        var record = BrainstormRecord()
        record.sources = [BrainstormSource(name: "O e-mail da Helena", text: "A Orbe caiu três vezes em novembro.")]
        record.board.idea = idea
        record.board.deal([.init(title: "Deixar o Pix pronto", line: "O cliente continua pagando mesmo se a Orbe cair."),
                           .init(title: "Usar duas operadoras", line: "A segunda assume se a primeira falhar."),
                           .init(title: "Trocar pelo Pátio", line: "A troca só compensa no oitavo mês.")])
        record.turns = [.init(isPerson: true, text: idea)]
        return record
    }

    @Test func listenOnlyOnClick() {
        let key = "minibox.brainstorm.startsQuiet"
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        let folder = FileManager.default.temporaryDirectory.appending(path: name)
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            UserDefaults.standard.set(saved, forKey: key)
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        UserDefaults.standard.set(false, forKey: key)
        let studio = Self.studio(defaults, folder: folder)
        studio.readSelection = { nil }
        studio.open(copied: nil) {}
        #expect(!studio.session.isListening)
        studio.stage.onMicrophone()
        #expect(studio.session.isListening)
        studio.stage.onMicrophone()
        #expect(!studio.session.isListening && UserDefaults.standard.object(forKey: key) as? Bool == false)
        studio.close()
    }

    @Test func oneSheetAndPlan() async throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        let folder = FileManager.default.temporaryDirectory.appending(path: name)
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let studio = Self.studio(defaults, folder: folder), session = studio.session
        defer { studio.close() }
        session.goOn(with: Self.record())
        let frame = CGRect(x: -12000, y: 0, width: 1512, height: 823)
        let panel = studio.stage.prepare(frame: frame)
        #expect(studio.stage.panel === panel)
        session.hear("tira a do Pátio")
        #expect(session.board.table.count == 2 && session.board.displayOptions.last?.state == .refused)
        #expect(BrainstormFilter.pick([.init(title: "Trocar pelo Pátio", line: "Outra frase")], on: session.board, known: "").isEmpty)
        session.hear("Desfaz")
        #expect(session.board.table.count == 3)
        #expect(studio.stage.prepare(frame: frame) === panel)
        var record = Self.record()
        record.board.choose(record.board.table[0].id)
        session.goOn(with: record)
        var output = ""
        studio.onWrite = { output = $0 }
        session.onCopy = { _ in Issue.record("O plano passou pela área de transferência") }
        studio.stage.writePlan()
        #expect(output == record.board.markdown && output.contains("Pix"))
        session.begin(with: nil)
        session.hear(Self.idea)
        await session.work?.value
        guard case .failed = session.status else { Issue.record("Esperava erro de leitura"); return }
        #expect(session.store.all().contains { $0.id == session.record.id && $0.title == Self.idea })
    }
}

extension VetoShiftTests {
    @Test func thinkSheets() async throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        let folder = FileManager.default.temporaryDirectory.appending(path: name)
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let studio = VetoThinkTests.studio(defaults, folder: folder), session = studio.session
        defer { studio.close() }
        var comparisons = 0, largest: CGFloat = 0
        for screen in VetoScreen.allCases where screen.rawValue.hasPrefix("pensar") {
            var record = VetoThinkTests.record()
            if screen == .pensar { record.board = BrainstormBoard(); record.turns = [] }
            if screen == .pensarPlano {
                record.board.refuse(record.board.table[2].id)
                record.board.choose(record.board.table[0].id)
                record.board.append("Testar o Pix antes de renovar.", to: .steps)
                record.board.append("Quem avisa os clientes?", to: .questions)
            }
            session.goOn(with: record)
            session.showsPlan = screen == .pensarPlano
            if screen == .pensarOuvindo { session.hear("tira a do Pátio") }
            if screen == .pensarEscolhida {
                session.refuse(session.board.table[2])
                session.choose(session.board.table[0])
                session.stop()
            }
            if screen == .pensarSemia {
                session.begin(with: nil)
                session.hear(VetoThinkTests.idea)
                await session.work?.value
            }
            for (w,h) in VetoSheetLayoutTests.screens {
                for scale in VetoSheetLayoutTests.scales {
                    for dark in [false, true] {
                        try autoreleasepool {
                            if screen == .pensarOuvindo { session.listen() }
                            defer { session.deafen() }
                            let view = VetoThinkSheet(stage: studio.stage, input: BrainstormTyping())
                            let window = VetoTestWindow(view, screen: CGSize(width: w, height: h), form: .cheia, scale: scale, dark: dark, singleColumn: true)
                            defer { window.window.contentView = nil }
                            try window.transition { _ in }
                            try window.photo(screen.rawValue)
                            if screen == .pensarOpcoes, let item = session.board.table.last {
                                try window.transition { if $0 == 1 { session.refuse(item) } }
                                try window.transition { if $0 == 1 { session.undo() } }
                            }
                            if screen == .pensarEscolhida {
                                try window.transition { if $0 == 1 { session.showsPlan = true } }
                                try window.transition { if $0 == 1 { session.showsPlan = false } }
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
        print("Pensar · \(largest) pt · \(comparisons) comparações")
    }
}
