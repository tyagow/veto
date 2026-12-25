import AppKit
import SwiftUI
import Testing
@testable import ApresentacaoApp
@testable import MiniBoxCore
@testable import MiniBoxPresentation

/// Names and texts here are made up.
@MainActor
struct VetoHomeTests {
    /// A reading, a prompt that was not used, a talk and a chat: what a person comes back for is not only what was read.
    static func recent(_ open: @escaping @MainActor (Int) -> Void = { _ in }) -> [HomeItem] {
        [("A renovação com a Orbe sobe 12% e vence na sexta.", "Diga se aceita 12% ou se pede 8% por dois anos.", "Leitura", "text.alignleft", "T3 Code", 0.0),
         ("Arrume o botão Salvar da tela de perfil, sem mudar as cores.", "Pronta, e ainda não foi usada.", "Prompt", "text.badge.checkmark", "loja · Tela de perfil", 0),
         ("Três caminhos para guardar as fotos. O mais barato é o disco da casa, e ele precisa de uma cópia fora por causa de incêndio e de roubo.",
          "Escolha onde fica a cópia.", "Leitura", "text.alignleft", "Chrome", 1),
         ("Crie um aviso para a equipe quando chega pedido novo.", "Parou na pergunta: Quando avisar?", "Brainstorm", "waveform.badge.mic", "loja · Avisos", 1),
         ("Como funciona o estorno de um pagamento?", nil, "Conversa", "bubble.left", "", 4),
         ("O relatório da noite não pede nada de você.", nil, "Leitura", "text.alignleft", "Documento com um nome bem comprido.pdf", 12)].enumerated().map { index, item in
            let day = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-item.5 * 86_400 + 3_600 * (item.5 == 0 ? 0.01 : 15) - Double(index))
            return HomeItem(id: "\(index)", title: item.0, ask: item.1, kind: item.2, symbol: item.3, place: item.4, opened: day) { open(index) }
        }
    }

    /// The real search, over made-up things.
    static func search(_ items: [HomeItem], _ query: String = "", ear: MiniBoxListener = MiniBoxListener { _ in PromptMomentsTests.Ear() }) -> HomeSearch {
        let all = MiniBoxCommandSearch(), kinds: [String: MiniBoxSearchCategory] = ["Leitura": .presentation, "Conversa": .prism]
        all.registerProvider(id: "made") { query in
            items.compactMap { item in
                MiniBoxCommandSearch.matchScore(query: query, title: item.title, extra: item.place).map {
                    MiniBoxSearchResult(id: item.id, title: item.title, subtitle: item.place, category: kinds[item.kind] ?? .prompt, symbolName: item.symbol, score: $0, date: item.opened, perform: {})
                }
            }
        }
        let search = HomeSearch(ear: ear) { asked in all.recall(asked).compactMap { found in items.first { $0.id == found.id } } }
        search.query = query
        return search
    }

    static func home(_ recent: [HomeItem] = recent(), search: HomeSearch? = nil, canRead: Bool = true, hot: Int? = nil, run: @escaping (String) -> Void = { _ in }) -> VetoHome {
        let icon = NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app")
        return VetoHome(front: ("T3 Code", icon), keys: ("⌥⇧P", "⌥⇧C", "⌥⇧O"), recent: recent, tools: [
            ShortcutAction.explain, .refine, .listen, .prompt, .talk, .chat,
        ].map { action in
            .init(id: action.rawValue, title: action.title, detail: action.detail, symbol: action.symbol, keys: action.standard?.displayString ?? "", run: { run(action.rawValue) })
        }, canReadScreen: canRead, readScreen: { run("screen") }, readCopied: { run("copied") }, search: search ?? Self.search(recent), settings: { run("settings") }, close: { run("close") }, copy: .link, hot: hot)
    }

    private func window(_ view: VetoHome, _ screen: CGSize = CGSize(width: 1512, height: 982), scale: CGFloat = 1, dark: Bool = true) -> VetoTestWindow {
        let visible = CGRect(x: 0, y: 0, width: screen.width, height: screen.height - 38)
        return VetoTestWindow(view, screen: screen, form: .pequena, scale: scale, dark: dark, size: SettingsWindow.frame(text: scale, in: visible).size)
    }

    @Test func pagesAtEachSize() throws {
        for (w, h) in VetoSheetLayoutTests.screens {
            for scale in [CGFloat(1), 1.44] {
                for dark in [false, true] {
                    try autoreleasepool {
                        for (name, view) in [("entrada", Self.home(hot: 2)), ("entrada-primeira-vez", Self.home([], canRead: false))] {
                            let window = window(view, CGSize(width: w, height: h), scale: scale, dark: dark)
                            defer { window.window.contentView = nil }
                            try window.photo(name)
                            let bounds = window.host.bounds.insetBy(dx: -0.5, dy: -0.5)
                            #expect(window.log.samples.count > 12)
                            for (id, sample) in window.log.samples where sample.role != nil {
                                #expect(sample.frame.minX >= bounds.minX && sample.frame.maxX <= bounds.maxX, "\(name) \(w) \(scale) \(id) \(sample.frame)")
                            }
                        }
                    }
                }
            }
        }
    }

    /// Return reads the window behind, ⌘V reads the copy, and the arrows walk over what was already read.
    @Test func theKeyboardReachesEverything() throws {
        var done: [String] = []
        let items = Self.recent { done.append("recent \($0)") }, search = Self.search(items)
        let window = window(Self.home(items, search: search) { done.append($0) })
        defer { window.window.contentView = nil }
        func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.1)); window.host.layoutSubtreeIfNeeded() }
        func press(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = []) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
            if flags.contains(.command) { _ = window.window.performKeyEquivalent(with: event) } else { window.window.sendEvent(event) }
            settle()
        }
        let down = String(UnicodeScalar(UInt32(NSDownArrowFunctionKey))!)
        settle()
        try press(36, "\r")
        #expect(done == ["screen"])
        try press(9, "v", .command)
        #expect(done == ["screen", "copied"])
        try press(125, down, [.numericPad, .function])
        try press(125, down, [.numericPad, .function])
        try press(36, "\r")
        #expect(done == ["screen", "copied", "recent 1"])
        // With no click, letters look for something, and return opens the first one that was found.
        for letter in "aviso" { try press(0, String(letter)) }
        #expect(search.items.map(\.id) == ["3"])
        try press(36, "\r")
        #expect(done.last == "recent 3")
        try press(53, "\u{1b}")
        #expect(!search.isOn && done.last == "recent 3")
        try press(43, ",", .command)
        #expect(done.last == "settings")
    }

    /// Typed or said, the results take the place of the cards.
    @Test func theSearchFitsAtEachSize() throws {
        for (name, query) in [("busca", "ontem"), ("busca-nada", "bicicleta azul")] {
            for (w, h) in [(1512, 982), (1280, 720), (900, 640)] {
                for (scale, dark) in [(CGFloat(1), true), (1, false), (1.44, true)] {
                    let search = Self.search(Self.recent())
                    let window = window(Self.home(search: search), CGSize(width: w, height: h), scale: scale, dark: dark)
                    defer { window.window.contentView = nil }
                    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                    search.query = query
                    try window.photo(name)
                }
            }
        }
    }

    @Test func aSentenceFindsAndThenChooses() {
        var opened: [Int] = []
        let search = Self.search(Self.recent { opened.append($0) })
        search.hearing("aquela leitura")
        #expect(search.items.map(\.id) == ["0", "2", "5"])
        search.hear("aquela leitura.")
        let found = search.items.map(\.id)
        // The words that choose a row are not a new search.
        search.hearing("abre a seg")
        search.hear("abre a segunda")
        #expect(opened == [Int(found[1])!])
        #expect(HomeSearch.choice("a primeira") == 0 && HomeSearch.choice("abre") == 0 && HomeSearch.choice("abre a 3") == 2)
        #expect(HomeSearch.choice("segunda") == nil && HomeSearch.choice("a segunda reunião da Orbe") == nil && HomeSearch.choice("") == nil)
        #expect(HomeSearch.choice("open the second", in: .english) == 1 && HomeSearch.choice("the first one", in: .english) == 0 && HomeSearch.choice("abre a 3", in: .english) == 2)
        #expect(HomeSearch.choice("the second meeting", in: .english) == nil && HomeSearch.choice("open", in: .portuguese) == nil && HomeSearch.choice("open the second", in: .portuguese) == nil)
        #expect(HomeSearch.mayChoose("open the sec", in: .english) == false && HomeSearch.mayChoose("open the", in: .english) && !HomeSearch.mayChoose("open the", in: .portuguese))
        search.clear()
        #expect(!search.isOn && search.items.isEmpty && search.hot == nil)
    }

    /// Only the kind of the copy is said. A password is never offered.
    @Test func theCopyIsNamedByItsKind() {
        #expect(HomeCopy([]) == .none && HomeCopy([.string]) == .text && HomeCopy([.html, .string]) == .text)
        #expect(HomeCopy([.string, .URL]) == .link && HomeCopy([.fileURL, .URL, .string]) == .file && HomeCopy([.tiff]) == .picture)
        #expect(HomeCopy([.string, .init("org.nspasteboard.ConcealedType")]) == .secret)
    }

    /// The start page, the dot and Ajustes call each thing by one name.
    @Test func oneNameForEachAction() {
        let dot = ApresentacaoDelegate().dotActions()
        for action in ShortcutAction.allCases {
            #expect(NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil) != nil, "\(action.symbol)")
            guard let same = dot.first(where: { $0.id == action.rawValue }) else { #expect(ShortcutAction.rare.contains(action)); continue }
            #expect(same.title == action.title && same.detail == action.detail && !action.detail.isEmpty)
        }
        #expect(Set(ShortcutAction.common).union(ShortcutAction.rare) == Set(ShortcutAction.allCases))
        #expect(FloatingDot.face.first.allSatisfy { id in dot.contains { $0.id == id } } && FloatingDot.face.first.contains("prompt"))
    }

    /// Going to Ajustes from the start page has a way back. From the dot it only closes.
    @Test func ajustesKnowsWhereItCameFrom() {
        let stage = SettingsWindow.Stage()
        #expect(stage.page == .home && !stage.fromHome)
    }

    @Test func aReadingSaysWhatItConcludedAndWhatItAsks() throws {
        let source = PresentationSource(kind: .screen, name: "Orbe", text: "Um texto qualquer\nSobe 12% na sexta")
        var record = PresentationRecord(source: source)
        #expect(PresentationRecent(record) {}.title == "Um texto qualquer" && PresentationRecent(record) {}.ask == nil)
        record.deck = PresentationDeck(essence: "Sobe 12%", core: ["Vence na sexta"], ask: "Diga se aceita.", themes: [])
        #expect(PresentationRecent(record) {}.title == "Sobe 12%" && PresentationRecent(record) {}.ask == "Diga se aceita.")
        // Once answered it asks nothing.
        record.replied = Date()
        #expect(PresentationRecent(record) {}.ask == nil)
    }

    /// A drag gives text, a link or a file, and its board is emptied when it ends.
    @Test func whatWasDroppedIsKept() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("Um texto longo que alguém soltou", forType: .string)
        let text = SelectedTextIngestor.Dropped(board)
        board.clearContents()
        #expect(await text.read()?.text == "Um texto longo que alguém soltou")
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".rtf")
        defer { try? FileManager.default.removeItem(at: file) }
        let words = NSAttributedString(string: "Relatório da Orbe")
        try words.data(from: NSRange(location: 0, length: words.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]).write(to: file)
        board.writeObjects([file as NSURL])
        let read = await SelectedTextIngestor.Dropped(board).read()
        #expect(read?.text == "Relatório da Orbe" && read?.sourceAppName == file.lastPathComponent)
        board.clearContents()
        #expect(await SelectedTextIngestor.Dropped(board).read() == nil)
    }
}
