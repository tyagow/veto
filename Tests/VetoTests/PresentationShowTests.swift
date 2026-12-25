import AppKit
@testable import MiniBoxCore
@testable import MiniBoxPresentation
import SwiftUI
import Testing

/// The four forms that play by themselves. Invented content only, and no sound: the voice here only says that it spoke.
@Suite("Presentation that plays by itself", .serialized)
@MainActor
struct PresentationShowTests {
    private final class FakeVoice: PresentationVoice {
        var said: [String] = [], isFree = true, finish: (() -> Void)?, isHeld = false
        override func say(_ text: String, then finished: @escaping () -> Void) -> Bool {
            guard isFree else { return false }
            said.append(text); finish = finished
            return true
        }
        override func stop() { finish = nil }
        override func pause() { isHeld = true }
        override func goOn() { isHeld = false }
    }

    typealias Form = PresentationPreferences.Form
    nonisolated static let forms: [Form] = [.farol, .builds, .voice, .still]

    private static func model(_ form: Form, _ answer: String = PresentationStageTests.answer, text: String = PresentationStageTests.text, image: Data? = nil,
                              voice: PresentationVoice = FakeVoice()) async -> PresentationStageModel {
        let preferences = PresentationPreferences(defaults: UserDefaults(suiteName: "presentation-show-\(UUID().uuidString)")!)
        preferences.form = form
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in answer }, preferences: preferences, voice: voice)
        model.present(PresentationSource(kind: .clipboard, name: "Notas", text: text, image: image))
        await model.work?.value
        await model.sightWork?.value
        return model
    }

    /// Its voice never ends, so only the test goes on.
    private static func held(_ form: Form, image: Data? = nil) async -> PresentationStageModel {
        let model = await model(.still, image: image)
        model.preferences.readsAloud = true
        model.choose(form)
        return model
    }

    private static func run(_ engine: PresentationEngine, _ model: PresentationStageModel, _ seconds: Double, _ size: CGSize = PresentationStageTests.screens[0],
                            style: PresentationStyle = PresentationStyle()) {
        // The app also makes the screen once for each change, not for each frame.
        let screen = model.screen(others: [])
        for _ in 0..<Int(seconds * 60) {
            engine.show(screen, style: style)
            engine.step(1 / 60, size: size)
        }
    }

    private static func draw(_ engine: PresentationEngine, _ size: CGSize, scale: CGFloat = 0.1) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: Canvas { context, _ in engine.draw(in: context) }.frame(width: size.width, height: size.height))
        renderer.scale = scale
        return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    }

    // MARK: What it says

    @Test("Three ideas at most, each with its own sentence, and a value only when it cannot be read wrong")
    func ideas() async {
        let model = await Self.model(.farol), ideas = model.ideas
        #expect(ideas.map(\.name) == ["Escolher a transportadora", "Atraso na migração", "Entregas por oficina"])
        #expect(ideas[0].text == "Duas opções para dezembro, com preços e prazos diferentes." && ideas[0].value == "2 opções" && ideas[1].value == "Oficina Leste 2 dias")
        #expect(ideas[2].value == "Sul 310")
        #expect(ideas.allSatisfy { $0.text != model.deck.essence })
        #expect(model.hasMore)
    }

    @Test("A text with one subject shows its points, and each of them opens at its own sentence")
    func oneSubject() async {
        let answer = """
        {"essencia":"A loja abre mais tarde na segunda.","imagem":null,"temas":[{"titulo":"Horário","frase":"A loja muda o horário.","natureza":"lista","itens":[{"rotulo":"Abertura","valor":"10h","fala":"Na segunda abre às 10h.","linha":1},{"rotulo":"Motivo","valor":"","fala":"O piso vai ser trocado.","linha":2}],"quadro":[],"porque":"","acao":"","linhas":[1,2]}]}
        """
        let model = await Self.model(.farol, answer, text: "Na segunda a loja abre às 10h.\nO piso vai ser trocado.")
        #expect(model.ideas.map(\.text) == ["Na segunda abre às 10h.", "O piso vai ser trocado."] && model.ideas.map(\.value) == ["10h", ""])
        #expect(!model.hasMore)
        model.openIdea(1)
        #expect(model.layer == .theme && model.spoken == "O piso vai ser trocado.")
    }

    // MARK: It goes alone

    @Test("It starts alone, the space bar holds it, and the end stays", arguments: forms)
    func alone(_ form: Form) async {
        let voice = FakeVoice(), model = await Self.model(form, voice: voice)
        if form == .still {
            #expect(model.showStep == 4 && !model.isPlaying && model.show?.isWhole == true)
            return
        }
        #expect(model.showStep == 0 && model.isPlaying && model.layer == .essence)
        #expect(voice.said == (form == .voice ? [model.deck.essence] : []))
        model.handle(.pause)
        #expect(model.isPaused && model.isPlaying && voice.isHeld == (form == .voice))
        model.handle(.pause)
        #expect(!model.isPaused && !voice.isHeld)
        for step in 1...3 {
            model.handle(.next)
            #expect(model.showStep == step && model.spoken == model.ideas[step - 1].text && model.show?.hasWords == (form != .voice))
        }
        model.handle(.back)
        #expect(model.showStep == 2)
        model.handle(.next); model.handle(.next)
        #expect(model.showStep == 4 && !model.isPlaying && !model.isAtEnd, "the whole page stays")
        #expect(voice.said.count == (form == .voice ? 6 : 0), "the end is read, not said")
        model.handle(.next)
        #expect(model.isAtEnd)
        model.handle(.back)
        #expect(!model.isAtEnd && model.showStep == 4 && model.layer == .essence)
    }

    @Test("The time follows the length of the text, and a pause keeps what is left of it")
    func pace() async throws {
        #expect(PresentationShow.pace("Curto.") == 3 && PresentationShow.pace(String(repeating: "a", count: 60)) == 6)
        let voice = FakeVoice(), model = await Self.model(.voice, voice: voice)
        voice.finish?()
        model.handle(.pause)
        try await Task.sleep(for: .milliseconds(900))
        #expect(model.showStep == 0, "held")
        model.handle(.pause)
        for _ in 0..<40 where model.showStep == 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(model.showStep == 1 && voice.said.count == 2, "goes on alone after the voice")
    }

    @Test("With a microphone open nothing is said, and the sentence is written instead")
    func silent() async {
        let voice = FakeVoice()
        voice.isFree = false
        let model = await Self.model(.voice, voice: voice)
        model.handle(.next)
        #expect(voice.said.isEmpty && model.show?.hasWords == true)
    }

    // MARK: Going deeper

    @Test("An idea opens its subject, and the end of the subject gives the presentation back where it goes on")
    func deeper() async {
        let model = await Self.model(.farol)
        model.handle(.pick(2))
        #expect(model.layer == .theme && model.theme?.title == "Atraso na migração")
        var presses = 0
        while model.layer == .theme, presses < 20 { model.handle(.next); presses += 1 }
        #expect(model.layer == .essence && model.showStep == 3 && model.isPlaying && !model.isPaused)
        model.handle(.deeper)
        #expect(model.theme?.title == "Entregas por oficina")
        model.handle(.close)
        #expect(model.layer == .essence && model.showStep == 3)
        model.showAll()
        #expect(model.layer == .windows)
        model.handle(.pick(5)); model.handle(.shallower)
        #expect(model.layer == .windows, "the windows are the way back when the reader came from them")
        model.handle(.shallower)
        #expect(model.layer == .essence && model.isShowing)
        var closed = false
        model.onClose = { closed = true }
        model.handle(.close)
        #expect(closed)
    }

    @Test("Another form starts from the beginning, and the choice is kept")
    func choosing() async {
        let model = await Self.model(.farol)
        model.handle(.next); model.handle(.next)
        model.choose(.builds)
        #expect(model.showStep == 0 && model.preferences.form == .builds)
        model.choose(.windows)
        #expect(model.show == nil && model.layer == .essence)
        model.handle(.next)
        #expect(model.layer == .windows)
        model.choose(.still)
        #expect(model.layer == .essence && model.show?.isWhole == true)
        #expect(PresentationStageModel.key(code: 49, characters: " ", modifiers: [], isPlaying: true) == .pause)
        #expect(PresentationStageModel.key(code: 124, characters: "", modifiers: [], isPlaying: true) == .next)
    }

    @Test("It begins with the third subject, and the rest of the answer does not start it again")
    func early() async {
        let gate = AsyncStream<Void>.makeStream()
        let preferences = PresentationPreferences(defaults: UserDefaults(suiteName: "presentation-show-\(UUID().uuidString)")!), answer = PresentationStageTests.answer
        let cut = String(answer.prefix(upTo: answer.range(of: "{\"titulo\":\"Custo")!.lowerBound))
        preferences.form = .farol
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, onPartial in
            onPartial(cut)
            for await _ in gate.stream {}
            return answer
        }, preferences: preferences, voice: FakeVoice())
        model.present(PresentationStageTests.source())
        while !model.isStarted { await Task.yield() }
        #expect(model.status == .thinking && model.showStep == 0)
        model.handle(.next)
        gate.continuation.finish()
        await model.work?.value
        #expect(model.status == .ready && model.showStep == 1)
    }

    @Test("A photo of a screen begins as early as a text. A chart waits, because it comes first", arguments: ["tela", "grafico"])
    func earlyWithPhoto(kind: String) async throws {
        let gate = AsyncStream<Void>.makeStream(), seen = AsyncStream<Void>.makeStream()
        let answer = PresentationStageTests.answer.replacingOccurrences(of: "\"tipo\":\"grafico\"", with: "\"tipo\":\"\(kind)\"")
        let cut = String(answer.prefix(upTo: try #require(answer.range(of: "{\"titulo\":\"Custo")).lowerBound))
        let preferences = PresentationPreferences(defaults: UserDefaults(suiteName: "presentation-show-\(UUID().uuidString)")!)
        preferences.form = .farol
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, onPartial in
            onPartial(cut)
            seen.continuation.finish()
            for await _ in gate.stream {}
            return answer
        }, preferences: preferences, voice: FakeVoice())
        model.present(PresentationStageTests.source(image: try PresentationStageTests.chart()))
        for await _ in seen.stream {}
        while model.deck.themes.count < 3 { await Task.yield() }
        #expect(model.status == .thinking && model.isStarted == (kind == "tela"))
        let before = model.ideas.map(\.subject)
        gate.continuation.finish()
        await model.work?.value
        #expect(model.isStarted && (kind != "tela" || model.ideas.map(\.subject) == before))
        model.clear()
    }

    // MARK: Text stays still

    @Test("No word moves, changes size or leaves its place while it can be read", arguments: forms, PresentationStageTests.screens)
    func still(_ form: Form, _ size: CGSize) async throws {
        for text in [1.0, 2.0] as [CGFloat] {
            let model = await Self.held(form), engine = PresentationEngine(), style = PresentationStyle(text: text)
            var conclusion: (CGPoint, CGFloat)?
            var places: [String: (CGPoint, CGFloat)] = [:]
            for step in 0...4 {
                if step > 0, model.showStep != 4 { model.handle(.next) }
                var last: [Int: String] = [:]
                for _ in 0..<12 {
                    Self.run(engine, model, 0.15, size, style: style)
                    _ = try Self.draw(engine, size, scale: 0.02)
                    let drawn = try #require(engine.drawnCaption)
                    if let conclusion { #expect(conclusion == (drawn.at, drawn.size)) } else { conclusion = (drawn.at, drawn.size) }
                    for (index, words) in engine.drawnIdeas {
                        #expect(words.fits, "\(form) \(size) \(text): \(words.text) at \(words.size)")
                        let place = model.show!.place(of: index), key = "\(index) \(place)"
                        if let known = places[key] { #expect(known == (words.at, words.size), "\(form) \(key)") } else { places[key] = (words.at, words.size) }
                        last[index] = words.text
                    }
                }
                if step == 4 { #expect(last.count == 3, "everything is written at the end") }
            }
        }
    }

    @Test("Nothing overlaps or leaves the display, at any size and spacing", arguments: PresentationStageTests.screens)
    func places(_ size: CGSize) async throws {
        let model = await Self.model(.builds), show = try #require(model.show)
        for text in [0.8, 1, 1.44, 2, 2.6] as [CGFloat] {
            for spacing in PresentationPreferences.Spacing.allCases {
                let style = PresentationStyle(text: text, spacing: spacing.factor), layout = PresentationLayout(size: size, style: style)
                let frames = show.frames(model.essence, layout, PresentationLetters())
                #expect(frames.conclusion.fits, "\(size) \(text)")
                let words = CGRect(origin: frames.conclusionAt, size: CGSize(width: frames.conclusion.width, height: frames.conclusion.height))
                for group in [frames.bands, frames.slots + [frames.big]] {
                    for (index, rect) in group.enumerated() {
                        #expect(rect.maxY <= layout.bar.minY && rect.maxX <= size.width && rect.height > 60 && rect.width > 120, "\(size) \(text) \(rect)")
                        #expect(!rect.intersects(words))
                        #expect(!group[..<index].contains { $0.insetBy(dx: 1, dy: 1).intersects(rect) })
                    }
                }
            }
        }
    }

    @Test("Without motion each step is complete in its first picture")
    func withoutMotion() async throws {
        let size = PresentationStageTests.screens[0], style = PresentationStyle(motion: .still)
        for form in Self.forms {
            let model = await Self.held(form), engine = PresentationEngine()
            Self.run(engine, model, 0.05, size, style: style)
            for _ in 0..<4 {
                if model.showStep != 4 { model.handle(.next) }
                Self.run(engine, model, 0.04, size, style: style)
                let first = try Self.draw(engine, size)
                Self.run(engine, model, 1, size, style: style)
                let later = try Self.draw(engine, size)
                var most: CGFloat = 0
                for x in 0..<first.pixelsWide { for y in 0..<first.pixelsHigh {
                    let a = try #require(first.colorAt(x: x, y: y)), b = try #require(later.colorAt(x: x, y: y))
                    most = max(most, abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent), abs(a.blueComponent - b.blueComponent))
                } }
                #expect(most < 0.02, "\(form) \(model.showStep ?? -1): \(most)")
            }
        }
    }

    // MARK: Pictures for review

    @Test("Draws the forms for review", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PICTURE_RENDERS"] != nil))
    func renders() async throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_PICTURE_RENDERS"]!)
        func save(_ name: String, _ engine: PresentationEngine, _ model: PresentationStageModel, _ size: CGSize) throws {
            let host = NSHostingView(rootView: PresentationStageView(model: model, engine: engine).frame(width: size.width, height: size.height)), bounds = NSRect(origin: .zero, size: size)
            host.sizingOptions = []
            let window = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.contentView = host
            host.frame = bounds
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: bounds))
            host.cacheDisplay(in: bounds, to: bitmap)
            try #require(bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8])).write(to: directory.appendingPathComponent(name + ".jpg"))
        }
        for (screen, size) in PresentationStageTests.screens.enumerated() {
            for form in Self.forms {
                let model = await Self.held(form), engine = PresentationEngine()
                for step in 0...4 {
                    if step > 0, model.showStep != 4 { model.handle(.next) }
                    if step > 0 { Self.run(engine, model, 0.35, size); try save("show-\(form)-\(screen)-\(step)a", engine, model, size) }
                    Self.run(engine, model, 2, size)
                    try save("show-\(form)-\(screen)-\(step)b", engine, model, size)
                    if form == .still { break }
                }
            }
        }
        for (name, text, colors) in [("large", 2.0, PresentationPreferences.Colors.vivid), ("dark", 1, .dark), ("contrast", 1, .contrast)] {
            let model = await Self.held(.farol)
            model.preferences.text = text; model.preferences.colors = colors
            let style = model.preferences.style(global: 1), engine = PresentationEngine(), size = PresentationStageTests.screens[0]
            model.handle(.next); model.handle(.next)
            Self.run(engine, model, 2, size, style: style)
            try save("show-\(name)", engine, model, size)
        }
        let model = await Self.held(.farol, image: try PresentationStageTests.chart()), engine = PresentationEngine(), size = PresentationStageTests.screens[0]
        model.handle(.next); model.handle(.next)
        Self.run(engine, model, 3, size)
        try save("show-picture", engine, model, size)
    }
}
